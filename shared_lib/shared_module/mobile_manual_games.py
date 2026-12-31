"""Officers add games the league site does not list."""

from __future__ import annotations

from datetime import datetime, timezone
from typing import Callable

from .mobile_api import (
    BasicApiService,
    IdempotencyConflict,
    InvalidArgument,
    MobileApiError,
    MobilePrincipal,
    canonical_hash,
    secret_hash,
    utc_now,
)
from .mobile_events import EventManagementService, _instant, _text
from .portal_data.manual_games import ManualGamesUnavailable, NewGame, ReusedRequestKey


class ManualGameService:
    def __init__(self, games, *, clock: Callable[[], datetime] = utc_now):
        self.games, self.clock = games, clock

    @staticmethod
    def _call(operation):
        try:
            return EventManagementService._call(operation)
        except ManualGamesUnavailable:
            raise MobileApiError("adding games is not available yet") from None
        except ReusedRequestKey:
            raise IdempotencyConflict(
                "Idempotency-Key was used for another game"
            ) from None

    def options(self, principal: MobilePrincipal) -> dict:
        actor = EventManagementService._require_manager(principal)
        return self._call(lambda: self.games.options(actor, self.clock()))

    def create(
        self, principal: MobilePrincipal, body: dict, key: str
    ) -> tuple[dict, bool]:
        actor = EventManagementService._require_manager(principal)
        if not isinstance(key, str) or not 16 <= len(key) <= 200:
            raise InvalidArgument("Idempotency-Key required")
        game = NewGame(
            kind=_text(body, "kind"),
            opponent=_text(body, "opponent").strip(),
            side=_text(body, "side"),
            start_at=_instant(body, "start_at").astimezone(timezone.utc),
            duration_minutes=body.get("duration_minutes"),
            location=_text(body, "location").strip(),
        )
        request_hash = canonical_hash(
            {
                "kind": game.kind,
                "opponent": game.opponent,
                "side": game.side,
                "start_at": game.start_at.isoformat(),
                "duration_minutes": repr(game.duration_minutes),
                "location": game.location,
            }
        )
        created, replayed = self._call(
            lambda: self.games.create(
                actor,
                game,
                # Keys are per person: nobody can read a game by guessing one.
                request_key=secret_hash(f"{actor}:{key}"),
                request_hash=request_hash,
                now=self.clock(),
            )
        )
        return BasicApiService._public_game(created), replayed
