import unittest
from datetime import datetime, timedelta, timezone

from shared_lib.shared_module.portal_data.repository import event_notification_text

START = datetime(2026, 8, 22, 10, tzinfo=timezone.utc)  # 8/22（六）18:00 in Taipei


class EventNotificationTextTest(unittest.TestCase):
    def test_published_names_the_event_time_and_activities(self):
        self.assertEqual(
            event_notification_text("event_published", "八月聚餐", START, 2),
            (
                "新活動：八月聚餐",
                "8/22（六）18:00 起・共 2 項行程。點進來看看，能不能參加都回覆一下喔！",
            ),
        )
        self.assertEqual(
            event_notification_text("event_published", "八月聚餐", START, 0)[1],
            "8/22（六）18:00 起。點進來看看，能不能參加都回覆一下喔！",
        )

    def test_updated_and_cancelled(self):
        later = START + timedelta(minutes=30)
        self.assertEqual(
            event_notification_text("event_updated", "八月聚餐", later, 2),
            (
                "活動有更新：八月聚餐",
                "時間或行程有調整，現在是 8/22（六）18:30 起。請再看一下，有變動記得改回覆。",
            ),
        )
        self.assertEqual(
            event_notification_text("event_cancelled", "八月聚餐", START, 2),
            (
                "活動取消：八月聚餐",
                "原訂 8/22（六）18:00 的活動取消了，不用到場。有問題請問幹部。",
            ),
        )

    def test_long_titles_fit_the_120_character_title_limit(self):
        title, _ = event_notification_text("event_updated", "活" * 200, START, 1)
        self.assertLessEqual(len(title), 120)
        self.assertTrue(title.endswith("…"))

    def test_unknown_type_is_rejected(self):
        with self.assertRaises(ValueError):
            event_notification_text("officer_personal", "八月聚餐", START, 1)


if __name__ == "__main__":
    unittest.main()
