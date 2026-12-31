"""Daily App nudges about game attendance.

- Players who have not replied get one reminder per game, from three days
  before the game.
- Officers get an alert at each stage (five, three and one day before the
  game) when fewer players than the minimum have replied that they can come.
  A stage missed by the schedule is skipped, not sent late.

The repository stores each notification once, so rerunning the job is safe.
"""

from dataclasses import dataclass
from datetime import date, datetime, time, timedelta, tzinfo
from typing import Callable

ATTENDING_REPLIES = frozenset({1, 3, 4})
REPLY_REMINDER_DAYS = 3
SHORTHANDED_ALERT_STAGES = (1, 3, 5)
SHORTHANDED_ALERT_DAYS = max(SHORTHANDED_ALERT_STAGES)
DEFAULT_MINIMUM_PLAYERS = 10
WEEKDAYS = "一二三四五六日"


@dataclass(frozen=True)
class NudgeSummary:
    reply_reminders: int = 0
    shorthanded_alerts: int = 0


def game_date(start: datetime, local_timezone: tzinfo) -> str:
    local = start.astimezone(local_timezone)
    return f"{local.month}/{local.day}（{WEEKDAYS[local.weekday()]}）"


def game_time(start: datetime, local_timezone: tzinfo) -> str:
    return start.astimezone(local_timezone).strftime("%H:%M")


def opponent(roster, is_current_team: Callable[[str], bool]) -> str:
    if roster.home_team and is_current_team(roster.home_team):
        return roster.away_team or "對手未定"
    return roster.home_team or "對手未定"


def reply_reminder(roster, local_timezone, is_current_team):
    unanswered = tuple(
        person_id
        for person_id, reply in roster.replies.items()
        if reply is None and person_id in roster.trackable
    )
    if not unanswered:
        return None
    start = roster.start_datetime
    place = f" @{roster.location}" if roster.location else ""
    return {
        "notification_type": "attendance_reminder",
        "title": f"{game_date(start, local_timezone)}的比賽等待你的回覆",
        "body": (
            f"{game_time(start, local_timezone)} vs "
            f"{opponent(roster, is_current_team)}{place}，"
            "能不能來都麻煩點進來回覆一下，幫幹部一個忙🙏"
        ),
        "game_id": roster.game_id,
        "recipient_ids": unanswered,
    }


def alert_stage(start: datetime, today: date):
    """The alert stage a game is in: 5, 3 or 1 days before (game day counts as 1)."""
    days_left = (start.date() - today).days
    return next(
        (stage for stage in SHORTHANDED_ALERT_STAGES if days_left <= stage), None
    )


def shorthanded_alert(
    roster, officer_ids, minimum_players, local_timezone, is_current_team, stage
):
    attending = sum(reply in ATTENDING_REPLIES for reply in roster.replies.values())
    if attending >= minimum_players or not officer_ids:
        return None
    unanswered = sum(
        reply is None and person_id in roster.trackable
        for person_id, reply in roster.replies.items()
    )
    start = roster.start_datetime
    game = (
        f"{game_date(start, local_timezone)}{game_time(start, local_timezone)} vs "
        f"{opponent(roster, is_current_team)}"
    )
    title_prefix = f"【人數警示】{game} 目前能到"
    body_prefix = f"距開賽 {stage} 天，"
    return {
        "notification_type": "attendance_reminder",
        "title": f"{title_prefix} {attending} 人",
        "body": f"{body_prefix}還有 {unanswered} 人待追蹤。",
        "game_id": roster.game_id,
        "recipient_ids": tuple(officer_ids),
        # Counts change between runs; one alert per game and stage.
        "dedupe_prefixes": (title_prefix, body_prefix),
    }


def run(
    repository,
    now: datetime,
    local_timezone: tzinfo,
    is_current_team: Callable[[str], bool],
    minimum_players: int = DEFAULT_MINIMUM_PLAYERS,
) -> NudgeSummary:
    # Whoever has not replied for a dozen games is no longer tracked, so an old
    # pause must not outlive that and hide them once they reply again.
    repository.release_lapsed_pauses(now)
    today = datetime.combine(
        now.astimezone(local_timezone).date(), time.min, tzinfo=local_timezone
    )
    reminder_end = today + timedelta(days=REPLY_REMINDER_DAYS + 1)
    alert_end = today + timedelta(days=SHORTHANDED_ALERT_DAYS + 1)
    rosters = repository.invited_game_rosters(now, max(reminder_end, alert_end))
    officer_ids = None
    reminders = alerts = 0
    # Officers hear about a short-handed game before members are nudged.
    for roster in rosters:
        stage = alert_stage(
            roster.start_datetime.astimezone(local_timezone), today.date()
        )
        if roster.start_datetime >= alert_end or stage is None:
            continue
        if officer_ids is None:
            officer_ids = repository.officer_recipient_ids()
        notification = shorthanded_alert(
            roster,
            officer_ids,
            minimum_players,
            local_timezone,
            is_current_team,
            stage,
        )
        if notification and repository.publish(**notification, now=now) is not None:
            alerts += 1
    for roster in rosters:
        if roster.start_datetime < reminder_end:
            notification = reply_reminder(roster, local_timezone, is_current_team)
            if notification and repository.publish(**notification, now=now) is not None:
                reminders += 1
    return NudgeSummary(reply_reminders=reminders, shorthanded_alerts=alerts)
