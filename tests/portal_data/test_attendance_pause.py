from __future__ import annotations

import os
import sys
import unittest
from datetime import datetime, timedelta, timezone
from pathlib import Path

SHARED_LIB_ROOT = Path(__file__).resolve().parents[2] / "shared_lib"
if str(SHARED_LIB_ROOT) not in sys.path:
    sys.path.insert(0, str(SHARED_LIB_ROOT))

from alembic import command
from alembic.config import Config
from shared_module.portal_data.attendance_pause import (
    AttendancePauseRepository,
    AttendancePauseUnavailable,
)
from shared_module.portal_data.domain import AuthorizationError, ConflictError
from shared_module.portal_data.identity_lifecycle import IdentityLifecycleRepository
from shared_module.portal_data.local_database import require_local_database_url
from shared_module.portal_data.system_notifications import SystemNotificationRepository
from sqlalchemy import create_engine, text

from tools.setup_portal_data_legacy import main as setup_legacy_fixture

DATABASE_URL = os.environ.get("PORTAL_DATA_TEST_DATABASE_URL") or os.environ.get(
    "PORTAL_DATA_DATABASE_URL"
)
PAUSE_REVISION = "0018_attendance_pauses"
NOW = datetime(2037, 3, 1, 12, tzinfo=timezone.utc)
DAY = timedelta(days=1)


