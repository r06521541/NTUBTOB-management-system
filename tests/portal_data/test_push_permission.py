import os
import unittest
from datetime import datetime, timedelta, timezone
from uuid import uuid4

from alembic import command
from alembic.config import Config
from sqlalchemy import create_engine, select, text
from sqlalchemy.orm import Session

from shared_lib.shared_module.mobile_api import (
    Conflict,
    MobileApiError,
    MobilePrincipal,
    secret_hash,
)
from shared_lib.shared_module.mobile_notifications import NotificationPublishingService
from shared_lib.shared_module.portal_data.local_database import (
    require_local_database_url,
)
from shared_lib.shared_module.portal_data.mobile_repository import MobileRepository
from shared_lib.shared_module.portal_data.models import (
    AuthIdentityRecord,
    MobilePushPermissionReportRecord,
    MobileSessionRecord,
    PersonQualificationRecord,
    PersonRecord,
)
from tools.setup_portal_data_legacy import main as setup_legacy_fixture

DATABASE_URL = os.environ.get("PORTAL_DATA_TEST_DATABASE_URL") or os.environ.get(
    "PORTAL_DATA_DATABASE_URL"
)
PERMISSION_REVISION = "0015_push_permission_reports"
NOW = datetime(2037, 1, 2, 3, 4, tzinfo=timezone.utc)
OFFICER = MobilePrincipal("officer-session", 1, 1, "officer", "Officer", 1)


@unittest.skipUnless(DATABASE_URL, "PostgreSQL permission tests need a local test DB")
class PushPermissionPostgresTests(unittest.TestCase):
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
        command.upgrade(self.config, PERMISSION_REVISION)
        self.repository = MobileRepository(self.engine)
        self.service = NotificationPublishingService(self.repository, clock=lambda: NOW)

    def _player(self, name, *, team=True, platform="ios"):
        with Session(self.engine) as session, session.begin():
            person = PersonRecord(
                display_name=name,
                portal_access_level="basic",
                portal_status="active",
                version=1,
                created_at=NOW,
                updated_at=NOW,
            )
            session.add(person)
            session.flush()
            if team:
                session.add(
                    PersonQualificationRecord(
                        person_id=person.id,
                        qualification="team_player",
                        status="active",
                        created_at=NOW,
                        updated_at=NOW,
                    )
                )
            identity = AuthIdentityRecord(
                provider="line",
                provider_subject="fake-permission-" + str(uuid4()),
                person_id=person.id,
                status="linked",
                created_at=NOW,
                updated_at=NOW,
            )
            session.add(identity)
            session.flush()
            installation_id = "fictional-installation-" + uuid4().hex
            mobile_session = MobileSessionRecord(
                id=str(uuid4()),
                auth_identity_id=identity.id,
                person_id=person.id,
                installation_id_hash=secret_hash(installation_id),
                platform=platform,
                status="active",
                access_epoch=1,
                refresh_family_expires_at=NOW + timedelta(days=1),
                created_at=NOW,
                updated_at=NOW,
            )
            session.add(mobile_session)
            principal = MobilePrincipal(
                mobile_session.id, person.id, identity.id, "basic", name, 1
            )
        return principal, installation_id, platform

    def _report(self, player, status):
        principal, installation_id, platform = player
        return self.service.report_push_permission(
            principal,
            installation_id=installation_id,
            platform=platform,
            status=status,
        )

    def test_reports_upsert_per_installation_and_feed_the_overview(self):
        denied = self._player("虛構甲")
        granted = self._player("虛構乙")
        self._player("虛構丙")
        android = self._player("虛構丁", platform="android")
        self._player("虛構非球員", team=False)

        self._report(denied, "not_determined")
        self._report(denied, "denied")
        self._report(granted, "granted")
        self._report(android, "unsupported")

        with Session(self.engine) as session:
            rows = session.scalars(select(MobilePushPermissionReportRecord)).all()
        self.assertEqual(len(rows), 3)
        self.assertTrue(all(len(row.installation_id_hash) == 64 for row in rows))

        overview = self.service.push_permission_overview(OFFICER)
        self.assertEqual(
            [(p["display_name"], p["status"]) for p in overview["players"]],
            [
                ("虛構甲", "denied"),
                ("虛構丙", "unreported"),
                ("虛構丁", "unsupported"),
                ("虛構乙", "granted"),
            ],
        )
        self.assertEqual(overview["counts"]["granted"], 1)
        self.assertNotIn("虛構非球員", str(overview))
        self.assertIsNone(overview["players"][1]["last_reported_at"])

    def test_report_requires_the_reporting_installation_session(self):
        principal, installation_id, platform = self._player("虛構甲")
        with self.assertRaises(Conflict):
            self.service.report_push_permission(
                principal,
                installation_id="fictional-installation-someone-else",
                platform=platform,
                status="granted",
            )
        with self.assertRaises(Conflict):
            self.service.report_push_permission(
                principal,
                installation_id=installation_id,
                platform="android",
                status="granted",
            )

    def test_0014_schema_answers_unavailable_and_downgrade_is_clean(self):
        player = self._player("虛構甲")
        self._report(player, "granted")
        command.downgrade(self.config, "0014_mobile_push_fcm")
        with self.assertRaises(MobileApiError) as raised:
            self._report(player, "granted")
        self.assertEqual(raised.exception.status, 503)
        with self.assertRaises(MobileApiError):
            self.service.push_permission_overview(OFFICER)
        command.upgrade(self.config, PERMISSION_REVISION)
        self.assertEqual(self._report(player, "denied"), {"status": "denied"})
