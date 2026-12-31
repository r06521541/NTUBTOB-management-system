from __future__ import annotations

import os
import sys
import unittest
from datetime import datetime, timedelta, timezone
from pathlib import Path
from unittest.mock import patch

SHARED_LIB_ROOT = Path(__file__).resolve().parents[2] / "shared_lib"
if str(SHARED_LIB_ROOT) not in sys.path:
    sys.path.insert(0, str(SHARED_LIB_ROOT))

from alembic import command
from alembic.config import Config
from shared_module.portal_data.mobile_repository import MobileRepository
from shared_module.portal_data.system_notifications import SystemNotificationRepository
from sqlalchemy import create_engine, text

from tools.setup_portal_data_legacy import main as setup_legacy_fixture

DATABASE_URL = os.environ.get("PORTAL_DATA_TEST_DATABASE_URL") or os.environ.get(
    "PORTAL_DATA_DATABASE_URL"
)
NOW = datetime(2037, 3, 1, 12, tzinfo=timezone.utc)


@unittest.skipUnless(DATABASE_URL, "portal-data PostgreSQL URL is required")
class SystemNotificationRepositoryTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.engine = create_engine(DATABASE_URL)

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
        with self.engine.begin() as connection:
            connection.execute(
                text(
                    "INSERT INTO ntubtob.attendance_reply_types (id, description) "
                    "VALUES (1, 'attending'), (2, 'not attending') "
                    "ON CONFLICT (id) DO NOTHING"
                )
            )
            people = tuple(
                connection.scalars(
                    text(
                        "INSERT INTO ntubtob.people "
                        "(display_name, portal_access_level, portal_status, version, "
                        "created_at, updated_at) VALUES "
                        "('Player A', 'basic', 'active', 1, :now, :now), "
                        "('Player B', 'officer', 'active', 1, :now, :now), "
                        "('Former Player', 'basic', 'active', 1, :now, :now), "
                        "('Inactive Admin', 'admin', 'disabled', 1, :now, :now), "
                        "('Admin', 'admin', 'active', 1, :now, :now) RETURNING id"
                    ),
                    {"now": NOW},
                )
            )
            self.player_a, self.player_b, self.former, _inactive, self.admin = people
            connection.execute(
                text(
                    "INSERT INTO ntubtob.person_qualifications "
                    "(person_id, qualification, status, valid_until, created_at, "
                    "updated_at) VALUES "
                    "(:a, 'team_player', 'active', NULL, :now, :now), "
                    "(:b, 'team_player', 'active', NULL, :now, :now), "
                    "(:former, 'team_player', 'active', :ended, :now, :now)"
                ),
                {
                    "a": self.player_a,
                    "b": self.player_b,
                    "former": self.former,
                    "ended": NOW + timedelta(hours=1),
                    "now": NOW,
                },
            )
            connection.execute(
                text("UPDATE ntubtob.members SET person_id = :a WHERE id = 9201"),
                {"a": self.player_a},
            )
            self.invited, self.uninvited, self.cancelled = tuple(
                connection.scalars(
                    text(
                        "INSERT INTO ntubtob.games "
                        "(start_datetime, duration, location, home_team, away_team, "
                        "invitation_time, cancellation_time) VALUES "
                        "(:start, 180, 'Park', 'Home', 'Away', :now, NULL), "
                        "(:start, 180, 'Park', 'Home', 'Away', NULL, NULL), "
                        "(:start, 180, 'Park', 'Home', 'Away', :now, :now) "
                        "RETURNING id"
                    ),
                    {"start": NOW + timedelta(days=2), "now": NOW},
                )
            )
            connection.execute(
                text(
                    "INSERT INTO ntubtob.game_attendance_replies "
                    "(game_id, member_id, reply, updated_at) VALUES "
                    "(:game, 9201, 2, :earlier), (:game, 9201, 1, :now)"
                ),
                {"game": self.invited, "earlier": NOW - timedelta(hours=1), "now": NOW},
            )
        self.repository = SystemNotificationRepository(self.engine)

    def publish(self, **overrides):
        values = {
            "notification_type": "attendance_reminder",
            "title": "Fictional reminder",
            "body": "Fictional body",
            "game_id": self.invited,
            "recipient_ids": (self.player_b,),
            "now": NOW,
        }
        values.update(overrides)
        return self.repository.publish(**values)

    def test_rosters_cover_only_invited_open_games_and_latest_replies(self):
        rosters = self.repository.invited_game_rosters(NOW, NOW + timedelta(days=3))
        self.assertEqual([roster.game_id for roster in rosters], [self.invited])
        self.assertEqual(
            dict(rosters[0].replies), {self.player_a: 1, self.player_b: None}
        )

    def test_rosters_for_games_include_cancelled_and_uninvited_games(self):
        rosters = self.repository.rosters_for_games(
            (self.cancelled, self.uninvited, self.invited)
        )
        self.assertEqual(
            sorted(roster.game_id for roster in rosters),
            sorted((self.invited, self.uninvited, self.cancelled)),
        )
        by_game = {roster.game_id: dict(roster.replies) for roster in rosters}
        self.assertEqual(by_game[self.invited], {self.player_a: 1, self.player_b: None})
        self.assertEqual(
            by_game[self.cancelled], {self.player_a: None, self.player_b: None}
        )
        self.assertEqual(self.repository.rosters_for_games(()), [])

    def test_game_change_is_a_system_notification_type(self):
        self.assertIsNotNone(
            self.publish(notification_type="game_change", game_id=self.cancelled)
        )

    def test_trackable_means_a_reply_within_the_previous_twelve_games(self):
        with self.engine.begin() as connection:
            prior = list(
                connection.scalars(
                    text(
                        "INSERT INTO ntubtob.games "
                        "(start_datetime, duration, location, home_team, away_team, "
                        "invitation_time, cancellation_time) "
                        "SELECT :base - make_interval(days => n), 180, 'Park', "
                        "'Home', 'Away', :invited, NULL "
                        "FROM generate_series(1, 13) AS n ORDER BY n RETURNING id"
                    ),
                    {"base": NOW, "invited": NOW - timedelta(days=30)},
                )
            )
            # A cancelled game in between does not count as one of the twelve.
            connection.execute(
                text(
                    "INSERT INTO ntubtob.games "
                    "(start_datetime, duration, location, home_team, away_team, "
                    "invitation_time, cancellation_time) VALUES "
                    "(:start, 180, 'Park', 'Home', 'Away', :invited, :invited)"
                ),
                {
                    "start": NOW - timedelta(hours=12),
                    "invited": NOW - timedelta(days=30),
                },
            )
            # Player B answered only the 13th game back: too long ago.
            connection.execute(
                text(
                    "INSERT INTO ntubtob.game_attendance_replies "
                    "(game_id, person_id, reply, updated_at) VALUES (:g, :p, 2, :t)"
                ),
                {"g": prior[12], "p": self.player_b, "t": NOW - timedelta(days=14)},
            )

        def trackable():
            (roster,) = self.repository.invited_game_rosters(
                NOW, NOW + timedelta(days=3)
            )
            return roster.trackable

        self.assertEqual(trackable(), frozenset())
        with self.engine.begin() as connection:
            connection.execute(
                text(
                    "INSERT INTO ntubtob.game_attendance_replies "
                    "(game_id, person_id, reply, updated_at) VALUES (:g, :p, 1, :t)"
                ),
                {"g": prior[11], "p": self.player_b, "t": NOW - timedelta(days=13)},
            )
        self.assertEqual(trackable(), frozenset({self.player_b}))

    def test_officers_include_active_admins(self):
        self.assertEqual(
            self.repository.officer_recipient_ids(), (self.player_b, self.admin)
        )

    def test_publish_stores_once_with_pending_push(self):
        started = patch("shared_module.push_trigger.start_push_drain")
        start = started.start()
        self.addCleanup(started.stop)
        notification_id = self.publish()
        self.assertIsNotNone(notification_id)
        start.assert_called_once_with()
        self.assertIsNone(self.publish(body="Changed body"))
        start.assert_called_once_with()
        self.assertIsNotNone(self.publish(title="Another reminder"))
        self.assertEqual(start.call_count, 2)
        with self.engine.connect() as connection:
            deliveries = connection.execute(
                text(
                    "SELECT channel, status FROM ntubtob.mobile_notification_deliveries "
                    "WHERE notification_id = :id ORDER BY channel"
                ),
                {"id": notification_id},
            ).all()
            recipients = connection.scalars(
                text(
                    "SELECT person_id FROM ntubtob.mobile_notification_recipients "
                    "WHERE notification_id = :id"
                ),
                {"id": notification_id},
            ).all()
        self.assertEqual(
            [tuple(row) for row in deliveries],
            [("in_app", "succeeded"), ("push", "pending")],
        )
        self.assertEqual(recipients, [self.player_b])
        mobile = MobileRepository(self.engine)
        (push_delivery,) = mobile.pending_push_deliveries(limit=10)[:1]
        job = mobile.push_job(push_delivery, now=NOW)
        self.assertEqual(
            (job["notification_id"], job["title"]),
            (notification_id, "Fictional reminder"),
        )

    def test_publish_can_dedupe_on_title_and_body_prefixes(self):
        prefixes = ("Short 50% game_1 now", "Stage 3,")
        self.assertIsNotNone(
            self.publish(
                title="Short 50% game_1 now 8",
                body="Stage 3, 6 left",
                dedupe_prefixes=prefixes,
            )
        )
        self.assertIsNone(
            self.publish(
                title="Short 50% game_1 now 9",
                body="Stage 3, 4 left",
                dedupe_prefixes=prefixes,
            )
        )
        self.assertIsNotNone(
            self.publish(
                title="Short 50% game_1 now 9",
                body="Stage 1, 4 left",
                dedupe_prefixes=("Short 50% game_1 now", "Stage 1,"),
            )
        )

    def test_dedupe_prefixes_treat_like_wildcards_literally(self):
        self.publish(title="Short 50X gameX1 now 8", body="Stage 5, 6 left")
        self.assertIsNotNone(
            self.publish(
                title="Short 50% game_1 now 8",
                body="Stage 5, 6 left",
                dedupe_prefixes=("Short 50% game_1 now", "Stage 5,"),
            )
        )

    def test_officer_publish_with_the_same_title_does_not_block_system_send(self):
        with self.engine.begin() as connection:
            officer_notification = connection.scalar(
                text(
                    "INSERT INTO ntubtob.mobile_notifications "
                    "(notification_type, title, body, destination_type, "
                    "destination_game_id, created_at, visible_until) VALUES "
                    "('attendance_reminder', 'Fictional reminder', 'Body', 'game', "
                    ":game, :now, :until) RETURNING id"
                ),
                {"game": self.invited, "now": NOW, "until": NOW + timedelta(days=90)},
            )
            connection.execute(
                text(
                    "INSERT INTO ntubtob.mobile_notification_publish_audits "
                    "(notification_id, actor_person_id, audience_type, "
                    "audience_reference_id, preview_revision, recipient_count, "
                    "request_hash, created_at) VALUES "
                    "(:id, :actor, 'game', :game, :hash, 1, :hash, :now)"
                ),
                {
                    "id": officer_notification,
                    "actor": self.player_b,
                    "game": self.invited,
                    "hash": "0" * 64,
                    "now": NOW,
                },
            )
        self.assertIsNotNone(self.publish())

    def test_publish_rejects_unexpected_types_and_empty_recipients(self):
        with self.assertRaises(ValueError):
            self.publish(notification_type="officer_personal")
        with self.assertRaises(ValueError):
            self.publish(recipient_ids=())


if __name__ == "__main__":
    unittest.main()
