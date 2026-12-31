from __future__ import annotations

import os
import unittest

from alembic import command
from alembic.config import Config
from sqlalchemy import create_engine, text

from shared_lib.shared_module.portal_data.local_database import (
    require_local_database_url,
)
from tools.portal_data_head_migration import (
    ARTIFACT,
    HEAD_0015,
    HEAD_0016,
    HEAD_0017,
    HEAD_0018,
    HEAD_0019,
    POSTCHECK,
    PRECHECK,
    HeadMigrationError,
    verify_artifacts,
    verify_check,
    verify_sql,
)
from tools.setup_portal_data_legacy import main as setup_legacy_fixture

DATABASE_URL = os.environ.get("PORTAL_DATA_TEST_DATABASE_URL") or os.environ.get(
    "PORTAL_DATA_DATABASE_URL"
)


class HeadMigrationArtifactTests(unittest.TestCase):
    def test_artifacts_are_deterministic_and_checksummed(self):
        verify_artifacts()

    def test_upgrade_rejects_edits(self):
        sql = ARTIFACT.read_text(encoding="utf-8")
        with self.assertRaises(HeadMigrationError):
            verify_sql(sql.replace("RAISE EXCEPTION", "RAISE NOTICE"))
        with self.assertRaises(HeadMigrationError):
            verify_sql(sql + "\nDELETE FROM ntubtob.people;\n")

    def test_0015_upgrade_rejects_edits(self):
        sql = HEAD_0015.artifact.read_text(encoding="utf-8")
        verify_sql(sql, HEAD_0015)
        with self.assertRaises(HeadMigrationError):
            verify_sql(sql)  # the 0009 -> 0014 plan must not accept it
        with self.assertRaises(HeadMigrationError):
            verify_sql(sql.replace("RAISE EXCEPTION", "RAISE NOTICE"), HEAD_0015)

    def test_0016_upgrade_rejects_edits(self):
        sql = HEAD_0016.artifact.read_text(encoding="utf-8")
        verify_sql(sql, HEAD_0016)
        with self.assertRaises(HeadMigrationError):
            verify_sql(sql, HEAD_0015)
        with self.assertRaises(HeadMigrationError):
            verify_sql(sql.replace("RAISE EXCEPTION", "RAISE NOTICE"), HEAD_0016)

    def test_0017_upgrade_rejects_edits(self):
        sql = HEAD_0017.artifact.read_text(encoding="utf-8")
        verify_sql(sql, HEAD_0017)
        with self.assertRaises(HeadMigrationError):
            verify_sql(sql, HEAD_0016)
        with self.assertRaises(HeadMigrationError):
            verify_sql(sql.replace("RAISE EXCEPTION", "RAISE NOTICE"), HEAD_0017)

    def test_0018_upgrade_rejects_edits(self):
        sql = HEAD_0018.artifact.read_text(encoding="utf-8")
        verify_sql(sql, HEAD_0018)
        with self.assertRaises(HeadMigrationError):
            verify_sql(sql, HEAD_0017)
        with self.assertRaises(HeadMigrationError):
            verify_sql(sql.replace("RAISE EXCEPTION", "RAISE NOTICE"), HEAD_0018)

    def test_0019_upgrade_rejects_edits(self):
        sql = HEAD_0019.artifact.read_text(encoding="utf-8")
        verify_sql(sql, HEAD_0019)
        with self.assertRaises(HeadMigrationError):
            verify_sql(sql, HEAD_0018)
        with self.assertRaises(HeadMigrationError):
            verify_sql(sql.replace("RAISE EXCEPTION", "RAISE NOTICE"), HEAD_0019)

    def test_checks_reject_writes(self):
        with self.assertRaises(HeadMigrationError):
            verify_check("DELETE FROM ntubtob.people;")
        with self.assertRaises(HeadMigrationError):
            verify_check("SELECT 1; SELECT 2;")


