"""One "account activated" push for applicants who waited for approval (0016).

A pending applicant may leave a push token bound to their pending sign-in
identity. The push drain then looks at that identity: once an administrator
links it, one push is sent and the row deleted; rows of refused, blocked or
long-pending identities are deleted unsent. Nothing else reads these rows,
and no Person or session is ever created from them.
"""

from __future__ import annotations

from dataclasses import dataclass
from datetime import datetime, timedelta

from sqlalchemy import Engine, delete, select, text, update
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.orm import Session

from .models import AuthIdentityRecord, MobileActivationPushTokenRecord

ACTIVATION_TITLE = "帳號開通了 🎉"
ACTIVATION_BODY = "幹部已經確認你的身分。打開 App 再登入一次，就能開始使用囉！"
ACTIVATION_DATA = {"type": "account_activated"}
PENDING_LIMIT = timedelta(days=60)
MAX_ATTEMPTS = 5


class ActivationPushUnavailable(RuntimeError):
    """The database has not reached 0016 yet."""


class ActivationIdentityNotPending(RuntimeError):
    """Only a pending identity may leave an activation token."""


@dataclass(frozen=True)
class ActivationTarget:
    id: int
    token_ciphertext: str


def _available(session: Session) -> bool:
    return (
        session.scalar(
            text("SELECT to_regclass('ntubtob.mobile_activation_push_tokens')")
        )
        is not None
    )


class ActivationPushRepository:
    def __init__(self, engine: Engine):
        self.engine = engine

    def register(
        self,
        identity_id: int,
        *,
        installation_id_hash: str,
        platform: str,
        token_hash: str,
        token_ciphertext: str,
        now: datetime,
    ) -> None:
        with Session(self.engine) as session, session.begin():
            if not _available(session):
                raise ActivationPushUnavailable("activation push is unavailable")
            identity = session.scalar(
                select(AuthIdentityRecord)
                .where(AuthIdentityRecord.id == identity_id)
                .with_for_update()
            )
            if identity is None or identity.status != "pending":
                raise ActivationIdentityNotPending("open pending identity required")
            # A token moved to another pending identity stays with the newest.
            session.execute(
                delete(MobileActivationPushTokenRecord).where(
                    MobileActivationPushTokenRecord.token_hash == token_hash,
                    MobileActivationPushTokenRecord.auth_identity_id != identity_id,
                )
            )
            statement = insert(MobileActivationPushTokenRecord).values(
                auth_identity_id=identity_id,
                installation_id_hash=installation_id_hash,
                platform=platform,
                token_hash=token_hash,
                token_ciphertext=token_ciphertext,
                attempt_count=0,
                created_at=now,
                updated_at=now,
            )
            session.execute(
                statement.on_conflict_do_update(
                    constraint="uq_mobile_activation_push_installation",
                    set_={
                        "platform": statement.excluded.platform,
                        "token_hash": statement.excluded.token_hash,
                        "token_ciphertext": statement.excluded.token_ciphertext,
                        "attempt_count": 0,
                        "updated_at": now,
                    },
                )
            )

    def due(self, now: datetime, limit: int) -> list[ActivationTarget]:
        """Deletes stale rows and returns the ones whose identity was approved."""
        with Session(self.engine) as session, session.begin():
            if not _available(session):
                return []
            pending = select(AuthIdentityRecord.id).where(
                AuthIdentityRecord.status == "pending"
            )
            linked = select(AuthIdentityRecord.id).where(
                AuthIdentityRecord.status == "linked"
            )
            session.execute(
                delete(MobileActivationPushTokenRecord).where(
                    MobileActivationPushTokenRecord.auth_identity_id.not_in(pending),
                    MobileActivationPushTokenRecord.auth_identity_id.not_in(linked),
                )
            )
            session.execute(
                delete(MobileActivationPushTokenRecord).where(
                    MobileActivationPushTokenRecord.auth_identity_id.in_(pending),
                    MobileActivationPushTokenRecord.created_at < now - PENDING_LIMIT,
                )
            )
            rows = session.execute(
                select(
                    MobileActivationPushTokenRecord.id,
                    MobileActivationPushTokenRecord.token_ciphertext,
                )
                .where(MobileActivationPushTokenRecord.auth_identity_id.in_(linked))
                .order_by(MobileActivationPushTokenRecord.id)
                .limit(limit)
                .with_for_update(skip_locked=True)
            ).all()
            return [ActivationTarget(row.id, row.token_ciphertext) for row in rows]

    def finish(self, target_id: int, *, retry: bool, now: datetime) -> None:
        """Sent, or a permanent failure: delete. A retryable failure: try later."""
        with Session(self.engine) as session, session.begin():
            if retry:
                session.execute(
                    update(MobileActivationPushTokenRecord)
                    .where(MobileActivationPushTokenRecord.id == target_id)
                    .values(
                        attempt_count=MobileActivationPushTokenRecord.attempt_count + 1,
                        updated_at=now,
                    )
                )
                session.execute(
                    delete(MobileActivationPushTokenRecord).where(
                        MobileActivationPushTokenRecord.id == target_id,
                        MobileActivationPushTokenRecord.attempt_count >= MAX_ATTEMPTS,
                    )
                )
            else:
                session.execute(
                    delete(MobileActivationPushTokenRecord).where(
                        MobileActivationPushTokenRecord.id == target_id
                    )
                )
