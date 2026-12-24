import os
import unittest
from datetime import datetime, timedelta, timezone
from types import SimpleNamespace
from unittest.mock import patch

# The Game model builds a lazy engine on import; point it at a fake URL that
# is never connected to.
with patch.dict(
    os.environ,
    {"PORTAL_DATA_DATABASE_URL": "postgresql+psycopg2://fake:fake@127.0.0.1:9/fake"},
):
    from shared_lib.shared_module.message_templates import line_notify_message
    from shared_lib.shared_module.message_templates.linebot_game_message import (
        batting_side,
        produce_cancellation_message_by_games,
    )

TAIPEI = timezone(timedelta(hours=8))


def fake_game(hour, summary, season=2):
    return SimpleNamespace(
        start_datetime=datetime(2026, 12, 25, hour, tzinfo=TAIPEI),
        season=season,
        generate_short_summary_for_team=lambda: summary,
        generate_summary_for_team=lambda: summary,
    )


class CancellationMessageTest(unittest.TestCase):
    def test_lists_games_in_time_order_between_opening_and_closing(self):
        message = produce_cancellation_message_by_games(
            [
                fake_game(13, "12/25（五）13:30 vs 假對手B @假球場"),
                fake_game(11, "12/25（五）11:00 vs 假對手A @假球場"),
            ]
        )
        self.assertEqual(
            message.text,
            "下面的比賽取消囉，當天不用到場：\n"
            "\n"
            "12/25（五）11:00 vs 假對手A @假球場\n"
            "12/25（五）13:30 vs 假對手B @假球場\n"
            "\n"
            "如有疑問請向幹部確認喔！",
        )


class WeeklyScheduleMessageTest(unittest.TestCase):
    def test_no_game_and_error_messages(self):
        self.assertEqual(
            line_notify_message.generate_no_game_message(),
            "本週賽程來囉📅 最近一個月沒有聯盟賽，大家好好休息！有臨時比賽幹部會再通知喔。",
        )
        self.assertEqual(
            line_notify_message.generate_error_message(),
            "本週賽程暫時讀不到，請先以幹部通知或聯盟官網為準，我們正在處理喔！",
        )

    def test_schedule_message_keeps_sections_with_new_opening(self):
        game = fake_game(11, "⚾ 12/25（五）1100 - 1330 vs 假對手A 先守 @假球場")
        with patch.object(
            line_notify_message.Game,
            "get_games_in_this_week_and_month",
            return_value=([game], []),
        ):
            message = line_notify_message.generate_schedule_message_for_team([game])
        self.assertTrue(message.startswith("本週賽程來囉📅\n\n本週的比賽如下：\n"))
        self.assertTrue(message.endswith("期待你到場助陣！\U0001F4AA"))


class InvitationBubbleTest(unittest.TestCase):
    def side(self, is_home):
        return batting_side(SimpleNamespace(get_is_home_team=lambda: is_home))

    def test_home_games_field_second_like_the_reminder_and_weekly_schedule(self):
        # The league's guest bats first, so the home team fields first.
        self.assertEqual(self.side(True), "先守（三壘側）")
        self.assertEqual(self.side(False), "先攻（一壘側）")


if __name__ == "__main__":
    unittest.main()
