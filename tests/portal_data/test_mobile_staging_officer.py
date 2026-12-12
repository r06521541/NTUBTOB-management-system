import hashlib
import os
import unittest
from pathlib import Path
from unittest.mock import MagicMock, patch

from alembic import command
from alembic.config import Config
from sqlalchemy import create_engine, text

from tools import mobile_staging_head_upgrade as upgrade
from tools import mobile_staging_officer as officer
from tools.mobile_staging_contract import DatabaseIdentity, StagingContractError
from tools.setup_portal_data_legacy import LEGACY_FIXTURE_SQL

DATABASE_URL = os.environ.get("PORTAL_DATA_TEST_DATABASE_URL")
FAKE_URL = "postgresql://fake:fake@127.0.0.1:5432/fake_staging"
SUBJECT = "fake-private-tester-subject"


def approval(database_url: str = FAKE_URL, phase: str = "candidate") -> dict:
    return {
        "approval_phase": phase,
        "database_identity_sha256": DatabaseIdentity.from_url(database_url).fingerprint,
        "production_database_identity_sha256": hashlib.sha256(
            b"separate-production-database"
        ).hexdigest(),
        "database_provider": "local",
        "database_resource_id": "local-rehearsal",
        "database_alias": "dedicated-mobile-staging",
    }


class OfficerGuardTests(unittest.TestCase):
    def test_build_approval_cannot_mutate(self):
        with patch.object(officer, "inspect") as inspect:
            with self.assertRaisesRegex(StagingContractError, "candidate approval"):
                officer.transition(approval(phase="build"), FAKE_URL, SUBJECT, "grant")
        inspect.assert_not_called()

    def test_pre_0014_schema_is_refused(self):
        connection = MagicMock()
        connection.scalar.return_value = True
        connection.scalars.return_value = iter([upgrade.STEP_REVISION])
        with self.assertRaisesRegex(StagingContractError, "not exact 0014"):
            officer._role_state(connection, SUBJECT)

    def test_already_granted_is_not_written_again(self):
        with (
            patch.object(officer, "inspect", return_value={"state": "granted"}),
            patch.object(officer, "create_engine") as engine,
        ):
            result = officer.transition(approval(), FAKE_URL, SUBJECT, "grant")
        self.assertFalse(result["changed"])
        engine.assert_not_called()

    def test_restore_from_baseline_is_refused(self):
        with (
            patch.object(officer, "inspect", return_value={"state": "baseline"}),
            patch.object(officer, "create_engine") as engine,
        ):
            with self.assertRaisesRegex(StagingContractError, "not exact"):
                officer.transition(approval(), FAKE_URL, SUBJECT, "restore")
        engine.assert_not_called()

    def test_build_approval_cannot_queue_a_test_push(self):
        with patch.object(officer, "inspect") as inspect:
            with self.assertRaisesRegex(StagingContractError, "candidate approval"):
                officer.queue_test_push(approval(phase="build"), FAKE_URL, SUBJECT)
        inspect.assert_not_called()

    def test_test_push_needs_an_active_device(self):
        with (
            patch.object(officer, "inspect", return_value={"active_push_devices": 0}),
            patch.object(officer, "create_engine") as engine,
        ):
            with self.assertRaisesRegex(StagingContractError, "no active push"):
                officer.queue_test_push(approval(), FAKE_URL, SUBJECT)
        engine.assert_not_called()


@unittest.skipUnless(DATABASE_URL, "isolated PostgreSQL URL is required")
class OfficerIntegrationTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.engine = create_engine(DATABASE_URL)
        cls.approval = approval(DATABASE_URL)

    @classmethod
    def tearDownClass(cls):
        cls.engine.dispose()

    def setUp(self):
        from tools.mobile_staging_data import execute as execute_staging_data

        with self.engine.begin() as connection:
            connection.execute(text("DROP SCHEMA IF EXISTS ntubtob CASCADE"))
        execute_staging_data(self.approval, DATABASE_URL, SUBJECT, Path.cwd())
        upgrade.execute(self.approval, DATABASE_URL, Path.cwd())

    def tearDown(self):
        # Leave the shared CI database where the suite starts.
        with self.engine.begin() as connection:
            connection.execute(text("DROP SCHEMA IF EXISTS ntubtob CASCADE"))
            connection.execute(text(LEGACY_FIXTURE_SQL))
        command.upgrade(Config("alembic.ini"), "head")

    def _access_level(self):
        with self.engine.connect() as connection:
            return connection.scalar(
                text("SELECT portal_access_level FROM ntubtob.people WHERE id=:id"),
                {"id": officer.OFFICER_PERSON_ID},
            )

    def test_grant_and_restore_on_upgraded_staging(self):
        before = officer.inspect(self.approval, DATABASE_URL, SUBJECT)
        self.assertEqual(before["state"], "baseline")
        self.assertEqual(before["active_push_devices"], 0)

        granted = officer.transition(self.approval, DATABASE_URL, SUBJECT, "grant")
        self.assertEqual((granted["state"], granted["changed"]), ("granted", True))
        self.assertEqual(self._access_level(), "officer")
        again = officer.transition(self.approval, DATABASE_URL, SUBJECT, "grant")
        self.assertFalse(again["changed"])

        restored = officer.transition(self.approval, DATABASE_URL, SUBJECT, "restore")
        self.assertEqual(restored["state"], "restored")
        self.assertEqual(self._access_level(), "basic")
        regranted = officer.transition(self.approval, DATABASE_URL, SUBJECT, "grant")
        self.assertEqual(regranted["state"], "granted")

    def test_test_push_is_queued_for_the_drain_and_only_once(self):
        from shared_module.portal_data.mobile_repository import MobileRepository
        from sqlalchemy.orm import Session

        real_inspect = officer.inspect

        def with_device(*args):
            # The fixture has no FCM device; pretend one so the guard passes.
            return {**real_inspect(*args), "active_push_devices": 1}

        self.assertIsNone(
            officer.inspect(self.approval, DATABASE_URL, SUBJECT)["latest_test_push"]
        )
        with patch.object(officer, "inspect", side_effect=with_device):
            result = officer.queue_test_push(self.approval, DATABASE_URL, SUBJECT)
            with self.assertRaisesRegex(StagingContractError, "outbox is not empty"):
                officer.queue_test_push(self.approval, DATABASE_URL, SUBJECT)

        latest = result["latest_test_push"]
        self.assertEqual(latest["push_status"], "pending")
        self.assertEqual(latest["devices_sent"], 0)
        notification_id = int(latest["notification_id"].removeprefix("notification_"))
        repository = MobileRepository(self.engine)
        pending = repository.pending_push_deliveries(limit=20)
        self.assertEqual(len(pending), 1)
        job = repository.push_job(
            pending[0], now=officer.datetime.now(officer.timezone.utc)
        )
        self.assertEqual(job["notification_id"], notification_id)
        self.assertEqual(job["title"], officer.TEST_PUSH_TITLE)
        with Session(self.engine) as session:
            recipients = (
                session.execute(
                    text(
                        "SELECT person_id FROM ntubtob.mobile_notification_recipients "
                        "WHERE notification_id=:id"
                    ),
                    {"id": notification_id},
                )
                .scalars()
                .all()
            )
        self.assertEqual(recipients, [officer.OFFICER_PERSON_ID])

    def test_wrong_subject_changes_nothing(self):
        with self.assertRaisesRegex(StagingContractError, "identity is drifted"):
            officer.transition(
                self.approval, DATABASE_URL, "another-fake-subject", "grant"
            )
        self.assertEqual(self._access_level(), "basic")


if __name__ == "__main__":
    unittest.main()
