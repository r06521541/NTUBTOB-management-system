"""App notifications that schedules send on their own, without an officer.

Officer publishing (``MobileRepository.commit_notification_publish``) always
writes a publish audit row. A system notification has none, which is how a
later run recognises what it already sent: one notification per
(type, game, title). Runs serialise on one advisory lock, so a retried or
overlapping schedule never sends the same notification twice. The push channel
starts ``pending`` and the existing push drain job delivers it.
"""

from __future__ import annotations

from dataclasses import dataclass
from datetime import datetime, timedelta
from typing import Mapping, Optional

from sqlalchemy import exists, select, text
from sqlalchemy.engine import Engine
from sqlalchemy.orm import Session

from .domain import is_qualification_active
from .models import (
    LegacyGameAttendanceReplyRecord,
    LegacyGameRecord,
    LegacyMemberRecord,
    MobileNotificationDeliveryRecord,
    MobileNotificationPublishAuditRecord,
    MobileNotificationRecipientRecord,
    MobileNotificationRecord,
    PersonQualificationRecord,
    PersonRecord,
)

SYSTEM_NOTIFICATION_LOCK_KEY = 0x4E545542 + 0x200000
SYSTEM_NOTIFICATION_TYPES = frozenset({"attendance_reminder", "game_reminder"})
MAX_SYSTEM_RECIPIENTS = 500


@dataclass(frozen=True)
class GameRoster:
    """An invited, not cancelled game and each team player's latest reply."""

    game_id: int
    start_datetime: datetime
    home_team: Optional[str]
    away_team: Optional[str]
    location: Optional[str]
    replies: Mapping[int, Optional[int]]


class SystemNotificationRepository:
    def __init__(self, engine: Engine):
        self.engine = engine

    def invited_game_rosters(
        self, start_from: datetime, start_before: datetime
    ) -> list[GameRoster]:
        """Rosters for invited, not cancelled games starting in the window."""
        with Session(self.engine) as session:
            games = session.scalars(
                select(LegacyGameRecord)
                .where(
                    LegacyGameRecord.invitation_time.is_not(None),
                    LegacyGameRecord.cancellation_time.is_(None),
                    LegacyGameRecord.start_datetime >= start_from,
                    LegacyGameRecord.start_datetime < start_before,
                )
                .order_by(LegacyGameRecord.start_datetime, LegacyGameRecord.id)
            ).all()
            if not games:
                return []
            people = session.execute(
                select(
                    PersonRecord.id, LegacyMemberRecord.id, PersonQualificationRecord
                )
                .outerjoin(
                    LegacyMemberRecord,
                    LegacyMemberRecord.person_id == PersonRecord.id,
                )
                .join(
                    PersonQualificationRecord,
                    PersonQualificationRecord.person_id == PersonRecord.id,
                )
                .where(
                    PersonRecord.portal_status == "active",
                    PersonQualificationRecord.qualification == "team_player",
                )
                .order_by(PersonRecord.id)
            ).all()
            replies = session.scalars(
                select(LegacyGameAttendanceReplyRecord)
                .where(
                    LegacyGameAttendanceReplyRecord.game_id.in_(
                        [game.id for game in games]
                    )
                )
                .order_by(
                    LegacyGameAttendanceReplyRecord.game_id,
                    LegacyGameAttendanceReplyRecord.updated_at.desc(),
                    LegacyGameAttendanceReplyRecord.id.desc(),
                )
            ).all()
        member_people = {
            member_id: person_id
            for person_id, member_id, _qualification in people
            if member_id is not None
        }
        latest = {}
        for reply in replies:
            person_id = reply.person_id or member_people.get(reply.member_id)
            if person_id is not None:
                latest.setdefault((reply.game_id, person_id), reply.reply)
        rosters = []
        for game in games:
            players = {
                person_id
                for person_id, _member_id, qualification in people
                if is_qualification_active(
                    qualification.status,
                    qualification.valid_from,
                    qualification.valid_until,
                    game.start_datetime,
                )
            }
            rosters.append(
                GameRoster(
                    game_id=game.id,
                    start_datetime=game.start_datetime,
                    home_team=game.home_team,
                    away_team=game.away_team,
                    location=game.location,
                    replies={
                        person_id: latest.get((game.id, person_id))
                        for person_id in sorted(players)
                    },
                )
            )
        return rosters

    def officer_recipient_ids(self) -> tuple[int, ...]:
        """Active officers and administrators, as the App grants officer tools."""
        with Session(self.engine) as session:
            return tuple(
                session.scalars(
                    select(PersonRecord.id)
                    .where(
                        PersonRecord.portal_status == "active",
                        PersonRecord.portal_access_level.in_(("officer", "admin")),
                    )
                    .order_by(PersonRecord.id)
                )
            )

    def publish(
        self,
        *,
        notification_type: str,
        title: str,
        body: str,
        game_id: int,
        recipient_ids,
        now: datetime,
    ) -> Optional[int]:
        """Store the notification once; return its id, or None if already sent."""
        if notification_type not in SYSTEM_NOTIFICATION_TYPES:
            raise ValueError("system notification type is not allowed")
        if not 1 <= len(title) <= 120 or not 1 <= len(body) <= 500:
            raise ValueError("system notification text is outside bounds")
        recipients = tuple(sorted(set(recipient_ids)))
        if not recipients or len(recipients) > MAX_SYSTEM_RECIPIENTS:
            raise ValueError("system notification recipients are outside bounds")
        with Session(self.engine) as session, session.begin():
            session.execute(
                text("SELECT pg_advisory_xact_lock(:key)"),
                {"key": SYSTEM_NOTIFICATION_LOCK_KEY},
            )
            already_sent = session.scalar(
                select(MobileNotificationRecord.id)
                .where(
                    MobileNotificationRecord.notification_type == notification_type,
                    MobileNotificationRecord.destination_type == "game",
                    MobileNotificationRecord.destination_game_id == game_id,
                    MobileNotificationRecord.title == title,
                    ~exists().where(
                        MobileNotificationPublishAuditRecord.notification_id
                        == MobileNotificationRecord.id
                    ),
                )
                .limit(1)
            )
            if already_sent is not None:
                return None
            record = MobileNotificationRecord(
                notification_type=notification_type,
                title=title,
                body=body,
                destination_type="game",
                destination_game_id=game_id,
                created_at=now,
                visible_until=now + timedelta(days=90),
            )
            session.add(record)
            session.flush()
            session.add_all(
                MobileNotificationRecipientRecord(
                    notification_id=record.id, person_id=person_id, created_at=now
                )
                for person_id in recipients
            )
            session.add_all(
                MobileNotificationDeliveryRecord(
                    notification_id=record.id,
                    channel=channel,
                    status=status,
                    attempt_count=0,
                    retryable=retryable,
                    created_at=now,
                    updated_at=now,
                )
                for channel, status, retryable in (
                    ("in_app", "succeeded", False),
                    ("push", "pending", True),
                )
            )
            return record.id
