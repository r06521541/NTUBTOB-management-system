import hashlib
import os
import unittest
from pathlib import Path
from unittest.mock import MagicMock, patch

from alembic import command
from alembic.config import Config
from sqlalchemy import create_engine, text

from tools import mobile_staging_head_upgrade as upgrade
from tools.mobile_staging_contract import DatabaseIdentity, StagingContractError
from tools.setup_portal_data_legacy import LEGACY_FIXTURE_SQL

DATABASE_URL = os.environ.get("PORTAL_DATA_TEST_DATABASE_URL")
FAKE_URL = "postgresql://fake:fake@127.0.0.1:5432/fake_staging"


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


class HeadUpgradeGuardTests(unittest.TestCase):
    def test_build_approval_cannot_mutate(self):
        with patch.object(upgrade, "inventory") as inventory:
            with self.assertRaisesRegex(StagingContractError, "candidate approval"):
                upgrade.execute(approval(phase="build"), FAKE_URL, Path.cwd())
        inventory.assert_not_called()

    def test_completed_database_is_not_upgraded_again(self):
        with (
            patch.object(upgrade, "inventory", return_value={"outcome": "completed"}),
            patch.object(upgrade, "create_engine") as engine,
        ):
            with self.assertRaisesRegex(StagingContractError, "already completed"):
                upgrade.execute(approval(), FAKE_URL, Path.cwd())
        engine.assert_not_called()

    def test_unknown_revision_never_reaches_alembic(self):
        connection = MagicMock()
        connection.scalar.return_value = True
        connection.scalars.return_value = iter(["0009_event_management_writes"])
        with patch.object(upgrade.command, "upgrade") as alembic_upgrade:
            with self.assertRaisesRegex(StagingContractError, "exact revision 0008"):
                upgrade._upgrade(connection, Path.cwd())
        alembic_upgrade.assert_not_called()

    def test_unfinished_0008_fixture_never_reaches_alembic(self):
        connection = MagicMock()
        connection.scalar.return_value = True
        connection.scalars.return_value = iter([upgrade.REVISION])
        with (
            patch.object(
                upgrade,
                "_database_state",
                return_value={"database_state": "ready", "fixture_state": "clean"},
            ),
            patch.object(upgrade.command, "upgrade") as alembic_upgrade,
        ):
            with self.assertRaisesRegex(StagingContractError, "completed fixture"):
                upgrade._upgrade(connection, Path.cwd())
        alembic_upgrade.assert_not_called()

    def test_target_tables_add_only_the_0009_to_0015_tables(self):
        self.assertEqual(
            upgrade.STEP_TABLES - upgrade.EXPECTED_TABLES, upgrade.HEAD_TABLES
        )
        self.assertEqual(
            upgrade.PUSH_STEP_TABLES - upgrade.STEP_TABLES, upgrade.PUSH_TABLES
        )
        self.assertEqual(
            upgrade.TARGET_TABLES - upgrade.PUSH_STEP_TABLES,
            upgrade.PERMISSION_TABLES,
        )
        self.assertTrue(upgrade.EXPECTED_TABLES <= upgrade.TARGET_TABLES)

    def test_drifted_0013_schema_never_reaches_alembic(self):
        connection = MagicMock()
        connection.scalar.return_value = True
        connection.scalars.side_effect = [
            iter([upgrade.STEP_REVISION]),
            iter(sorted(upgrade.STEP_TABLES - {"account_deletion_requests"})),
        ]
        with patch.object(upgrade.command, "upgrade") as alembic_upgrade:
            with self.assertRaisesRegex(StagingContractError, "0013 schema"):
                upgrade._upgrade(connection, Path.cwd())
        alembic_upgrade.assert_not_called()


