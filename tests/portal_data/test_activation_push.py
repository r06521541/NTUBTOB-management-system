import os
import sys
import unittest
from datetime import datetime, timedelta, timezone
from pathlib import Path
from uuid import uuid4

SHARED_LIB_ROOT = Path(__file__).resolve().parents[2] / "shared_lib"
if str(SHARED_LIB_ROOT) not in sys.path:
    sys.path.insert(0, str(SHARED_LIB_ROOT))

from alembic import command
from alembic.config import Config
from shared_module.portal_data.activation_push import (
    PENDING_LIMIT,
    ActivationIdentityNotPending,
    ActivationPushRepository,
    ActivationPushUnavailable,
)
from shared_module.portal_data.local_database import require_local_database_url
from shared_module.portal_data.models import (
    AuthIdentityRecord,
    IdentityReviewMessageRecord,
    IdentityReviewThreadRecord,
    PersonRecord,
)
from sqlalchemy import create_engine, text
from sqlalchemy.orm import Session

from tools.setup_portal_data_legacy import main as setup_legacy_fixture

DATABASE_URL = os.environ.get("PORTAL_DATA_TEST_DATABASE_URL") or os.environ.get(
    "PORTAL_DATA_DATABASE_URL"
)
ACTIVATION_REVISION = "0016_activation_push_tokens"
NOW = datetime(2037, 1, 2, 3, 4, tzinfo=timezone.utc)