@unittest.skipUnless(DATABASE_URL, "isolated local PostgreSQL URL not configured")
class HeadMigrationPostgresTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.engine = create_engine(require_local_database_url(DATABASE_URL))

    @classmethod
    def tearDownClass(cls):
        cls.engine.dispose()

    def _fresh_database(self, revision):
        with self.engine.begin() as connection:
            connection.execute(text("DROP SCHEMA IF EXISTS ntubtob CASCADE"))
        setup_legacy_fixture()
        command.upgrade(Config("alembic.ini"), revision)

    def setUp(self):
        self._fresh_database("0009_event_management_writes")
        self.assertEqual(self._revision(), "0009_event_management_writes")

    def tearDown(self):
        # Leave the shared CI database where the suite starts: a fresh head.
        self._fresh_database("head")

    def _revision(self):
        with self.engine.connect() as connection:
            return connection.execute(
                text("SELECT version_num FROM ntubtob.alembic_version")
            ).scalar_one()

    def _run_script(self, path):
        raw = self.engine.raw_connection()
        try:
            raw.autocommit = True
            with raw.cursor() as cursor:
                cursor.execute(path.read_text(encoding="utf-8"))
        finally:
            raw.close()

    def _check(self, path):
        with self.engine.connect() as connection:
            rows = connection.execute(text(path.read_text(encoding="utf-8"))).all()
        failed = [r for r in rows if r.expected is not None and r.actual != r.expected]
        self.assertEqual(failed, [])
        return {r.metric: r.actual for r in rows if r.expected is None}

    def test_precheck_upgrade_postcheck(self):
        before = self._check(PRECHECK)
        self._run_script(ARTIFACT)
        self.assertEqual(self._revision(), "0014_mobile_push_fcm")
        after = self._check(POSTCHECK)
        self.assertEqual(after, before)

    def test_upgrade_refuses_wrong_revision_without_changes(self):
        self._run_script(ARTIFACT)
        with self.assertRaisesRegex(Exception, "expected exactly revision"):
            self._run_script(ARTIFACT)
        self.assertEqual(self._revision(), "0014_mobile_push_fcm")
        self._check(POSTCHECK)

    def test_0015_precheck_upgrade_postcheck(self):
        self._fresh_database(HEAD_0015.source)
        before = self._check(HEAD_0015.precheck)
        self._run_script(HEAD_0015.artifact)
        self.assertEqual(self._revision(), HEAD_0015.target)
        self.assertEqual(self._check(HEAD_0015.postcheck), before)
        with self.assertRaisesRegex(Exception, "expected exactly revision"):
            self._run_script(HEAD_0015.artifact)
        self.assertEqual(self._revision(), HEAD_0015.target)

    def test_0015_refuses_older_revision(self):
        with self.assertRaisesRegex(Exception, "expected exactly revision"):
            self._run_script(HEAD_0015.artifact)
        self.assertEqual(self._revision(), "0009_event_management_writes")

    def test_0016_precheck_upgrade_postcheck(self):
        self._fresh_database(HEAD_0016.source)
        before = self._check(HEAD_0016.precheck)
        self._run_script(HEAD_0016.artifact)
        self.assertEqual(self._revision(), HEAD_0016.target)
        self.assertEqual(self._check(HEAD_0016.postcheck), before)
        with self.assertRaisesRegex(Exception, "expected exactly revision"):
            self._run_script(HEAD_0016.artifact)
        self.assertEqual(self._revision(), HEAD_0016.target)

    def test_0017_precheck_upgrade_postcheck(self):
        self._fresh_database(HEAD_0017.source)
        before = self._check(HEAD_0017.precheck)
        self._run_script(HEAD_0017.artifact)
        self.assertEqual(self._revision(), HEAD_0017.target)
        self.assertEqual(self._check(HEAD_0017.postcheck), before)
        with self.assertRaisesRegex(Exception, "expected exactly revision"):
            self._run_script(HEAD_0017.artifact)
        self.assertEqual(self._revision(), HEAD_0017.target)

    def test_0018_precheck_upgrade_postcheck(self):
        self._fresh_database(HEAD_0018.source)
        before = self._check(HEAD_0018.precheck)
        self._run_script(HEAD_0018.artifact)
        self.assertEqual(self._revision(), HEAD_0018.target)
        self.assertEqual(self._check(HEAD_0018.postcheck), before)
        with self.assertRaisesRegex(Exception, "expected exactly revision"):
            self._run_script(HEAD_0018.artifact)
        self.assertEqual(self._revision(), HEAD_0018.target)

    def test_0019_precheck_upgrade_postcheck(self):
        self._fresh_database(HEAD_0019.source)
        before = self._check(HEAD_0019.precheck)
        self._run_script(HEAD_0019.artifact)
        self.assertEqual(self._revision(), HEAD_0019.target)
        self.assertEqual(self._check(HEAD_0019.postcheck), before)
        with self.assertRaisesRegex(Exception, "expected exactly revision"):
            self._run_script(HEAD_0019.artifact)
        self.assertEqual(self._revision(), HEAD_0019.target)


if __name__ == "__main__":
    unittest.main()
