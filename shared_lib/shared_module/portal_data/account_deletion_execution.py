"""Administrator-run fulfillment of a self-service account deletion request.

Minimal scope (docs/planning/MINIMAL_ACCOUNT_DELETION.md, DEC-116): remove the
service account -- login identities, app sessions, device push registrations,
the app inbox, Apple provider credentials and identity-review conversations --
and scrub the identifiers that came with it. The administrator-managed team
Person and its attendance history are retained. No schema change is required: each identity is
kept as a disabled tombstone with a random subject so append-only audit rows stay
valid, and completion is recorded as ``identity_disabled`` access audits before
the request row itself is removed.

Apple refresh tokens are revoked before the database transaction. Apple
documents an empty HTTP 200 for already invalidated tokens, so a later retry of
the whole execution is safe. The transaction rechecks that the credentials did
not change in between; a new Apple login during that window aborts the run.
"""

from __future__ import annotations

from dataclasses import dataclass
from datetime import datetime
from typing import Callable, Optional
from uuid import uuid4

from sqlalchemy import delete, select, text
from sqlalchemy.engine import Engine
from sqlalchemy.orm import Session

from ..mobile_api import utc_now
from .attendance_pause import pauses_ready
from .models import (
    AccessAuditRecord,
    AccountDeletionRequestRecord,
    AppleProviderCodeExchangeRecord,
    AppleProviderCredentialRecord,
    AppleProviderNotificationRecord,
    AttendancePauseRecord,
    AuthIdentityRecord,
    IdentityReviewMessageRecord,
    IdentityReviewThreadRecord,
    LegacyLineUserRecord,
    MobileAuthExchangeRecord,
    MobileDeviceRegistrationRecord,
    MobileNotificationPreferenceRecord,
    MobileNotificationRecipientRecord,
    MobilePushPermissionReportRecord,
    MobileSessionRecord,
    PersonRecord,
)
from .notification_preference import preferences_ready
from .runtime import acquire_admin_event_locks

DELETED_SUBJECT_PREFIX = "deleted:"
DELETED_LINE_NICKNAME = "已刪除帳號"
AUDIT_REASON = "Account deletion request executed by administrator"

# Receives one encrypted Apple refresh token; must raise unless Apple confirmed.
AppleRevoke = Callable[[bytes], None]
# The Portal's own administrator check (legacy allowlist or persistent mode),
# called inside the transaction after the canonical advisory locks.
RequireAdmin = Callable[[Session, int], object]


class AccountDeletionError(RuntimeError):
    """Execution did not change anything; the message is a fixed, safe code."""

    def __init__(self, code: str):
        super().__init__(code)
        self.safe_code = code


@dataclass(frozen=True)
class PendingAccountDeletion:
    request_id: str
    person_id: int
    display_name: str
    requested_at: datetime
    providers: tuple[str, ...]


@dataclass(frozen=True)
class AccountDeletionResult:
    request_id: str
    person_id: int
    identities: int
    sessions: int
    apple_tokens_revoked: int


def _deleted_subject() -> str:
    return DELETED_SUBJECT_PREFIX + uuid4().hex