@unittest.skipUnless(DATABASE_URL, "PostgreSQL activation tests need a local test DB")
class ActivationPushPostgresTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.engine = create_engine(require_local_database_url(DATABASE_URL))

    @classmethod
    def tearDownClass(cls):
        cls.engine.dispose()

    def setUp(self):
        with self.engine.begin() as connection:
            connection.execute(text("DROP SCHEMA IF EXISTS ntubtob CASCADE"))
        setup_legacy_fixture()
        self.config = Config("alembic.ini")
        self.config.set_main_option("sqlalchemy.url", DATABASE_URL)
        command.upgrade(self.config, ACTIVATION_REVISION)
        self.repository = ActivationPushRepository(self.engine)

    def _identity(self):
        with Session(self.engine) as session, session.begin():
            identity = AuthIdentityRecord(
                provider="line",
                provider_subject="fake-activation-" + str(uuid4()),
                person_id=None,
                status="pending",
                created_at=NOW,
                updated_at=NOW,
            )
            session.add(identity)
            session.flush()
            return identity.id

    def _set_status(self, identity_id, status):
        with Session(self.engine) as session, session.begin():
            identity = session.get(AuthIdentityRecord, identity_id)
            if status == "linked":
                person = PersonRecord(
                    display_name="Fictional Applicant",
                    portal_access_level="basic",
                    portal_status="active",
                    version=1,
                    created_at=NOW,
                    updated_at=NOW,
                )
                session.add(person)
                session.flush()
                identity.person_id = person.id
            identity.status = status

    def _register(self, identity_id, suffix="a", now=NOW):
        self.repository.register(
            identity_id,
            installation_id_hash=suffix * 64,
            platform="ios",
            token_hash=(suffix.upper()) * 64,
            token_ciphertext="fictional-ciphertext-" + suffix,
            now=now,
        )

    def _rows(self):
        with self.engine.connect() as connection:
            return connection.execute(
                text(
                    "SELECT auth_identity_id, token_ciphertext, attempt_count "
                    "FROM ntubtob.mobile_activation_push_tokens ORDER BY id"
                )
            ).all()

    def test_only_a_pending_identity_may_register_and_reregistering_replaces(self):
        identity = self._identity()
        self._register(identity)
        self._register(identity)  # same installation: replaced, not duplicated
        self.assertEqual(len(self._rows()), 1)
        self._set_status(identity, "linked")
        with self.assertRaises(ActivationIdentityNotPending):
            self._register(identity, "b")
        with self.assertRaises(ActivationIdentityNotPending):
            self._register(10**12, "c")

    def test_a_token_moves_to_the_newest_pending_identity(self):
        first, second = self._identity(), self._identity()
        self._register(first, "a")
        self.repository.register(
            second,
            installation_id_hash="b" * 64,
            platform="ios",
            token_hash="A" * 64,
            token_ciphertext="moved",
            now=NOW,
        )
        self.assertEqual([row[0] for row in self._rows()], [second])

    def test_due_returns_approved_and_drops_refused_and_stale(self):
        waiting, approved, blocked, stale = (self._identity() for _ in range(4))
        self._register(waiting, "a")
        self._register(approved, "b")
        self._register(blocked, "c")
        self._register(stale, "d", now=NOW - PENDING_LIMIT - timedelta(days=1))
        self._set_status(approved, "linked")
        self._set_status(blocked, "blocked")

        (target,) = self.repository.due(NOW, limit=10)
        self.assertEqual(target.token_ciphertext, "fictional-ciphertext-b")
        self.assertEqual([row[0] for row in self._rows()], [waiting, approved])

        self.repository.finish(target.id, retry=True, now=NOW)
        self.assertEqual(self._rows()[1][2], 1)
        self.repository.finish(target.id, retry=False, now=NOW)
        self.assertEqual([row[0] for row in self._rows()], [waiting])

    def test_retryable_failures_give_up_after_five_attempts(self):
        identity = self._identity()
        self._register(identity)
        self._set_status(identity, "linked")
        (target,) = self.repository.due(NOW, limit=1)
        for _ in range(5):
            self.repository.finish(target.id, retry=True, now=NOW)
        self.assertEqual(self._rows(), [])

    def _message(self, identity_id, role, at, thread_status="open"):
        with Session(self.engine) as session, session.begin():
            thread = (
                session.query(IdentityReviewThreadRecord)
                .filter_by(auth_identity_id=identity_id)
                .one_or_none()
            )
            if thread is None:
                thread = IdentityReviewThreadRecord(
                    auth_identity_id=identity_id,
                    status="open",
                    last_activity_at=at,
                    created_at=at,
                    updated_at=at,
                )
                session.add(thread)
                session.flush()
            thread.status = thread_status
            if thread_status == "closed":
                thread.closed_at = at
            sender = None
            if role == "admin":
                officer = PersonRecord(
                    display_name="Fictional Officer",
                    portal_access_level="admin",
                    portal_status="active",
                    version=1,
                    created_at=at,
                    updated_at=at,
                )
                session.add(officer)
                session.flush()
                sender = officer.id
            session.add(
                IdentityReviewMessageRecord(
                    thread_id=thread.id,
                    sender_role=role,
                    sender_person_id=sender,
                    body="fictional message",
                    body_redacted=False,
                    created_at=at,
                )
            )

    def _updated_at(self, identity_id):
        with self.engine.connect() as connection:
            return connection.execute(
                text(
                    "SELECT updated_at FROM ntubtob.mobile_activation_push_tokens "
                    "WHERE auth_identity_id = :identity"
                ),
                {"identity": identity_id},
            ).scalar_one()

    def test_each_batch_of_officer_replies_is_announced_once(self):
        replied, silent, earlier = (self._identity() for _ in range(3))
        self._message(earlier, "admin", NOW - timedelta(minutes=5))
        for identity, suffix in ((replied, "a"), (silent, "b"), (earlier, "c")):
            self._register(identity, suffix)
        self._message(replied, "admin", NOW + timedelta(minutes=1))
        self._message(silent, "applicant", NOW + timedelta(minutes=1))

        later = NOW + timedelta(minutes=5)
        (target,) = self.repository.replies_due(later, limit=10)
        self.assertEqual(target.token_ciphertext, "fictional-ciphertext-a")

        self.repository.finish_reply(target.id, outcome="retry", now=later)
        self.assertEqual(len(self.repository.replies_due(later, limit=10)), 1)
        self.repository.finish_reply(target.id, outcome="sent", now=later)
        self.assertEqual(self.repository.replies_due(later, limit=10), [])
        self.assertEqual(self._updated_at(replied), later)

        self._message(replied, "admin", later + timedelta(minutes=1))
        (again,) = self.repository.replies_due(later + timedelta(minutes=5), limit=10)
        self.assertEqual(again.id, target.id)

    def test_reply_retries_give_up_without_losing_the_activation_token(self):
        identity = self._identity()
        self._register(identity)
        self._message(identity, "admin", NOW + timedelta(minutes=1))
        later = NOW + timedelta(minutes=5)
        (target,) = self.repository.replies_due(later, limit=1)
        for _ in range(5):
            self.repository.finish_reply(target.id, outcome="retry", now=later)
        self.assertEqual(self.repository.replies_due(later, limit=1), [])
        self.assertEqual(len(self._rows()), 1)
        self.repository.finish_reply(target.id, outcome="invalid", now=later)
        self.assertEqual(self._rows(), [])

    def test_no_reply_push_once_approved_or_the_thread_is_closed(self):
        approved, closed = self._identity(), self._identity()
        self._register(approved, "a")
        self._register(closed, "b")
        self._message(approved, "admin", NOW + timedelta(minutes=1))
        self._message(closed, "admin", NOW + timedelta(minutes=1), "closed")
        self._set_status(approved, "linked")
        self.assertEqual(
            self.repository.replies_due(NOW + timedelta(minutes=5), limit=10), []
        )

    def test_older_schema_is_unavailable_and_drains_nothing(self):
        identity = self._identity()
        command.downgrade(self.config, "0015_push_permission_reports")
        with self.assertRaises(ActivationPushUnavailable):
            self._register(identity)
        self.assertEqual(self.repository.due(NOW, limit=5), [])
        self.assertEqual(self.repository.replies_due(NOW, limit=5), [])


if __name__ == "__main__":
    unittest.main()
