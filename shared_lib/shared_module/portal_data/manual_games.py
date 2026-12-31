"""Games that officers added by hand (0019).

``games`` holds every game; a row in ``manual_games`` says this one did not
come from the league site. A ``friendly`` never takes part in the schedule
sync. A ``league_extra`` is a league game the site does not list yet: once the
site lists it, the sync *adopts* it and it is an ordinary league game again.
"""

from __future__ import annotations

from dataclasses import dataclass
from datetime import datetime, timedelta
from typing import Callable

from sqlalchemy import select, text, update
from sqlalchemy.engine import Engine
from sqlalchemy.orm import Session

from ..settings import current_team, is_current_team, local_timezone
from .domain import ConflictError, ValidationError
from .models import LegacyGameRecord, ManualGameRecord

FRIENDLY = "friendly"
LEAGUE_EXTRA = "league_extra"
KINDS = frozenset({FRIENDLY, LEAGUE_EXTRA})
SIDES = frozenset({"home", "away"})
DURATION_MINUTES = range(30, 481)
LATEST_START = timedelta(days=366)
OPTIONS_SINCE = timedelta(days=730)
CREATE_LOCK_KEY = 1_900_190_001


class ManualGamesUnavailable(RuntimeError):
    """The database has not reached 0019 yet."""


class ReusedRequestKey(RuntimeError):
    """The same Idempotency-Key came with different values."""


@dataclass(frozen=True)
class NewGame:
    kind: str
    opponent: str
    side: str
    start_at: datetime
    duration_minutes: int
    location: str


def manual_games_ready(session: Session) -> bool:
    return bool(
        session.scalar(text("SELECT to_regclass('ntubtob.manual_games') IS NOT NULL"))
    )


def unadopted_game_kinds(engine: Engine) -> dict[int, str]:
    """``{game id: kind}`` of games that are still not on the league site.

    Empty against an older database. Any other failure is raised: treating it
    as "no manual games" would cancel all of them.
    """
    with Session(engine) as session:
        if not manual_games_ready(session):
            return {}
        return {
            game_id: kind
            for game_id, kind in session.execute(
                select(ManualGameRecord.game_id, ManualGameRecord.kind).where(
                    ManualGameRecord.adopted_at.is_(None)
                )
            )
        }


def adopt_game(engine: Engine, game_id: int, now: datetime) -> None:
    with Session(engine) as session, session.begin():
        session.execute(
            update(ManualGameRecord)
            .where(
                ManualGameRecord.game_id == game_id,
                ManualGameRecord.kind == LEAGUE_EXTRA,
                ManualGameRecord.adopted_at.is_(None),
            )
            .values(adopted_at=now)
        )


def _name(value: object, label: str, limit: int) -> str:
    if not isinstance(value, str):
        raise ValidationError(f"{label} is required")
    cleaned = value.strip()
    if not 1 <= len(cleaned) <= limit or not cleaned.isprintable():
        raise ValidationError(f"{label} must be one line of 1 to {limit} characters")
    return cleaned