@unittest.skipUnless(DATABASE_URL, "isolated PostgreSQL URL is required")
class HeadUpgradeIntegrationTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.engine = create_engine(DATABASE_URL)
        cls.approval = approval(DATABASE_URL)

    @classmethod
    def tearDownClass(cls):
        cls.engine.dispose()

    def setUp(self):
        with self.engine.begin() as connection:
            connection.execute(text("DROP SCHEMA IF EXISTS ntubtob CASCADE"))

    def tearDown(self):
        # Leave the shared CI database where the suite starts: the legacy
        # fixture upgraded to head (same steps as the CI job).
        with self.engine.begin() as connection:
            connection.execute(text("DROP SCHEMA IF EXISTS ntubtob CASCADE"))
            connection.execute(text(LEGACY_FIXTURE_SQL))
        command.upgrade(Config("alembic.ini"), "head")

    def _people_count(self):
        with self.engine.connect() as connection:
            return connection.scalar(text("SELECT count(*) FROM ntubtob.people"))

    def test_seeded_0008_staging_upgrades_once_to_head_without_row_changes(self):
        from tools.mobile_staging_data import execute as execute_staging_data

        execute_staging_data(
            self.approval, DATABASE_URL, "fake-private-tester-subject", Path.cwd()
        )
        people = self._people_count()
        self.assertEqual(
            upgrade.inventory(self.approval, DATABASE_URL)["outcome"],
            "upgrade_pending",
        )

        result = upgrade.execute(self.approval, DATABASE_URL, Path.cwd())

        self.assertEqual(result["outcome"], "completed")
        self.assertEqual(result["revision"], upgrade.TARGET_REVISION)
        self.assertEqual(self._people_count(), people)
        with self.engine.connect() as connection:
            self.assertEqual(
                connection.scalar(
                    text("SELECT count(*) FROM ntubtob.account_deletion_requests")
                ),
                0,
            )
        with self.assertRaisesRegex(StagingContractError, "already completed"):
            upgrade.execute(self.approval, DATABASE_URL, Path.cwd())

    def test_used_0014_staging_upgrades_to_0015_keeping_every_row(self):
        from tools.mobile_staging_data import execute as execute_staging_data

        execute_staging_data(
            self.approval, DATABASE_URL, "fake-private-tester-subject", Path.cwd()
        )
        command.upgrade(Config("alembic.ini"), upgrade.PUSH_STEP_REVISION)
        people = self._people_count()
        before = upgrade.inventory(self.approval, DATABASE_URL)
        self.assertEqual(before["outcome"], "upgrade_pending")
        self.assertEqual(before["revision"], upgrade.PUSH_STEP_REVISION)

        result = upgrade.execute(self.approval, DATABASE_URL, Path.cwd())

        self.assertEqual(result["revision"], upgrade.TARGET_REVISION)
        self.assertEqual(self._people_count(), people)
        with self.engine.connect() as connection:
            self.assertEqual(
                connection.scalar(
                    text("SELECT count(*) FROM ntubtob.mobile_push_permission_reports")
                ),
                0,
            )

    def test_used_0013_staging_upgrades_to_0015_keeping_every_row(self):
        from tools.mobile_staging_data import execute as execute_staging_data

        execute_staging_data(
            self.approval, DATABASE_URL, "fake-private-tester-subject", Path.cwd()
        )
        command.upgrade(Config("alembic.ini"), upgrade.STEP_REVISION)
        with self.engine.begin() as connection:
            # Data a used staging DB has beyond the fixture: a deletion request.
            person = connection.scalar(text("SELECT min(id) FROM ntubtob.people"))
            connection.execute(
                text(
                    "INSERT INTO ntubtob.account_deletion_requests "
                    "(id, person_id, status, requested_at) VALUES "
                    "('00000000-0000-4000-8000-000000000001', :person, "
                    "'requested', now())"
                ),
                {"person": person},
            )
        people = self._people_count()
        before = upgrade.inventory(self.approval, DATABASE_URL)
        self.assertEqual(before["outcome"], "upgrade_pending")
        self.assertEqual(before["revision"], upgrade.STEP_REVISION)

        result = upgrade.execute(self.approval, DATABASE_URL, Path.cwd())

        self.assertEqual(result["revision"], upgrade.TARGET_REVISION)
        self.assertEqual(self._people_count(), people)
        with self.engine.connect() as connection:
            self.assertEqual(
                connection.scalar(
                    text("SELECT count(*) FROM ntubtob.account_deletion_requests")
                ),
                1,
            )
            self.assertEqual(
                connection.scalar(
                    text("SELECT count(*) FROM ntubtob.mobile_push_attempts")
                ),
                0,
            )

    def test_failed_postcheck_rolls_back_to_0008(self):
        from tools.mobile_staging_data import execute as execute_staging_data

        execute_staging_data(
            self.approval, DATABASE_URL, "fake-private-tester-subject", Path.cwd()
        )
        with patch.object(upgrade, "SEEDED_HEAD_ROWS", {}):
            with self.assertRaisesRegex(StagingContractError, "changed existing rows"):
                upgrade.execute(self.approval, DATABASE_URL, Path.cwd())
        self.assertEqual(
            upgrade.inventory(self.approval, DATABASE_URL)["outcome"],
            "upgrade_pending",
        )


if __name__ == "__main__":
    unittest.main()
