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
from shared_module.mobile_api import (
    Conflict,
    MobileApiError,
    MobilePrincipal,
    secret_hash,
)
from shared_module.mobile_notifications import NotificationPublishingService
from shared_module.portal_data.local_database import require_local_database_url
from shared_module.portal_data.mobile_repository import MobileRepository
from shared_module.portal_data.models import (
    AuthIdentityRecord,
    LegacyGameAttendanceReplyRecord,
    LegacyGameRecord,
    MobilePushPermissionReportRecord,
    MobileSessionRecord,
    PersonQualificationRecord,
    PersonRecord,
)
from sqlalchemy import create_engine, select, text
from sqlalchemy.orm import Session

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
        with self.engine.begin() as connection:
            # The legacy fixture only seeds fictional reply ids; the reply
            # rate counts the real 1-5 replies.
            connection.execute(
                text(
                    "INSERT INTO ntubtob.attendance_reply_types (id, description) "
                    "VALUES (1, 'fictional attending') ON CONFLICT (id) DO NOTHING"
                )
            )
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

    def test_recipient_directory_counts_recent_replies_by_name(self):
        steady = self._player("虛構常回")[0]
        rare = self._player("虛構少回")[0]
        self._player("虛構非球員", team=False)
        with Session(self.engine) as session, session.begin():
            games = []
            for days, cancelled in ((1, False), (2, False), (3, True)):
                game = LegacyGameRecord(
                    start_datetime=NOW - timedelta(days=days),
                    home_team="臺大",
                    away_team="虛構對手",
                    invitation_time=NOW - timedelta(days=days + 7),
                    cancellation_time=(
                        NOW - timedelta(days=days + 1) if cancelled else None
                    ),
                )
                session.add(game)
                session.flush()
                games.append(game.id)
            for game_id, person_id in (
                (games[0], steady.person_id),
                (games[1], steady.person_id),
                (games[1], rare.person_id),
                (games[2], rare.person_id),  # cancelled: never counted
            ):
                session.add(
                    LegacyGameAttendanceReplyRecord(
                        game_id=game_id,
                        person_id=person_id,
                        reply=1,
                        updated_at=NOW - timedelta(days=4),
                    )
                )

        directory = self.service.recipient_directory(OFFICER)
        names = [player["display_name"] for player in directory["players"]]
        self.assertLess(names.index("虛構常回"), names.index("虛構少回"))
        self.assertNotIn("虛構非球員", names)
        by_name = {player["display_name"]: player for player in directory["players"]}
        self.assertEqual(by_name["虛構常回"]["observed_replies"], 2)
        self.assertEqual(by_name["虛構少回"]["observed_replies"], 1)
        self.assertGreaterEqual(directory["history_games"], 2)

    def test_game_audience_reaches_guests_covering_the_game_start(self):
        team = self._player("虛構正式")[0]
        guest = self._player("虛構客座", team=False)[0]
        later_guest = self._player("虛構之後客座", team=False)[0]
        outsider = self._player("虛構路人", team=False)[0]
        with Session(self.engine) as session, session.begin():
            game = LegacyGameRecord(
                start_datetime=NOW + timedelta(days=10),
                home_team="臺大",
                away_team="虛構對手",
            )
            session.add(game)
            session.flush()
            game_id = game.id
            for person_id, starts in (
                (guest.person_id, NOW + timedelta(days=5)),
                (later_guest.person_id, NOW + timedelta(days=20)),
            ):
                session.add(
                    PersonQualificationRecord(
                        person_id=person_id,
                        qualification="guest_player",
                        status="active",
                        valid_from=starts,
                        valid_until=starts + timedelta(days=30),
                        created_at=NOW,
                        updated_at=NOW,
                    )
                )

        game_recipients = self.repository.expand_notification_recipients(
            {"type": "game", "game_id": game_id}, NOW
        )
        team_recipients = self.repository.expand_notification_recipients(
            {"type": "team"}, NOW
        )
        self.assertIn(team.person_id, game_recipients)
        # The guest period covers the game start even though it starts later.
        self.assertIn(guest.person_id, game_recipients)
        self.assertNotIn(later_guest.person_id, game_recipients)
        self.assertNotIn(outsider.person_id, game_recipients)
        # 全隊 stays team players only.
        self.assertNotIn(guest.person_id, team_recipients)
