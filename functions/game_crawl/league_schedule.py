"""Read the league schedule JSON and turn it into game dictionaries.

The league schedule page (``schedule.php``) renders rows from the public
``get_allschedule.php`` endpoint. Reading that JSON directly avoids a
headless browser and exposes each game's status code: postponed or delayed
games stay listed with a code instead of disappearing, while cancelled games
are simply removed.
"""

import json
from datetime import date, datetime, timedelta, timezone
from typing import Iterable, Optional
from urllib.parse import urljoin

LOCAL_TIMEZONE = timezone(timedelta(hours=8))  # Asia/Taipei, no DST
SCHEDULE_DATA_PATH = "get_allschedule.php"
REQUEST_TIMEOUT_SECONDS = 20

# Temporary fallback while the league blocks Cloud Run (2026-12-23): the
# Owner's computer saves get_allschedule.php to GCS with
# tools/league_schedule_snapshot.py. Remove it once the league lets us in.
DEFAULT_SNAPSHOT_OBJECT = "league/get_allschedule.json"
SNAPSHOT_FETCHED_AT_KEY = "fetched_at"
SNAPSHOT_MAX_AGE = timedelta(hours=30)
# Tolerate a little clock skew between the Owner's computer and Google.
SNAPSHOT_MAX_FUTURE_SKEW = timedelta(hours=1)

# League status codes seen in get_allschedule.php. A missing code means the
# game is scheduled; ``pre`` appears on a just-played game whose score is not
# final. ``pastpone`` is a misspelling that appears in the league data. Any
# other code is reported as unknown so callers can stop and ask a person.
SCHEDULED_STATUSES = frozenset({None, "", "finish", "pre", "makeup"})
POSTPONED_STATUSES = frozenset({"postpone", "pastpone", "delay", "suspended"})

# Values of the ``league_status`` field added to each game dictionary.
LEAGUE_SCHEDULED = "scheduled"
LEAGUE_POSTPONED = "postponed"
LEAGUE_UNKNOWN = "unknown"


class LeagueScheduleUnavailable(ValueError):
    """The league answered with something other than schedule JSON.

    Seen when the site serves its "One moment, please..." bot-check page.
    """


class LeagueSnapshotUnavailable(ValueError):
    """The GCS snapshot is missing, too old or not schedule JSON."""


def schedule_data_url(schedule_page_url: str) -> str:
    return urljoin(schedule_page_url, SCHEDULE_DATA_PATH)


def fetch_schedule_rows(schedule_page_url: str) -> list:
    import requests

    response = requests.get(
        schedule_data_url(schedule_page_url), timeout=REQUEST_TIMEOUT_SECONDS
    )
    response.raise_for_status()
    try:
        rows = response.json()
    except ValueError:
        # Keep the page body out of logs; the class name is enough to triage.
        raise LeagueScheduleUnavailable("league schedule is not JSON") from None
    return validate_schedule_rows(rows)


def validate_schedule_rows(rows) -> list:
    if not isinstance(rows, list):
        raise ValueError("League schedule data is not a list")
    return rows


