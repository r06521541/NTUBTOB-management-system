"""Games placed inside an event.

An activity with a ``game_id`` is that game: its title and time are always read
from ``games``, so a rescheduled or cancelled game never leaves an outdated
itinerary behind. The values stored on the activity are only a snapshot for a
game whose own fields are missing.
"""

from __future__ import annotations

from datetime import datetime, timedelta
from typing import Iterable

from sqlalchemy import select
from sqlalchemy.orm import Session

from ..settings import is_current_team
from .domain import ConflictError
from .manual_games import FRIENDLY, manual_games_ready
from .models import ActivityRecord, LegacyGameRecord, ManualGameRecord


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


def cancellable_friendlies(
    session: Session, games: dict[int, LegacyGameRecord], now: datetime
) -> frozenset[int]:
    """Friendlies that are still on and have not started.

    League games are never included: only the league decides about those.
    """
    upcoming = {
        game.id
        for game in games.values()
        if game.cancellation_time is None
        and game.start_datetime is not None
        and game.start_datetime > now
    }
    if not upcoming or not manual_games_ready(session):
        return frozenset()
    return frozenset(
        session.scalars(
            select(ManualGameRecord.game_id).where(
                ManualGameRecord.game_id.in_(upcoming),
                ManualGameRecord.kind == FRIENDLY,
            )
        )
    )


def cancel_friendlies(
    session: Session, event_id: int, game_ids: frozenset[int], now: datetime
) -> tuple[dict, ...]:
    """Cancel friendlies of one event; all of them or, on any doubt, none."""
    games = {
        game.id: game
        for game in session.scalars(
            select(LegacyGameRecord)
            .where(
                LegacyGameRecord.id.in_(game_ids),
                LegacyGameRecord.id.in_(
                    select(ActivityRecord.game_id).where(
                        ActivityRecord.event_id == event_id,
                        ActivityRecord.game_id.is_not(None),
                    )
                ),
            )
            .order_by(LegacyGameRecord.id)
            .with_for_update()
            .execution_options(populate_existing=True)
        )
    }
    if cancellable_friendlies(session, games, now) != game_ids:
        raise ConflictError("only upcoming friendlies of this event can be cancelled")
    for game in games.values():
        game.cancellation_time = now
    return tuple(
        {
            "start_at": game.start_datetime,
            "home_team": game.home_team,
            "away_team": game.away_team,
        }
        for game in games.values()
    )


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