@unittest.skipUnless(DATABASE_URL, "PostgreSQL pause tests need a local test DB")
class AttendancePausePostgresTests(unittest.TestCase):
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
        command.upgrade(self.config, PAUSE_REVISION)
        with self.engine.begin() as connection:
            connection.execute(
                text(
                    "INSERT INTO ntubtob.attendance_reply_types (id, description) "
                    "VALUES (1, 'attending'), (2, 'not attending') "
                    "ON CONFLICT (id) DO NOTHING"
                )
            )
            self.abroad, self.playing = connection.scalars(
                text(
                    "INSERT INTO ntubtob.people "
                    "(display_name, portal_access_level, portal_status, version, "
                    "created_at, updated_at) VALUES "
                    "('Abroad', 'basic', 'active', 1, :now, :now), "
                    "('Playing', 'basic', 'active', 1, :now, :now) RETURNING id"
                ),
                {"now": NOW},
            ).all()
            connection.execute(
                text(
                    "INSERT INTO ntubtob.person_qualifications "
                    "(person_id, qualification, status, created_at, updated_at) "
                    "SELECT id, 'team_player', 'active', :now, :now "
                    "FROM ntubtob.people WHERE id IN (:a, :b)"
                ),
                {"now": NOW, "a": self.abroad, "b": self.playing},
            )
        # prior[0] is yesterday's game, prior[12] the 13th game back.
        self.prior = [self._game(NOW - DAY * n) for n in range(1, 14)]
        self.next_game = self._game(NOW + DAY * 2)
        self.pauses = AttendancePauseRepository(self.engine)
        self.system = SystemNotificationRepository(self.engine)
        self.identity = IdentityLifecycleRepository(self.engine)

    def _game(self, start):
        with self.engine.begin() as connection:
            return connection.scalar(
                text(
                    "INSERT INTO ntubtob.games (start_datetime, duration, location, "
                    "home_team, away_team, invitation_time) VALUES "
                    "(:start, 180, 'Park', 'Home', 'Away', :invited) RETURNING id"
                ),
                {"start": start, "invited": NOW - DAY * 60},
            )

    def _reply(self, game_id, person_id=None, member_id=None):
        with self.engine.begin() as connection:
            connection.execute(
                text(
                    "INSERT INTO ntubtob.game_attendance_replies "
                    "(game_id, person_id, member_id, reply, updated_at) "
                    "VALUES (:g, :p, :m, 2, :now)"
                ),
                {"g": game_id, "p": person_id, "m": member_id, "now": NOW},
            )

    def _trackable(self):
        (roster,) = self.system.invited_game_rosters(NOW, NOW + DAY * 3)
        return roster.trackable

    def _report(self):
        report = self.identity.game_attendance_report(self.next_game)
        return {row["person_id"] for row in report["unanswered"]}

    def test_a_paused_player_is_neither_reminded_nor_followed_up(self):
        both = {self.abroad, self.playing}
        for person_id in both:
            self._reply(self.prior[0], person_id)
        self.assertEqual(self._trackable(), both)
        self.assertEqual(self._report(), both)
        self.assertFalse(self.pauses.get(self.abroad))
        for _ in range(2):  # a retried request changes nothing
            self.assertTrue(self.pauses.choose(self.abroad, True, NOW))
        self.assertTrue(self.pauses.get(self.abroad))
        self.assertEqual(self._trackable(), {self.playing})
        self.assertEqual(self._report(), {self.playing})
        # Still on the roster, so cancellations and changes reach them.
        (roster,) = self.system.invited_game_rosters(NOW, NOW + DAY * 3)
        self.assertIn(self.abroad, roster.replies)
        self.assertFalse(self.pauses.choose(self.abroad, False, NOW))
        self.assertEqual(self._trackable(), both)
        self.assertEqual(self._report(), both)

    def test_the_pause_ends_once_the_last_reply_is_over_twelve_games_back(self):
        self._reply(self.prior[11], self.abroad)
        self.pauses.choose(self.abroad, True, NOW)
        self.assertEqual(self.system.release_lapsed_pauses(NOW), 0)
        # One more game is played without a reply: the twelfth becomes 13th.
        self._game(NOW - timedelta(hours=1))
        self.assertEqual(self.system.release_lapsed_pauses(NOW), 1)
        self.assertFalse(self.pauses.get(self.abroad))
        self.assertEqual(self._trackable(), frozenset())
        # Back again: one reply and they are tracked as usual.
        self._reply(self.prior[0], self.abroad)
        self.assertEqual(self._trackable(), {self.abroad})

    def test_a_member_reply_or_an_upcoming_reply_keeps_the_pause(self):
        with self.engine.begin() as connection:
            connection.execute(
                text("UPDATE ntubtob.members SET person_id = :p WHERE id = 9201"),
                {"p": self.abroad},
            )
        self._reply(self.prior[3], member_id=9201)
        self._reply(self.next_game, self.playing)
        for person_id in (self.abroad, self.playing):
            self.pauses.choose(person_id, True, NOW)
        self.assertEqual(self.system.release_lapsed_pauses(NOW), 0)

    def test_only_an_administrator_changes_somebody_else(self):
        with self.assertRaises(AuthorizationError):
            self.identity.set_attendance_pause(self.playing, self.abroad, True)
        self.assertFalse(self.pauses.get(self.abroad))
        with self.engine.begin() as connection:
            connection.execute(
                text("UPDATE ntubtob.members SET person_id = :p WHERE id = 9201"),
                {"p": self.playing},
            )
            connection.execute(
                text(
                    "INSERT INTO ntubtob.auth_identities (provider, provider_subject, "
                    "person_id, status, created_at, updated_at) VALUES "
                    "('line', 'fake-pause-admin', :p, 'linked', :now, :now)"
                ),
                {"p": self.playing, "now": NOW},
            )
        admin = IdentityLifecycleRepository(
            self.engine, authority_mode="legacy_allowlist", admin_member_ids={9201}
        )
        admin.set_attendance_pause(self.playing, self.abroad, True)
        people = admin.admin_dashboard(self.playing)["people"]
        paused = {item["person_id"]: item["attendance_paused"] for item in people}
        self.assertTrue(paused[self.abroad])
        self.assertFalse(paused[self.playing])
        with self.assertRaises(ConflictError):
            admin.set_attendance_pause(self.playing, 999999, True)

    def test_an_older_database_means_nobody_is_paused(self):
        self._reply(self.prior[0], self.abroad)
        command.downgrade(self.config, "0017_notification_preferences")
        self.assertEqual(self._trackable(), {self.abroad})
        self.assertEqual(self._report(), {self.abroad})
        self.assertEqual(self.system.release_lapsed_pauses(NOW), 0)
        with self.assertRaises(AttendancePauseUnavailable):
            self.pauses.get(self.abroad)
        with self.assertRaises(AttendancePauseUnavailable):
            self.pauses.choose(self.abroad, True, NOW)


if __name__ == "__main__":
    unittest.main()