class ManualGameRepository:
    def __init__(
        self, engine: Engine, require_manager: Callable[[Session, int], object]
    ):
        self.engine = engine
        # The Portal's own rule for who may manage events decides here too.
        self.require_manager = require_manager

    def _open(self, session: Session, actor_id: int) -> None:
        self.require_manager(session, actor_id)
        if not manual_games_ready(session):
            raise ManualGamesUnavailable()

    @staticmethod
    def _league_opponents(session: Session, now: datetime) -> tuple[str, ...]:
        outside_league = select(ManualGameRecord.game_id).where(
            ManualGameRecord.adopted_at.is_(None)
        )
        names = set()
        for home, away in session.execute(
            select(LegacyGameRecord.home_team, LegacyGameRecord.away_team)
            .where(
                LegacyGameRecord.start_datetime >= now - OPTIONS_SINCE,
                LegacyGameRecord.id.not_in(outside_league),
            )
            .distinct()
        ):
            names.update(
                name for name in (home, away) if name and not is_current_team(name)
            )
        return tuple(sorted(names))

    def options(self, actor_id: int, now: datetime) -> dict:
        with Session(self.engine) as session, session.begin():
            self._open(session, actor_id)
            locations = session.scalars(
                select(LegacyGameRecord.location)
                .where(
                    LegacyGameRecord.start_datetime >= now - OPTIONS_SINCE,
                    LegacyGameRecord.location.is_not(None),
                    LegacyGameRecord.location != "",
                )
                .distinct()
            ).all()
            return {
                "opponents": list(self._league_opponents(session, now)),
                "locations": sorted(locations),
            }

    def create(
        self,
        actor_id: int,
        game: NewGame,
        *,
        request_key: str,
        request_hash: str,
        now: datetime,
    ) -> tuple[dict, bool]:
        """Return ``(game, replayed)``; a retried request gets the first game."""
        with Session(self.engine) as session, session.begin():
            self._open(session, actor_id)
            session.execute(
                text("SELECT pg_advisory_xact_lock(:key)"), {"key": CREATE_LOCK_KEY}
            )
            earlier = session.scalar(
                select(ManualGameRecord).where(
                    ManualGameRecord.request_key == request_key
                )
            )
            if earlier is not None:
                if earlier.request_hash != request_hash:
                    raise ReusedRequestKey()
                stored = session.get(LegacyGameRecord, earlier.game_id)
                return self._projection(stored, earlier.kind), True

            record = self._validated(session, game, now)
            taken = session.scalar(
                select(LegacyGameRecord.id)
                .where(
                    LegacyGameRecord.start_datetime == record.start_datetime,
                    LegacyGameRecord.cancellation_time.is_(None),
                )
                .limit(1)
            )
            if taken is not None:
                raise ConflictError("a game already starts at this time")
            session.add(record)
            session.flush()
            session.add(
                ManualGameRecord(
                    game_id=record.id,
                    kind=game.kind,
                    request_key=request_key,
                    request_hash=request_hash,
                    created_by_person_id=actor_id,
                    created_at=now,
                )
            )
            session.flush()
            return self._projection(record, game.kind), False

    def _validated(
        self, session: Session, game: NewGame, now: datetime
    ) -> LegacyGameRecord:
        if game.kind not in KINDS:
            raise ValidationError("kind must be friendly or league_extra")
        if game.side not in SIDES:
            raise ValidationError("side must be home or away")
        if type(game.duration_minutes) is not int or (
            game.duration_minutes not in DURATION_MINUTES
        ):
            raise ValidationError("duration_minutes must be between 30 and 480")
        if not now < game.start_at <= now + LATEST_START:
            raise ValidationError("start_at must be within the coming year")
        if game.start_at.second or game.start_at.microsecond:
            raise ValidationError("start_at must be a whole minute")
        opponent = _name(game.opponent, "opponent", 50)
        location = _name(game.location, "location", 100)
        if is_current_team(opponent):
            raise ValidationError("opponent must be another team")
        # The sync matches names exactly, so a typo would never be adopted.
        if game.kind == LEAGUE_EXTRA and (
            opponent not in self._league_opponents(session, now)
        ):
            raise ValidationError("opponent must be a listed league team")
        local = game.start_at.astimezone(local_timezone)
        home, away = (
            (current_team, opponent)
            if game.side == "home"
            else (opponent, current_team)
        )
        return LegacyGameRecord(
            year=local.year,
            # Never 3: that would announce the game as a playoff game.
            season=1 if local.month <= 6 else 2,
            start_datetime=game.start_at,
            duration=game.duration_minutes,
            location=location,
            home_team=home,
            away_team=away,
        )

    @staticmethod
    def _projection(game: LegacyGameRecord, kind: str) -> dict:
        return {
            "id": game.id,
            "start_at": game.start_datetime,
            "duration_minutes": game.duration,
            "location": game.location,
            "home_team": game.home_team,
            "away_team": game.away_team,
            "invited": game.invitation_time is not None,
            "kind": kind,
        }
