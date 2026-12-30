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
from shared_module.portal_data.local_database import require_local_database_url
from shared_module.portal_data.models import (
    AuthIdentityRecord,
    MobileDeviceRegistrationRecord,
    MobilePushPermissionReportRecord,
    MobileSessionRecord,
    PersonRecord,
)
from shared_module.portal_data.notification_preference import (
    NotificationPreferenceRepository,
    NotificationPreferenceUnavailable,
)
from sqlalchemy import create_engine, text
from sqlalchemy.orm import Session

from tools.setup_portal_data_legacy import main as setup_legacy_fixture

DATABASE_URL = os.environ.get("PORTAL_DATA_TEST_DATABASE_URL") or os.environ.get(
    "PORTAL_DATA_DATABASE_URL"
)
PREFERENCE_REVISION = "0017_notification_preferences"
NOW = datetime(2037, 1, 2, 3, 4, tzinfo=timezone.utc)


@unittest.skipUnless(DATABASE_URL, "PostgreSQL preference tests need a local test DB")
class NotificationPreferencePostgresTests(unittest.TestCase):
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
        command.upgrade(self.config, PREFERENCE_REVISION)
        self.repository = NotificationPreferenceRepository(self.engine)
        with Session(self.engine) as session, session.begin():
            person = PersonRecord(
                display_name="虛構隊友",
                portal_access_level="basic",
                portal_status="active",
                version=1,
                created_at=NOW,
                updated_at=NOW,
            )
            session.add(person)
            session.flush()
            identity = AuthIdentityRecord(
                provider="line",
                provider_subject="fake-preference-" + str(uuid4()),
                person_id=person.id,
                status="linked",
                created_at=NOW,
                updated_at=NOW,
            )
            session.add(identity)
            session.flush()
            self.person_id, self.identity_id = person.id, identity.id

    def _phone(self, letter, *, status="granted", reported_at=NOW, device="active"):
        installation = letter * 64
        with Session(self.engine) as session, session.begin():
            session_id = str(uuid4())
            session.add(
                MobileSessionRecord(
                    id=session_id,
                    auth_identity_id=self.identity_id,
                    person_id=self.person_id,
                    installation_id_hash=installation,
                    platform="ios",
                    status="active",
                    access_epoch=1,
                    refresh_family_expires_at=NOW + timedelta(days=40),
                    created_at=NOW,
                    updated_at=NOW,
                )
            )
            session.flush()
            session.add(
                MobileDeviceRegistrationRecord(
                    person_id=self.person_id,
                    session_id=session_id,
                    installation_id_hash=installation,
                    platform="ios",
                    provider="fcm",
                    token_hash=letter * 64,
                    token_ciphertext="fictional-ciphertext",
                    status=device,
                    created_at=NOW,
                    updated_at=NOW,
                )
            )
            session.add(
                MobilePushPermissionReportRecord(
                    person_id=self.person_id,
                    installation_id_hash=installation,
                    platform="ios",
                    status=status,
                    reported_at=reported_at,
                )
            )

    def test_later_is_asked_again_after_30_days_and_only_twice(self):
        self.assertTrue(self.repository.get(self.person_id, NOW).should_ask)
        for _ in range(2):  # a retried request counts once
            answer = self.repository.choose(self.person_id, "later", NOW)
            self.assertFalse(answer.should_ask)
        almost = NOW + timedelta(days=29)
        self.assertFalse(self.repository.get(self.person_id, almost).should_ask)
        month = NOW + timedelta(days=30)
        self.assertTrue(self.repository.get(self.person_id, month).should_ask)
        self.repository.choose(self.person_id, "later", month)
        year = NOW + timedelta(days=400)
        self.assertFalse(self.repository.get(self.person_id, year).should_ask)

    def test_turning_it_off_is_final_until_turned_on_again(self):
        self.assertTrue(
            self.repository.choose(self.person_id, "app_first", NOW).app_first
        )
        off = self.repository.choose(self.person_id, "line", NOW)
        self.assertFalse(off.app_first)
        year = NOW + timedelta(days=400)
        self.assertFalse(self.repository.get(self.person_id, year).should_ask)
        self.assertTrue(
            self.repository.choose(self.person_id, "app_first", year).app_first
        )

    def test_reachable_follows_the_phone_in_use(self):
        self.repository.choose(self.person_id, "app_first", NOW)
        self.assertFalse(self.repository.get(self.person_id, NOW).app_reachable)
        self._phone("a")
        self.assertTrue(self.repository.get(self.person_id, NOW).app_reachable)
        self.assertEqual(
            self.repository.app_first_summary([self.person_id], NOW),
            {"chosen": 1, "reachable": 1},
        )
        # Not opened for over 30 days: the choice stays, LINE must take over.
        idle = self.repository.get(self.person_id, NOW + timedelta(days=31))
        self.assertEqual((idle.app_first, idle.app_reachable), (True, False))
        # A newer phone with notifications off replaces the old one.
        self._phone("b", status="denied", reported_at=NOW + timedelta(minutes=1))
        later = NOW + timedelta(minutes=2)
        self.assertFalse(self.repository.get(self.person_id, later).app_reachable)
        self.assertEqual(
            self.repository.app_first_summary([self.person_id], later),
            {"chosen": 1, "reachable": 0},
        )

    def test_a_signed_out_phone_is_not_reachable(self):
        self._phone("a", device="revoked")
        self.assertFalse(self.repository.get(self.person_id, NOW).app_reachable)

    def test_older_schema_is_unavailable(self):
        command.downgrade(self.config, "0016_activation_push_tokens")
        with self.assertRaises(NotificationPreferenceUnavailable):
            self.repository.get(self.person_id, NOW)
        with self.assertRaises(NotificationPreferenceUnavailable):
            self.repository.choose(self.person_id, "later", NOW)
        self.assertIsNone(self.repository.app_first_summary([self.person_id], NOW))


if __name__ == "__main__":
    unittest.main()
