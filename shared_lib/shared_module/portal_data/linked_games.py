"""Games placed inside an event.

An activity with a ``game_id`` is that game: its title and time are always read
from ``games``, so a rescheduled or cancelled game never leaves an outdated
itinerary behind. The values stored on the activity are only a snapshot for a
game whose own fields are missing.
"""

from __future__ import annotations

from datetime import timedelta
from typing import Iterable

from sqlalchemy import select
from sqlalchemy.orm import Session

from ..settings import is_current_team
from .models import ActivityRecord, LegacyGameRecord


def linked_games(
    session: Session, activities: Iterable[ActivityRecord]
) -> dict[int, LegacyGameRecord]:
    ids = {row.game_id for row in activities if row.game_id is not None}
    if not ids:
        return {}
    return {
        game.id: game
        for game in session.scalars(
            select(LegacyGameRecord).where(LegacyGameRecord.id.in_(ids))
        )
    }


def game_itinerary(game: LegacyGameRecord) -> dict:
    """Title and time of a game as an itinerary entry."""
    opponent = game.away_team if is_current_team(game.home_team) else game.home_team
    cancelled = "（已取消）" if game.cancellation_time is not None else ""
    return {
        "title": f"比賽 vs {opponent}{cancelled}",
        "start_at": game.start_datetime,
        "end_at": (
            game.start_datetime + timedelta(minutes=game.duration)
            if game.duration
            else None
        ),
    }


def activity_itinerary(
    activity: ActivityRecord, games: dict[int, LegacyGameRecord]
) -> dict:
    game = games.get(activity.game_id)
    if game is not None and game.start_datetime and game.home_team and game.away_team:
        return game_itinerary(game)
    return {
        "title": activity.title,
        "start_at": activity.start_at,
        "end_at": activity.end_at,
    }