def read_schedule_snapshot(
    bucket_name: str,
    object_name: str,
    now: Optional[datetime] = None,
    client=None,
) -> tuple[list, float]:
    """Return the snapshot rows and their age in hours.

    The age comes from the ``fetched_at`` object metadata written by the
    snapshot tool; a snapshot older than ``SNAPSHOT_MAX_AGE`` counts as missing.
    """
    if client is None:
        from google.cloud import storage

        client = storage.Client()
    blob = client.bucket(bucket_name).get_blob(object_name)
    if blob is None:
        raise LeagueSnapshotUnavailable("snapshot does not exist")
    try:
        fetched_at = datetime.fromisoformat(
            (blob.metadata or {})[SNAPSHOT_FETCHED_AT_KEY]
        )
    except (KeyError, TypeError, ValueError):
        raise LeagueSnapshotUnavailable("snapshot has no fetch time") from None
    if fetched_at.tzinfo is None:
        raise LeagueSnapshotUnavailable("snapshot fetch time has no time zone")
    age = (now or datetime.now(timezone.utc)) - fetched_at
    if age > SNAPSHOT_MAX_AGE or age < -SNAPSHOT_MAX_FUTURE_SKEW:
        raise LeagueSnapshotUnavailable("snapshot is too old")
    # Pin the generation so a concurrent upload cannot mix metadata and body.
    body = blob.download_as_bytes(if_generation_match=blob.generation)
    try:
        rows = json.loads(body)
    except ValueError:
        raise LeagueSnapshotUnavailable("snapshot is not JSON") from None
    try:
        validate_schedule_rows(rows)
    except ValueError:
        raise LeagueSnapshotUnavailable("snapshot is not a list") from None
    return rows, age.total_seconds() / 3600


def league_status(code) -> str:
    if code in SCHEDULED_STATUSES:
        return LEAGUE_SCHEDULED
    if code in POSTPONED_STATUSES:
        return LEAGUE_POSTPONED
    return LEAGUE_UNKNOWN


def _clean_team(name: str) -> str:
    return name.replace(" ", "").replace("校友", "")


def _clean_location(name: str) -> str:
    return name.replace(" ", "").replace("棒球場", "")


def _parse_start_and_duration(
    day: str, time_range: str, status: str
) -> tuple[datetime, int]:
    """``2026-12-25`` and ``11001330`` -> 11:00 Taipei and 150 minutes.

    Postponed rows sometimes carry text such as ``因雨延賽`` instead of a time;
    they keep midnight of their date so callers can still match the day.
    """
    game_day = datetime.strptime(day, "%Y-%m-%d").date()
    if len(time_range) != 8 or not time_range.isdigit():
        if status == LEAGUE_SCHEDULED:
            raise ValueError(f"Unexpected game time: {time_range!r}")
        return datetime.combine(game_day, datetime.min.time(), LOCAL_TIMEZONE), 0
    start = datetime.strptime(time_range[:4], "%H%M").time()
    end = datetime.strptime(time_range[4:], "%H%M").time()
    start_datetime = datetime.combine(game_day, start, tzinfo=LOCAL_TIMEZONE)
    end_datetime = datetime.combine(game_day, end, tzinfo=LOCAL_TIMEZONE)
    return start_datetime, int((end_datetime - start_datetime).total_seconds() // 60)


def team_games(
    rows: Iterable[dict], team_name: str, today: Optional[date] = None
) -> list[dict]:
    """Return the team's games as the crawler's game dictionaries.

    Keeps the seasons within one year of today, like the original crawler.
    Besides the original seven fields, each game has ``league_status``
    (scheduled, postponed or unknown), ``league_status_code`` (the raw code)
    and ``league_comment`` (the league's note, such as 因雨延賽). Callers must
    remove these three keys before building a ``Game``.
    """
    today = today or datetime.now(LOCAL_TIMEZONE).date()
    games = []
    for row in rows:
        guest = row.get("guest") or ""
        home = row.get("home") or ""
        if team_name not in guest and team_name not in home:
            continue
        season_year = int(row["year"])
        if abs(today.year - season_year) > 1:
            continue
        status_code = row.get("status")
        status = league_status(status_code)
        start_datetime, duration = _parse_start_and_duration(
            row["date"], row["time"], status
        )
        games.append(
            {
                "year": season_year,
                "season": int(row["half"]),
                "start_datetime": start_datetime.isoformat(),
                "duration": duration,
                "location": _clean_location(row.get("place") or ""),
                # The league lists the batting-first (guest) team before home.
                "home_team": _clean_team(home),
                "away_team": _clean_team(guest),
                "league_status": status,
                "league_status_code": status_code,
                "league_comment": row.get("comment") or None,
            }
        )
    games.sort(key=lambda game: game["start_datetime"])
    return games
