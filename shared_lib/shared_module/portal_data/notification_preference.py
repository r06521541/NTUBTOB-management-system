"""Who wants game invitations in the App first, and whether the App reaches them.

Step 1 only records the choice; LINE announcements still go to everybody.
A person counts as reachable when the phone that reported last allows
notifications, reported within 30 days and is still signed in with an active
push registration. Losing any of these never changes the stored choice.
"""

from __future__ import annotations

from dataclasses import dataclass
from datetime import datetime, timedelta
from typing import Iterable, Optional

from sqlalchemy import select, text
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.engine import Engine
from sqlalchemy.orm import Session

from .models import (
    MobileDeviceRegistrationRecord,
    MobileNotificationPreferenceRecord,
    MobilePushPermissionReportRecord,
    MobileSessionRecord,
)

ASK_AGAIN_AFTER = timedelta(days=30)
MAX_DECLINES = 2
REACHABLE_WITHIN = timedelta(days=30)
CHOICES = frozenset({"app_first", "line", "later"})


class NotificationPreferenceUnavailable(RuntimeError):
    """The database has not reached 0017 yet."""


@dataclass(frozen=True)
class NotificationPreference:
    app_first: bool
    app_reachable: bool
    should_ask: bool


def preferences_ready(session: Session) -> bool:
    return bool(
        session.scalar(
            text(
                "SELECT to_regclass('ntubtob.mobile_notification_preferences') "
                "IS NOT NULL"
            )
        )
    )


def should_ask(
    app_first: bool, decline_count: int, last_asked_at: Optional[datetime], now
) -> bool:
    return (
        not app_first
        and decline_count < MAX_DECLINES
        and (last_asked_at is None or now - last_asked_at >= ASK_AGAIN_AFTER)
    )


def reachable_person_ids(
    session: Session, person_ids: Iterable[int], now: datetime
) -> frozenset[int]:
    person_ids = tuple(person_ids)
    if not person_ids:
        return frozenset()
    report = MobilePushPermissionReportRecord
    latest = {
        person_id: (installation, status, reported_at)
        for person_id, installation, status, reported_at in session.execute(
            select(
                report.person_id,
                report.installation_id_hash,
                report.status,
                report.reported_at,
            )
            .where(report.person_id.in_(person_ids))
            .order_by(report.reported_at, report.id)
        )
    }
    device = MobileDeviceRegistrationRecord
    signed_in = {
        (person_id, installation)
        for person_id, installation in session.execute(
            select(device.person_id, device.installation_id_hash)
            .join(MobileSessionRecord, MobileSessionRecord.id == device.session_id)
            .where(
                device.person_id.in_(person_ids),
                device.provider == "fcm",
                device.status == "active",
                MobileSessionRecord.status == "active",
                MobileSessionRecord.refresh_family_expires_at > now,
            )
        )
    }
    return frozenset(
        person_id
        for person_id, (installation, status, reported_at) in latest.items()
        if status == "granted"
        and now - reported_at <= REACHABLE_WITHIN
        and (person_id, installation) in signed_in
    )


class NotificationPreferenceRepository:
    def __init__(self, engine: Engine):
        self.engine = engine

    @staticmethod
    def _require_ready(session: Session) -> None:
        if not preferences_ready(session):
            raise NotificationPreferenceUnavailable()

    @staticmethod
    def _snapshot(session: Session, person_id: int, row, now) -> NotificationPreference:
        app_first = row is not None and row.app_first
        return NotificationPreference(
            app_first=app_first,
            app_reachable=person_id in reachable_person_ids(session, [person_id], now),
            should_ask=should_ask(
                app_first,
                0 if row is None else row.decline_count,
                None if row is None else row.last_asked_at,
                now,
            ),
        )

    def get(self, person_id: int, now: datetime) -> NotificationPreference:
        with Session(self.engine) as session:
            self._require_ready(session)
            row = session.get(MobileNotificationPreferenceRecord, person_id)
            return self._snapshot(session, person_id, row, now)

    def choose(
        self, person_id: int, choice: str, now: datetime
    ) -> NotificationPreference:
        if choice not in CHOICES:
            raise ValueError("notification preference choice is invalid")
        with Session(self.engine) as session, session.begin():
            self._require_ready(session)
            session.execute(
                insert(MobileNotificationPreferenceRecord)
                .values(
                    person_id=person_id,
                    app_first=False,
                    decline_count=0,
                    updated_at=now,
                )
                .on_conflict_do_nothing(index_elements=["person_id"])
            )
            row = session.get(
                MobileNotificationPreferenceRecord, person_id, with_for_update=True
            )
            if choice == "app_first":
                row.app_first = True
            elif choice == "line":
                # Turning it off is a clear answer, so the App stops asking.
                row.app_first = False
                row.decline_count = MAX_DECLINES
            elif should_ask(row.app_first, row.decline_count, row.last_asked_at, now):
                # A repeated "later" (retry, second phone) counts only once.
                row.decline_count += 1
                row.last_asked_at = now
            row.updated_at = now
            session.flush()
            return self._snapshot(session, person_id, row, now)

    def app_first_summary(self, person_ids: Iterable[int], now) -> Optional[dict]:
        """How many of these people chose the App, and how many it reaches."""
        with Session(self.engine) as session:
            if not preferences_ready(session):
                return None
            chosen = tuple(
                session.scalars(
                    select(MobileNotificationPreferenceRecord.person_id).where(
                        MobileNotificationPreferenceRecord.app_first.is_(True),
                        MobileNotificationPreferenceRecord.person_id.in_(
                            tuple(person_ids)
                        ),
                    )
                )
            )
            return {
                "chosen": len(chosen),
                "reachable": len(reachable_person_ids(session, chosen, now)),
            }