class AccountDeletionExecutor:
    def __init__(
        self,
        engine: Engine,
        *,
        require_admin: RequireAdmin,
        apple_revoke: Optional[AppleRevoke] = None,
        clock: Callable[[], datetime] = utc_now,
    ):
        if not callable(require_admin):
            raise ValueError("administrator check required")
        self.engine = engine
        self.require_admin = require_admin
        self.apple_revoke = apple_revoke
        self.clock = clock

    def list_pending(self) -> tuple[PendingAccountDeletion, ...]:
        with Session(self.engine) as session:
            rows = session.execute(
                select(AccountDeletionRequestRecord, PersonRecord)
                .join(
                    PersonRecord,
                    PersonRecord.id == AccountDeletionRequestRecord.person_id,
                )
                .order_by(AccountDeletionRequestRecord.requested_at)
            ).all()
            providers: dict[int, set[str]] = {}
            person_ids = [person.id for _, person in rows]
            if person_ids:
                for person_id, provider in session.execute(
                    select(AuthIdentityRecord.person_id, AuthIdentityRecord.provider)
                    .where(AuthIdentityRecord.person_id.in_(person_ids))
                    .where(AuthIdentityRecord.status == "linked")
                ):
                    providers.setdefault(person_id, set()).add(provider)
            return tuple(
                PendingAccountDeletion(
                    request.id,
                    person.id,
                    person.display_name,
                    request.requested_at,
                    tuple(sorted(providers.get(person.id, ()))),
                )
                for request, person in rows
            )

    def execute(self, actor_person_id: int, request_id: str) -> AccountDeletionResult:
        if type(actor_person_id) is not int or type(request_id) is not str:
            raise AccountDeletionError("invalid_input")
        credentials = self._apple_credentials_snapshot(request_id)
        if credentials and self.apple_revoke is None:
            raise AccountDeletionError("apple_revocation_not_configured")
        for _, encrypted in credentials.values():
            try:
                self.apple_revoke(encrypted)
            except Exception:
                raise AccountDeletionError("apple_revocation_failed") from None
        return self._delete(actor_person_id, request_id, credentials)

    def _apple_credentials_snapshot(self, request_id: str) -> dict:
        with Session(self.engine) as session:
            request = session.get(AccountDeletionRequestRecord, request_id)
            if request is None:
                raise AccountDeletionError("request_not_found")
            return {
                row.id: (row.refresh_token_hash, row.encrypted_refresh_token)
                for row in session.scalars(
                    select(AppleProviderCredentialRecord)
                    .join(
                        AuthIdentityRecord,
                        AuthIdentityRecord.id
                        == AppleProviderCredentialRecord.auth_identity_id,
                    )
                    .where(AuthIdentityRecord.person_id == request.person_id)
                )
            }

    def _delete(
        self, actor_person_id: int, request_id: str, credentials: dict
    ) -> AccountDeletionResult:
        with Session(self.engine) as session, session.begin():
            acquire_admin_event_locks(session)
            request = session.scalar(
                select(AccountDeletionRequestRecord)
                .where(AccountDeletionRequestRecord.id == request_id)
                .with_for_update()
            )
            if request is None:
                raise AccountDeletionError("request_not_found")
            target_id = request.person_id
            if target_id == actor_person_id:
                raise AccountDeletionError("self_deletion_not_allowed")
            try:
                self.require_admin(session, actor_person_id)
            except Exception:
                raise AccountDeletionError("active_admin_required") from None
            identities = session.scalars(
                select(AuthIdentityRecord)
                .where(AuthIdentityRecord.person_id == target_id)
                .order_by(AuthIdentityRecord.id)
                .with_for_update()
            ).all()
            identity_ids = [row.id for row in identities]
            current = {
                row.id: (row.refresh_token_hash, row.encrypted_refresh_token)
                for row in session.scalars(
                    select(AppleProviderCredentialRecord)
                    .where(
                        AppleProviderCredentialRecord.auth_identity_id.in_(
                            identity_ids or [-1]
                        )
                    )
                    .with_for_update()
                )
            }
            if current != credentials:
                raise AccountDeletionError("apple_credentials_changed")
            session_ids = list(
                session.scalars(
                    select(MobileSessionRecord.id).where(
                        MobileSessionRecord.auth_identity_id.in_(identity_ids or [-1])
                    )
                )
            )
            if session_ids:
                session.execute(
                    delete(MobileDeviceRegistrationRecord).where(
                        MobileDeviceRegistrationRecord.session_id.in_(session_ids)
                    )
                )
                session.execute(
                    delete(MobileAuthExchangeRecord).where(
                        MobileAuthExchangeRecord.session_id.in_(session_ids)
                    )
                )
                # Refresh tokens, attempts and idempotency records cascade.
                session.execute(
                    delete(MobileSessionRecord).where(
                        MobileSessionRecord.id.in_(session_ids)
                    )
                )
            # Push registrations without a session still identify the Person;
            # the app inbox (per-person read state) belongs to the account.
            for model in (
                MobileDeviceRegistrationRecord,
                MobileNotificationRecipientRecord,
            ):
                session.execute(delete(model).where(model.person_id == target_id))
            # 0015 permission reports; absent while services run against 0014.
            if session.scalar(
                text(
                    "SELECT to_regclass('ntubtob.mobile_push_permission_reports') "
                    "IS NOT NULL"
                )
            ):
                session.execute(
                    delete(MobilePushPermissionReportRecord).where(
                        MobilePushPermissionReportRecord.person_id == target_id
                    )
                )
            # 0017 notification preference; absent against older schemas.
            if preferences_ready(session):
                session.execute(
                    delete(MobileNotificationPreferenceRecord).where(
                        MobileNotificationPreferenceRecord.person_id == target_id
                    )
                )
            # 0018 attendance pause; absent against older schemas.
            if pauses_ready(session):
                session.execute(
                    delete(AttendancePauseRecord).where(
                        AttendancePauseRecord.person_id == target_id
                    )
                )
            if identity_ids:
                for model in (
                    AppleProviderCredentialRecord,
                    AppleProviderCodeExchangeRecord,
                    AppleProviderNotificationRecord,
                ):
                    session.execute(
                        delete(model).where(model.auth_identity_id.in_(identity_ids))
                    )
                thread_ids = list(
                    session.scalars(
                        select(IdentityReviewThreadRecord.id).where(
                            IdentityReviewThreadRecord.auth_identity_id.in_(
                                identity_ids
                            )
                        )
                    )
                )
                if thread_ids:
                    session.execute(
                        delete(IdentityReviewMessageRecord).where(
                            IdentityReviewMessageRecord.thread_id.in_(thread_ids)
                        )
                    )
                    session.execute(
                        delete(IdentityReviewThreadRecord).where(
                            IdentityReviewThreadRecord.id.in_(thread_ids)
                        )
                    )
            now = self.clock()
            line_subjects = [
                row.provider_subject for row in identities if row.provider == "line"
            ]
            if line_subjects:
                for legacy in session.scalars(
                    select(LegacyLineUserRecord)
                    .where(LegacyLineUserRecord.line_user_id.in_(line_subjects))
                    .with_for_update()
                ):
                    # Keep the row so legacy attendance stays with the Member.
                    legacy.line_user_id = _deleted_subject()
                    legacy.nickname = DELETED_LINE_NICKNAME
                    legacy.ignored = True
            for identity in identities:
                before = identity.status
                identity.status = "disabled"
                identity.person_id = None
                identity.provider_subject = _deleted_subject()
                identity.updated_at = now
                session.add(
                    AccessAuditRecord(
                        action="identity_disabled",
                        actor_person_id=actor_person_id,
                        target_person_id=target_id,
                        auth_identity_id=identity.id,
                        before_state={"status": before},
                        after_state={"status": "disabled", "account_deleted": True},
                        reason=AUDIT_REASON,
                        request_id=f"account-deletion-{request_id}-{identity.id}",
                        created_at=now,
                    )
                )
            session.flush()
            session.delete(request)
            return AccountDeletionResult(
                request_id,
                target_id,
                len(identities),
                len(session_ids),
                len(credentials),
            )
