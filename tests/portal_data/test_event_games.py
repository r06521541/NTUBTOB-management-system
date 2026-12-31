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
from shared_module.portal_data.domain import AuthorizationError, ConflictError
from shared_module.portal_data.identity_lifecycle import IdentityLifecycleRepository
from shared_module.portal_data.local_database import require_local_database_url
from shared_module.portal_data.repository import PostgresTeamPortalRepository
from sqlalchemy import create_engine, text

from tools.setup_portal_data_legacy import main as setup_legacy_fixture

DATABASE_URL = os.environ.get("PORTAL_DATA_TEST_DATABASE_URL") or os.environ.get(
    "PORTAL_DATA_DATABASE_URL"
)
NOW = datetime.now(timezone.utc).replace(microsecond=0)
START = NOW + timedelta(days=20)


@unittest.skipUnless(DATABASE_URL, "PostgreSQL event game tests need a local test DB")
class EventGamesPostgresTests(unittest.TestCase):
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
        config = Config("alembic.ini")
        config.set_main_option("sqlalchemy.url", DATABASE_URL)
        command.upgrade(config, "head")
        self.events = PostgresTeamPortalRepository(
            self.engine, (), allow_persisted_event_managers=True
        )
        self.identity = IdentityLifecycleRepository(self.engine)
        self.officer = self.events.create_person("Officer", access_level="officer").id
        self.player = self.events.create_person(
            "Player", qualifications=("team_player",)
        ).id
        self.game = self._game(START)
        self.event = self.events.create_event(
            self.officer, "Example weekend", "trip", START, ("team_player",)
        )

    def _game(self, start, opponent="Example", **times):
        values = {"invited": None, "cancelled": None, **times}
        with self.engine.begin() as connection:
            return connection.scalar(
                text(
                    "INSERT INTO ntubtob.games (start_datetime, duration, location, "
                    "home_team, away_team, invitation_time, cancellation_time) VALUES "
                    "(:start, 120, 'Field', '臺大', :opponent, :invited, :cancelled) "
                    "RETURNING id"
                ),
                {"start": start, "opponent": opponent, **values},
            )

    def _set(self, game_id, column, value):
        with self.engine.begin() as connection:
            connection.execute(
                text(f"UPDATE ntubtob.games SET {column} = :v WHERE id = :i"),
                {"v": value, "i": game_id},
            )

    def _friendly(self, start=START, opponent="Friendly", kind="friendly", **times):
        game_id = self._game(start, opponent, **times)
        with self.engine.begin() as connection:
            connection.execute(
                text(
                    "INSERT INTO ntubtob.manual_games (game_id, kind, request_key, "
                    "request_hash, created_by_person_id, created_at) VALUES "
                    "(:game, :kind, :key, :key, :actor, :now)"
                ),
                {
                    "game": game_id,
                    "kind": kind,
                    "key": f"{game_id:064d}",
                    "actor": self.officer,
                    "now": NOW,
                },
            )
        return game_id

    def _cancelled(self, game_id):
        with self.engine.connect() as connection:
            return (
                connection.scalar(
                    text("SELECT cancellation_time FROM ntubtob.games WHERE id = :i"),
                    {"i": game_id},
                )
                is not None
            )

    def _add(self, game_id, request_id="add-game-1"):
        return self.events.add_game_activity(
            self.officer, self.event, game_id, request_id
        )

    def _managed(self):
        return self.events.managed_event(self.officer, self.event)["activities"]

    def _seen(self):
        return self.identity.scoped_event(self.player, self.event, NOW)["activities"]

    def test_an_event_holds_several_games_and_each_only_once(self):
        first = self._add(self.game)
        self.assertEqual(self._add(self.game, "add-game-2"), first)
        self._add(self._game(START + timedelta(hours=4), "Other"), "add-game-3")
        self.assertEqual(
            [
                (row["title"], row["activity_type"], row["start_at"], row["end_at"])
                for row in self._managed()
            ],
            [
                ("比賽 vs Example", "game", START, START + timedelta(hours=2)),
                (
                    "比賽 vs Other",
                    "game",
                    START + timedelta(hours=4),
                    START + timedelta(hours=6),
                ),
            ],
        )

    def test_the_entry_follows_the_game_and_cannot_be_edited(self):
        activity = self._add(self.game)
        moved = START + timedelta(days=1)
        self._set(self.game, "start_datetime", moved)
        self.assertEqual(self._managed()[0]["start_at"], moved)
        with self.assertRaises(ConflictError):
            self.events.update_activity(
                self.officer,
                self.event,
                activity,
                "Renamed",
                "meal",
                START,
                None,
                "edit-game-1",
            )
        self._set(self.game, "cancellation_time", NOW)
        self.assertEqual(self._managed()[0]["title"], "比賽 vs Example（已取消）")

    def test_invitees_reply_to_the_game_once_it_is_invited(self):
        self._add(self.game)
        self.events.publish_event(self.officer, self.event, "publish-games-1")
        entry = self._seen()[0]
        self.assertEqual(entry["title"], "比賽 vs Example")
        self.assertIsNone(entry["linked_game_id"])
        self._set(self.game, "invitation_time", NOW)
        self.assertEqual(self._seen()[0]["linked_game_id"], self.game)

    def test_a_published_event_can_get_a_game_and_removing_it_keeps_the_game(self):
        self.events.publish_event(self.officer, self.event, "publish-games-1")
        activity = self._add(self.game)
        self.assertEqual(self._add(self.game), activity)
        self.events.delete_activity(
            self.officer, self.event, activity, request_id="remove-game-1"
        )
        self.assertEqual(self._managed(), ())
        self._add(self.game, "add-game-2")
        self.events.cancel_event(self.officer, self.event, "cancel-event-1")
        with self.engine.connect() as connection:
            self.assertIsNone(
                connection.scalar(
                    text(
                        "SELECT cancellation_time FROM ntubtob.games WHERE id = :game"
                    ),
                    {"game": self.game},
                )
            )

    def test_cancelling_an_event_takes_only_the_named_friendlies_along(self):
        friendly = self._friendly()
        kept = self._friendly(START + timedelta(hours=3), "Kept")
        for index, game_id in enumerate((self.game, friendly, kept)):
            self._add(game_id, f"add-game-{index}")
        self.assertEqual(
            [row["cancellable_friendly"] for row in self._managed()],
            [False, True, True],
        )
        self.events.publish_event(self.officer, self.event, "publish-games-1")

        def cancel(request_id, games):
            return self.events.cancel_event(self.officer, self.event, request_id, games)

        result = cancel("cancel-event-1", (friendly,))
        self.assertEqual(result["status"], "cancelled")
        self.assertEqual(
            [game["away_team"] for game in result["cancelled_games"]], ["Friendly"]
        )
        self.assertEqual(
            [self._cancelled(game) for game in (self.game, friendly, kept)],
            [False, True, False],
        )
        self.assertFalse(cancel("cancel-event-1", (friendly,)).get("cancelled_games"))
        for request_id, games in (
            ("cancel-event-1", (kept,)),
            ("cancel-event-1", ()),
            ("cancel-event-2", (kept,)),
        ):
            with self.subTest(request_id=request_id, games=games):
                with self.assertRaises(ConflictError):
                    cancel(request_id, games)
        self.assertFalse(self._cancelled(kept))

    def test_one_game_that_may_not_be_cancelled_stops_everything(self):
        friendly = self._friendly()
        extra = self._friendly(START + timedelta(hours=3), "Extra", "league_extra")
        started = self._friendly(START + timedelta(hours=6), "Started")
        elsewhere = self._friendly(START + timedelta(hours=9), "Elsewhere")
        for index, game_id in enumerate((self.game, friendly, extra, started)):
            self._add(game_id, f"add-game-{index}")
        self._set(started, "start_datetime", NOW - timedelta(hours=1))
        self.events.publish_event(self.officer, self.event, "publish-games-1")
        for refused in (self.game, extra, started, elsewhere, 999_999):
            with self.subTest(refused=refused), self.assertRaises(ConflictError):
                self.events.cancel_event(
                    self.officer, self.event, "cancel-event-1", (friendly, refused)
                )
        with self.assertRaises(AuthorizationError):
            self.events.cancel_event(
                self.player, self.event, "cancel-event-1", (friendly,)
            )
        self.assertFalse(self._cancelled(friendly))
        self.assertEqual(
            self.events.managed_event(self.officer, self.event)["status"], "published"
        )

    def test_deleting_a_draft_keeps_its_games_and_is_safe_to_repeat(self):
        self._add(self.game)
        with self.assertRaises(AuthorizationError):
            self.events.delete_draft_event(self.player, self.event)
        self.events.delete_draft_event(self.officer, self.event)
        self.events.delete_draft_event(self.officer, self.event)
        self.assertEqual(self.events.managed_events(self.officer), ())
        with self.engine.connect() as connection:
            self.assertEqual(
                connection.scalar(text("SELECT count(*) FROM ntubtob.activities")), 0
            )
        self.assertFalse(self._cancelled(self.game))

    def test_published_events_and_audited_drafts_are_not_deleted(self):
        self.events.publish_event(self.officer, self.event, "publish-games-1")
        adjusted = self.events.create_event(
            self.officer, "Adjusted", "meal", START, ("team_player",)
        )
        self.events.set_invitee_override(
            self.officer,
            adjusted,
            self.player,
            "exclude",
            "team_player",
            "Example reason",
            "override-1",
        )
        for event_id in (self.event, adjusted):
            with self.subTest(event_id=event_id), self.assertRaises(ConflictError):
                self.events.delete_draft_event(self.officer, event_id)
        self.assertEqual(len(self.events.managed_events(self.officer)), 2)

    def test_games_that_cannot_be_played_and_other_people_are_refused(self):
        for game_id in (
            999_999,
            self._game(NOW - timedelta(hours=1)),
            self._game(START, "Gone", cancelled=NOW),
        ):
            with self.subTest(game_id=game_id), self.assertRaises(ConflictError):
                self._add(game_id)
        with self.assertRaises(AuthorizationError):
            self.events.add_game_activity(
                self.player, self.event, self.game, "add-game-9"
            )
        self.assertEqual(self._managed(), ())


if __name__ == "__main__":
    unittest.main()
