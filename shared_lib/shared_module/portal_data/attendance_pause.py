"""People who paused game attendance reminders (0018).

A paused person gets no reply reminder and does not count as "待追蹤"; game
announcements, cancellations and replying itself are unaffected. The pause
ends when it is switched off, or by itself once the person has not replied to
any of the latest ``TRACKING_HISTORY_GAMES`` invited games: they are not
tracked at that point anyway, so their next reply starts tracking as usual.
"""

from __future__ import annotations

from datetime import datetime

from sqlalchemy import delete, or_, select, text
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.engine import Engine
from sqlalchemy.orm import Session

from .models import (
    AttendancePauseRecord,
    LegacyGameAttendanceReplyRecord,
    LegacyGameRecord,
    LegacyMemberRecord,
)

# How many invited, not cancelled games back a reply keeps a player tracked.
TRACKING_HISTORY_GAMES = 12


class AttendancePauseUnavailable(RuntimeError):
    """The database has not reached 0018 yet."""


def pauses_ready(session: Session) -> bool:
    return bool(
        session.scalar(
            text("SELECT to_regclass('ntubtob.attendance_pauses') IS NOT NULL")
        )
    )


def paused_person_ids(session: Session) -> frozenset[int]:
    """Everybody paused now; nobody against an older database."""
    if not pauses_ready(session):
        return frozenset()
    return frozenset(session.scalars(select(AttendancePauseRecord.person_id)))


def store_pause(
    session: Session, person_id: int, paused: bool, actor_person_id: int, now: datetime
) -> None:
    """Repeating the same choice changes nothing."""
    if not pauses_ready(session):
        raise AttendancePauseUnavailable()
    if paused:
        session.execute(
            insert(AttendancePauseRecord)
            .values(
                person_id=person_id,
                paused_by_person_id=actor_person_id,
                paused_at=now,
            )
            .on_conflict_do_nothing(index_elements=["person_id"])
        )
    else:
        session.execute(
            delete(AttendancePauseRecord).where(
                AttendancePauseRecord.person_id == person_id
            )
        )


def release_lapsed_pauses(session: Session, now: datetime) -> int:
    """End pauses of people without a reply to the latest games."""
    if not pauses_ready(session):
        return 0
    invited = (
        LegacyGameRecord.invitation_time.is_not(None),
        LegacyGameRecord.cancellation_time.is_(None),
    )
    recent = (
        select(LegacyGameRecord.id)
        .where(*invited, LegacyGameRecord.start_datetime < now)
        .order_by(LegacyGameRecord.start_datetime.desc(), LegacyGameRecord.id.desc())
        .limit(TRACKING_HISTORY_GAMES)
    )
    upcoming = select(LegacyGameRecord.id).where(
        *invited, LegacyGameRecord.start_datetime >= now
    )
    reply = LegacyGameAttendanceReplyRecord
    replied = (
        select(reply.id)
        .where(
            or_(
                reply.person_id == AttendancePauseRecord.person_id,
                reply.member_id.in_(
                    select(LegacyMemberRecord.id).where(
                        LegacyMemberRecord.person_id == AttendancePauseRecord.person_id
                    )
                ),
            ),
            or_(reply.game_id.in_(recent), reply.game_id.in_(upcoming)),
        )
        .correlate(AttendancePauseRecord)
        .exists()
    )
    return session.execute(
        delete(AttendancePauseRecord)
        .where(~replied)
        .execution_options(synchronize_session=False)
    ).rowcount


class AttendancePauseRepository:
    """A person's own switch."""

    def __init__(self, engine: Engine):
        self.engine = engine

    def get(self, person_id: int) -> bool:
        with Session(self.engine) as session:
            if not pauses_ready(session):
                raise AttendancePauseUnavailable()
            return session.get(AttendancePauseRecord, person_id) is not None

    def choose(self, person_id: int, paused: bool, now: datetime) -> bool:
        with Session(self.engine) as session, session.begin():
            store_pause(session, person_id, paused, person_id, now)
        return paused
