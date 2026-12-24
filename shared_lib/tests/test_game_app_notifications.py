import unittest
from datetime import datetime, timedelta, timezone
from types import SimpleNamespace

from shared_lib.shared_module import game_app_notifications as notes
from shared_lib.shared_module.game_app_notifications import GameAppNotifier, GameFacts

TAIPEI = timezone(timedelta(hours=8))
NOW = datetime(2026, 12, 20, 9, tzinfo=TAIPEI)


def game(**values):
    base = dict(
        game_id=7,
        start=datetime(2026, 12, 26, 11, tzinfo=TAIPEI),
        duration_minutes=150,
        location="假球場",
        opponent="假對手",
        is_home=True,
    )
    base.update(values)
    return GameFacts(**base)


class TextTest(unittest.TestCase):
    def test_invitation(self):
        self.assertEqual(
            notes.invitation(game(), TAIPEI),
            (
                "比賽邀請：12/26（六）vs 假對手",
                "11:00–13:30 @假球場・先守（三壘側）。能不能來都點進來回覆一下，方便幹部安排🙏",
            ),
        )

    def test_away_games_bat_first(self):
        self.assertEqual(notes.side(game(is_home=False)), "先攻（一壘側）")

    def test_reminder_lists_a_double_header_and_gathering(self):
        title, body = notes.reminder(
            [
                game(game_id=8, start=datetime(2026, 12, 26, 14, tzinfo=TAIPEI)),
                game(offseason=True),
            ],
            TAIPEI,
        )
        self.assertEqual(title, "明天有比賽⚾ 12/26（六）@假球場")
        self.assertEqual(
            body,
            "10:00 集合。\n"
            "🥎 11:00–13:30 vs 假對手・先守（三壘側）\n"
            "⚾ 14:00–16:30 vs 假對手・先守（三壘側）\n"
            "季後賽身分證要記得帶！",
        )

    def test_cancellation_and_postponement(self):
        self.assertEqual(
            notes.cancellation(game(), TAIPEI),
            (
                "比賽取消：12/26（六）vs 假對手",
                "原訂 11:00 @假球場，當天不用到場。有疑問請問幹部。",
            ),
        )
        self.assertEqual(
            notes.postponement(game(), "因雨延賽", TAIPEI),
            ("延賽：12/26（六）vs 假對手", "當天不用到場。聯盟說明：因雨延賽"),
        )

    def test_change_lists_only_what_changed(self):
        title, body = notes.change(
            game(),
            game(start=datetime(2026, 12, 26, 12, tzinfo=TAIPEI), location="新球場"),
            TAIPEI,
        )
        self.assertEqual(title, "賽程異動：12/26（六）vs 假對手")
        self.assertEqual(
            body,
            "11:00–13:30 → 12:00–14:30，假球場 → 新球場。"
            "已回覆的人請確認還能不能來，不行記得改回覆。",
        )

    def test_reschedule(self):
        self.assertEqual(
            notes.reschedule(
                game(), game(start=datetime(2027, 1, 2, 9, tzinfo=TAIPEI)), TAIPEI
            ),
            (
                "比賽改期：vs 假對手 改到 1/2（六）",
                "09:00–11:30 @假球場。原本的回覆已清空，麻煩重新回覆。",
            ),
        )

    def test_texts_fit_the_notification_bounds(self):
        long = game(opponent="對" * 40, location="場" * 40)
        for title, body in (
            notes.invitation(long, TAIPEI),
            notes.reminder([long, long], TAIPEI),
            notes.change(long, long, TAIPEI),
        ):
            self.assertLessEqual(len(title), 120)
            self.assertLessEqual(len(body), 500)


class FakeRepository:
    def __init__(self, replies):
        self.replies = replies
        self.published = []

    def rosters_for_games(self, game_ids):
        return [
            SimpleNamespace(game_id=game_id, replies=self.replies.get(game_id, {}))
            for game_id in game_ids
        ]

    def publish(self, **values):
        self.published.append(values)
        return len(self.published)


class NotifierTest(unittest.TestCase):
    def notifier(self, replies):
        repository = FakeRepository(replies)
        return GameAppNotifier(repository, TAIPEI, lambda: NOW), repository

    def test_invitation_and_changes_go_to_every_team_player(self):
        notifier, repository = self.notifier({7: {1: None, 2: 2, 3: 1}})
        notifier.invitation(game())
        notifier.cancellation(game())
        self.assertEqual(
            [
                (item["notification_type"], item["recipient_ids"])
                for item in repository.published
            ],
            [("attendance_reminder", (1, 2, 3)), ("game_change", (1, 2, 3))],
        )
        self.assertEqual(repository.published[0]["game_id"], 7)
        self.assertEqual(repository.published[0]["now"], NOW)

    def test_reminder_skips_players_who_said_no_or_did_not_reply(self):
        notifier, repository = self.notifier(
            {7: {1: 1, 2: 2, 3: None}, 8: {4: 5, 5: 3, 6: 4}}
        )
        notifier.reminder(
            [game(game_id=8, start=NOW + timedelta(days=6, hours=5)), game()]
        )
        (published,) = repository.published
        self.assertEqual(published["notification_type"], "game_reminder")
        self.assertEqual(published["game_id"], 7)
        self.assertEqual(published["recipient_ids"], (1, 4, 5, 6))

    def test_nobody_to_tell_publishes_nothing(self):
        notifier, repository = self.notifier({})
        self.assertIsNone(notifier.invitation(game()))
        self.assertIsNone(notifier.reminder([]))
        self.assertEqual(repository.published, [])


if __name__ == "__main__":
    unittest.main()
