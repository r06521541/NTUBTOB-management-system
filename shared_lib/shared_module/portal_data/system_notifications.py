"""App notifications that schedules send on their own, without an officer.

Officer publishing (``MobileRepository.commit_notification_publish``) always
writes a publish audit row. A system notification has none, which is how a
later run recognises what it already sent: one notification per
(type, game, title). Runs serialise on one advisory lock, so a retried or
overlapping schedule never sends the same notification twice. The push channel
starts ``pending``; the commit starts the push drain job, which delivers it.
"""

from __future__ import annotations

from collections import defaultdict
from dataclasses import dataclass
from datetime import datetime, timedelta
from typing import Mapping, Optional

from sqlalchemy import and_, exists, select, text
from sqlalchemy.engine import Engine
from sqlalchemy.orm import Session

from ..push_trigger import drain_after_commit
from .attendance_pause import (
    TRACKING_HISTORY_GAMES,
    paused_person_ids,
    release_lapsed_pauses,
)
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
SYSTEM_NOTIFICATION_TYPES = frozenset(
    {"attendance_reminder", "game_reminder", "game_change"}
)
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
    # Players who replied at least once in the previous
    # ``TRACKING_HISTORY_GAMES`` invited games and have not paused reminders
    # ("待追蹤" when unanswered).
    trackable: frozenset = frozenset()


def _like_prefix(prefix: str) -> str:
    escaped = prefix.replace("\\", "\\\\").replace("%", "\\%").replace("_", "\\_")
    return f"{escaped}%"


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
            return self._rosters(session, games)

    def release_lapsed_pauses(self, now: datetime) -> int:
        with Session(self.engine) as session, session.begin():
            return release_lapsed_pauses(session, now)

    def rosters_for_games(self, game_ids) -> list[GameRoster]:
        """Rosters for these games, invited or not, cancelled or not.

        Used to tell the same team players about a cancellation or change.
        """
        with Session(self.engine) as session:
            games = session.scalars(
                select(LegacyGameRecord)
                .where(
                    LegacyGameRecord.id.in_(tuple(game_ids)),
                    LegacyGameRecord.start_datetime.is_not(None),
                )
                .order_by(LegacyGameRecord.start_datetime, LegacyGameRecord.id)
            ).all()
            return self._rosters(session, games)

    @staticmethod
    def _rosters(session, games) -> list[GameRoster]:
        if not games:
            return []
        history = session.scalars(
            select(LegacyGameRecord)
            .where(
                LegacyGameRecord.invitation_time.is_not(None),
                LegacyGameRecord.cancellation_time.is_(None),
                LegacyGameRecord.start_datetime.is_not(None),
                LegacyGameRecord.start_datetime < games[-1].start_datetime,
            )
            .order_by(
                LegacyGameRecord.start_datetime.desc(),
                LegacyGameRecord.id.desc(),
            )
            .limit(TRACKING_HISTORY_GAMES + len(games))
        ).all()
        people = session.execute(
            select(PersonRecord.id, LegacyMemberRecord.id, PersonQualificationRecord)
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
                    {game.id for game in games} | {game.id for game in history}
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
        replied_games = defaultdict(set)
        for game_id, person_id in latest:
            replied_games[person_id].add(game_id)
        paused = paused_person_ids(session)
        rosters = []
        for game in games:
            prior_ids = {
                prior.id
                for prior in [
                    item
                    for item in history
                    if item.id != game.id and item.start_datetime < game.start_datetime
                ][:TRACKING_HISTORY_GAMES]
            }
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
                    trackable=frozenset(
                        person_id
                        for person_id in players
                        if person_id not in paused
                        and replied_games[person_id] & prior_ids
                    ),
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
        dedupe_prefixes: Optional[tuple[str, str]] = None,
    ) -> Optional[int]:
        """Store the notification once; return its id, or None if already sent.

        A notification counts as sent when one of the same type for the same
        game has the same title, or, with ``dedupe_prefixes``, a title and body
        that start with those prefixes (for texts that carry live counts).
        """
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
                    (
                        MobileNotificationRecord.title == title
                        if dedupe_prefixes is None
                        else and_(
                            MobileNotificationRecord.title.like(
                                _like_prefix(dedupe_prefixes[0]), escape="\\"
                            ),
                            MobileNotificationRecord.body.like(
                                _like_prefix(dedupe_prefixes[1]), escape="\\"
                            ),
                        )
                    ),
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
            drain_after_commit(session)
            return record.id
