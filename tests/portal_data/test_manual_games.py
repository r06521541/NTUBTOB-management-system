from __future__ import annotations

import os
import sys
import unittest
from dataclasses import replace
from datetime import datetime, timedelta, timezone
from pathlib import Path

SHARED_LIB_ROOT = Path(__file__).resolve().parents[2] / "shared_lib"
if str(SHARED_LIB_ROOT) not in sys.path:
    sys.path.insert(0, str(SHARED_LIB_ROOT))

from alembic import command
from alembic.config import Config
from shared_module.portal_data.domain import (
    AuthorizationError,
    ConflictError,
    ValidationError,
)
from shared_module.portal_data.identity_lifecycle import IdentityLifecycleRepository
from shared_module.portal_data.local_database import require_local_database_url
from shared_module.portal_data.manual_games import (
    ManualGameRepository,
    ManualGamesUnavailable,
    NewGame,
    ReusedRequestKey,
    adopt_game,
    unadopted_game_kinds,
)
from shared_module.portal_data.repository import PostgresTeamPortalRepository
from sqlalchemy import create_engine, text

from tools.setup_portal_data_legacy import main as setup_legacy_fixture

DATABASE_URL = os.environ.get("PORTAL_DATA_TEST_DATABASE_URL") or os.environ.get(
    "PORTAL_DATA_DATABASE_URL"
)
MANUAL_GAMES_REVISION = "0019_manual_games"
NOW = datetime(2037, 3, 1, 12, tzinfo=timezone.utc)
DAY = timedelta(days=1)
FRIENDLY = NewGame("friendly", "Example Friends", "home", NOW + DAY * 5, 150, "Park")
EXTRA = NewGame("league_extra", "Example League", "away", NOW + DAY * 6, 120, "Park")


@unittest.skipUnless(DATABASE_URL, "PostgreSQL manual game tests need a local test DB")
class ManualGamesPostgresTests(unittest.TestCase):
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
        command.upgrade(self.config, MANUAL_GAMES_REVISION)
        with self.engine.begin() as connection:
            self.officer, self.player = connection.scalars(
                text(
                    "INSERT INTO ntubtob.people "
                    "(display_name, portal_access_level, portal_status, version, "
                    "created_at, updated_at) VALUES "
                    "('Officer', 'officer', 'active', 1, :now, :now), "
                    "('Player', 'basic', 'active', 1, :now, :now) RETURNING id"
                ),
                {"now": NOW},
            ).all()
            self.invited = connection.scalar(
                text(
                    "INSERT INTO ntubtob.games (start_datetime, duration, location, "
                    "home_team, away_team, invitation_time) VALUES "
                    "(:start, 180, 'Field', '臺大', 'Example League', :now) "
                    "RETURNING id"
                ),
                {"start": NOW + DAY * 2, "now": NOW},
            )
        portal = PostgresTeamPortalRepository(
            self.engine, (), allow_persisted_event_managers=True
        )
        self.games = ManualGameRepository(self.engine, portal._require_event_manager)
        self.identity = IdentityLifecycleRepository(self.engine)

    def _create(self, game, key="a", actor=None, digest="1"):
        return self.games.create(
            actor or self.officer,
            game,
            request_key=key * 64,
            request_hash=digest * 64,
            now=NOW,
        )

    def _count(self):
        with self.engine.connect() as connection:
            return connection.scalar(text("SELECT count(*) FROM ntubtob.games"))

    def test_an_added_game_is_stored_once_and_marked(self):
        before = self._count()
        created, replayed = self._create(FRIENDLY)
        self.assertFalse(replayed)
        self.assertEqual(
            (created["home_team"], created["away_team"], created["invited"]),
            ("臺大", "Example Friends", False),
        )
        again, replayed = self._create(FRIENDLY)
        self.assertTrue(replayed)
        self.assertEqual(again, created)
        with self.assertRaises(ReusedRequestKey):
            self._create(FRIENDLY, digest="2")
        self.assertEqual(self._count(), before + 1)
        self.assertEqual(unadopted_game_kinds(self.engine), {created["id"]: "friendly"})

    def test_an_open_game_at_the_same_time_is_a_conflict(self):
        created, _ = self._create(FRIENDLY)
        with self.assertRaises(ConflictError):
            self._create(replace(FRIENDLY, opponent="Other"), key="b")
        with self.engine.begin() as connection:
            connection.execute(
                text("UPDATE ntubtob.games SET cancellation_time = :n WHERE id = :i"),
                {"n": NOW, "i": created["id"]},
            )
        self._create(FRIENDLY, key="b")

    def test_only_event_managers_add_games_or_read_names(self):
        with self.assertRaises(AuthorizationError):
            self._create(FRIENDLY, actor=self.player)
        with self.assertRaises(AuthorizationError):
            self.games.options(self.player, NOW)

    def test_values_the_sync_or_messages_cannot_use_are_rejected(self):
        for bad in (
            replace(FRIENDLY, kind="other"),
            replace(FRIENDLY, side="left"),
            replace(FRIENDLY, opponent="台大"),
            replace(FRIENDLY, opponent="A\nB"),
            replace(FRIENDLY, location=" "),
            replace(FRIENDLY, duration_minutes=True),
            replace(FRIENDLY, duration_minutes=10),
            replace(FRIENDLY, start_at=NOW),
            replace(FRIENDLY, start_at=NOW + DAY * 400),
            replace(EXTRA, opponent="Example Typo"),
        ):
            with self.subTest(bad=bad), self.assertRaises(ValidationError):
                self._create(bad)

    def test_a_friendly_opponent_does_not_become_a_league_name(self):
        self._create(FRIENDLY)
        options = self.games.options(self.officer, NOW)
        self.assertIn("Example League", options["opponents"])
        self.assertNotIn("Example Friends", options["opponents"])
        self.assertNotIn("臺大", options["opponents"])
        self.assertIn("Park", options["locations"])

    def test_only_a_league_extra_is_adopted(self):
        friendly, _ = self._create(FRIENDLY)
        extra, _ = self._create(EXTRA, key="b")
        self.assertEqual(extra["home_team"], "Example League")
        for game in (friendly, extra):
            adopt_game(self.engine, game["id"], NOW)
        self.assertEqual(
            unadopted_game_kinds(self.engine), {friendly["id"]: "friendly"}
        )

    def test_an_uninvited_game_is_listed_on_request_but_not_opened(self):
        created, _ = self._create(FRIENDLY)
        usual = self.identity.scoped_games(self.player, NOW)
        self.assertNotIn(created["id"], [game["id"] for game in usual])
        self.assertTrue(all("invited" not in game for game in usual))
        listed = {
            game["id"]: game["invited"]
            for game in self.identity.scoped_games(
                self.player, NOW, include_uninvited=True
            )
        }
        self.assertEqual((listed[self.invited], listed[created["id"]]), (True, False))
        self.assertIsNone(self.identity.scoped_game(self.player, created["id"], NOW))

    def test_an_older_database_has_no_added_games(self):
        command.downgrade(self.config, "0018_attendance_pauses")
        self.assertEqual(unadopted_game_kinds(self.engine), {})
        with self.assertRaises(ManualGamesUnavailable):
            self._create(FRIENDLY)


if __name__ == "__main__":
    unittest.main()
