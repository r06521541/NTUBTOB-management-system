"""Read the league schedule JSON and turn it into game dictionaries.

The league schedule page (``schedule.php``) renders rows from the public
``get_allschedule.php`` endpoint. Reading that JSON directly avoids a
headless browser and exposes each game's status: postponed or delayed games
stay listed with a status instead of disappearing, while cancelled games
are simply removed.
"""

from datetime import date, datetime, timedelta, timezone
from typing import Iterable, Optional
from urllib.parse import urljoin

LOCAL_TIMEZONE = timezone(timedelta(hours=8))  # Asia/Taipei, no DST
SCHEDULE_DATA_PATH = "get_allschedule.php"
REQUEST_TIMEOUT_SECONDS = 20

# Statuses for games that will not be played at the listed time. ``pastpone``
# is a misspelling that appears in the league data.
NOT_PLAYED_STATUSES = frozenset({"postpone", "pastpone", "delay", "suspended"})


def schedule_data_url(schedule_page_url: str) -> str:
    return urljoin(schedule_page_url, SCHEDULE_DATA_PATH)


def fetch_schedule_rows(schedule_page_url: str) -> list:
    import requests

    response = requests.get(
        schedule_data_url(schedule_page_url), timeout=REQUEST_TIMEOUT_SECONDS
    )
    response.raise_for_status()
    rows = response.json()
    if not isinstance(rows, list):
        raise ValueError("League schedule data is not a list")
    return rows


def _clean_team(name: str) -> str:
    return name.replace(" ", "").replace("校友", "")


def _clean_location(name: str) -> str:
    return name.replace(" ", "").replace("棒球場", "")


def _parse_start_and_duration(day: str, time_range: str) -> tuple[datetime, int]:
    """``2026-12-25`` and ``11001330`` -> 11:00 Taipei and 150 minutes."""
    game_day = datetime.strptime(day, "%Y-%m-%d").date()
    if len(time_range) != 8 or not time_range.isdigit():
        raise ValueError(f"Unexpected game time: {time_range!r}")
    start = datetime.strptime(time_range[:4], "%H%M").time()
    end = datetime.strptime(time_range[4:], "%H%M").time()
    start_datetime = datetime.combine(game_day, start, tzinfo=LOCAL_TIMEZONE)
    end_datetime = datetime.combine(game_day, end, tzinfo=LOCAL_TIMEZONE)
    return start_datetime, int((end_datetime - start_datetime).total_seconds() // 60)


def team_games(
    rows: Iterable[dict], team_name: str, today: Optional[date] = None
) -> list[dict]:
    """Return the team's scheduled games as the crawler's game dictionaries.

    Keeps the seasons within one year of today, like the original crawler,
    and leaves out postponed, delayed and suspended games.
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
        if row.get("status") in NOT_PLAYED_STATUSES:
            continue
        start_datetime, duration = _parse_start_and_duration(row["date"], row["time"])
        games.append(
            {
                "year": season_year,
                "season": int(row["half"]),
                "start_datetime": start_datetime.isoformat(),
                "duration": duration,
                "location": _clean_location(row.get("place") or ""),
                # The league lists the batting-first (guest) team before the home team.
                "home_team": _clean_team(home),
                "away_team": _clean_team(guest),
            }
        )
    games.sort(key=lambda game: game["start_datetime"])
    return games
