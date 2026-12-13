"""Game-day morning rain advisory: one App notification plus one LINE broadcast.

Runs on the morning of a game day. When the forecast rain probability during
today's games reaches the threshold, team players get an App notification and
the LINE official account broadcasts the same text. The App notification is
stored once per game day (see SystemNotificationRepository.publish), and LINE
is only sent when that store created it, so a rerun sends nothing twice.
"""

from datetime import datetime, time, timedelta, tzinfo
from typing import Callable, Optional

RAIN_PROBABILITY_THRESHOLD = 50
RAIN_ELEMENT = "3小時降雨機率"
GAME_HOURS = timedelta(hours=3)
DATETIME_FORMAT = "%Y-%m-%dT%H:%M:%S%z"


def max_rain_probability(
    location_data: dict, begin: datetime, end: datetime
) -> Optional[int]:
    """Highest 3-hour rain probability overlapping [begin, end), if forecast."""
    element = next(
        item
        for item in location_data["WeatherElement"]
        if item["ElementName"] == RAIN_ELEMENT
    )
    values = []
    for entry in element["Time"]:
        start = datetime.strptime(entry["StartTime"], DATETIME_FORMAT)
        finish = (
            datetime.strptime(entry["EndTime"], DATETIME_FORMAT)
            if entry.get("EndTime")
            else start + timedelta(hours=3)
        )
        if start < end and finish > begin:
            values.append(int(entry["ElementValue"][0]["ProbabilityOfPrecipitation"]))
    return max(values) if values else None


def advisory_text(location: Optional[str], probability: int) -> tuple[str, str]:
    title = f"今天{location}可能下雨☔" if location else "今天比賽可能下雨☔"
    body = (
        f"比賽時段降雨機率最高 {probability}%。"
        "會不會延賽以聯盟和幹部通知為準，出門前再看一下訊息！"
    )
    return title, body


def run(
    repository,
    rain_probability: Callable[[Optional[str], datetime, datetime], Optional[int]],
    broadcast: Callable[[str], None],
    now: datetime,
    local_timezone: tzinfo,
) -> str:
    tomorrow = datetime.combine(
        now.astimezone(local_timezone).date() + timedelta(days=1),
        time.min,
        tzinfo=local_timezone,
    )
    rosters = repository.invited_game_rosters(now, tomorrow)
    if not rosters:
        return "no_games"
    first, last = rosters[0], rosters[-1]
    probability = rain_probability(
        first.location, first.start_datetime, last.start_datetime + GAME_HOURS
    )
    if probability is None:
        return "weather_unavailable"
    if probability < RAIN_PROBABILITY_THRESHOLD:
        return "dry"
    recipients = sorted({person for roster in rosters for person in roster.replies})
    if not recipients:
        return "no_recipients"
    title, body = advisory_text(first.location, probability)
    created = repository.publish(
        notification_type="game_reminder",
        title=title,
        body=body,
        game_id=first.game_id,
        recipient_ids=recipients,
        now=now,
    )
    if created is None:
        return "already_sent"
    broadcast(f"{title}\n{body}")
    return "sent"
