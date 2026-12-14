import logging
import unittest
from datetime import datetime, timedelta, timezone
from types import SimpleNamespace
from unittest.mock import Mock

from shared_lib.shared_module.attendance_reply import (
    TAIPEI,
    AttendanceReplyCommand,
    AttendanceReplyNotification,
    AttendanceReplyService,
    NotificationStatus,
)


class AttendanceReplyServiceTest(unittest.TestCase):
    def setUp(self):
        # 21:30 Taipei on 8/18.
        self.now = datetime(2026, 8, 18, 13, 30, tzinfo=timezone.utc)
        self.repository = SimpleNamespace(reply_to_game=Mock(return_value=True))
        self.notifier = Mock()
        self.logger = Mock(spec=logging.Logger)
        self.service = AttendanceReplyService(
            self.repository,
            self.notifier,
            clock=lambda: self.now,
            logger=self.logger,
        )

    def command(self, *, starts_in=timedelta(hours=6), reply=1, game_start=None):
        return AttendanceReplyCommand(
            person_id=44,
            game_id=23,
            reply=reply,
            game_start=game_start or self.now + starts_in,
            notification=AttendanceReplyNotification(
                game_summary="Fictional game",
                person_name="Fake Player",
                reply_label="attending",
            ),
            user_id=9,
        )

    def test_changed_reply_is_persisted_before_urgent_notification(self):
        calls = []
        self.repository.reply_to_game.side_effect = (
            lambda *args: calls.append("persisted") or True
        )
        self.notifier.side_effect = lambda _notification: calls.append("notified")

        result = self.service.reply(self.command())

        self.assertEqual(calls, ["persisted", "notified"])
        self.repository.reply_to_game.assert_called_once_with(44, 23, 1, 9)
        self.assertTrue(result.changed)
        self.assertTrue(result.urgent)
        self.assertEqual(result.notification_status, NotificationStatus.SUCCEEDED)

    def test_same_reply_does_not_notify(self):
        self.repository.reply_to_game.return_value = False

        result = self.service.reply(self.command())

        self.assertFalse(result.changed)
        self.assertFalse(result.urgent)
        self.assertEqual(result.notification_status, NotificationStatus.NOT_REQUIRED)
        self.notifier.assert_not_called()

    def taipei(self, month, day, hour, minute=0, microsecond=0):
        return datetime(2026, month, day, hour, minute, 0, microsecond, tzinfo=TAIPEI)

    def test_reply_before_previous_evening_cutoff_does_not_notify(self):
        self.now = self.taipei(8, 18, 20, 59, 999999)

        result = self.service.reply(
            self.command(game_start=self.taipei(8, 19, 19)),
        )

        self.assertTrue(result.changed)
        self.assertFalse(result.urgent)
        self.assertEqual(result.notification_status, NotificationStatus.NOT_REQUIRED)
        self.notifier.assert_not_called()

    def test_reply_at_previous_day_21_taipei_notifies(self):
        self.now = self.taipei(8, 18, 21)

        result = self.service.reply(
            self.command(game_start=self.taipei(8, 19, 19)),
        )

        self.assertTrue(result.urgent)
        self.assertEqual(result.notification_status, NotificationStatus.SUCCEEDED)
        self.notifier.assert_called_once()

    def test_cutoff_uses_the_games_taipei_calendar_day(self):
        # A 00:30 game on 8/19 has its cutoff at 21:00 on 8/18, so a reply
        # four hours earlier (20:30 on 8/18) is not urgent yet.
        self.now = self.taipei(8, 18, 20, 30)

        result = self.service.reply(
            self.command(game_start=self.taipei(8, 19, 0, 30)),
        )

        self.assertFalse(result.urgent)
        self.notifier.assert_not_called()

    def test_reply_after_game_start_does_not_notify(self):
        game_start = self.taipei(8, 18, 21, 15)

        result = self.service.reply(self.command(game_start=game_start))

        self.assertFalse(result.urgent)
        self.notifier.assert_not_called()

    def test_notification_failure_is_a_safe_result_after_persistence(self):
        self.notifier.side_effect = RuntimeError("fake secret-bearing SDK detail")

        result = self.service.reply(self.command())

        self.repository.reply_to_game.assert_called_once()
        self.assertTrue(result.changed)
        self.assertEqual(result.notification_status, NotificationStatus.FAILED)
        self.assertEqual(result.notification_error, "attendance_notification_failed")
        self.logger.warning.assert_called_once_with(
            "attendance_reply_notification_failed"
        )

    def test_repository_failure_propagates_without_notification(self):
        failure = RuntimeError("repository rejected reply")
        self.repository.reply_to_game.side_effect = failure

        with self.assertRaises(RuntimeError) as raised:
            self.service.reply(self.command())

        self.assertIs(raised.exception, failure)
        self.notifier.assert_not_called()

    def test_invalid_reply_is_left_to_repository_contract(self):
        failure = ValueError("invalid reply")
        self.repository.reply_to_game.side_effect = failure

        with self.assertRaises(ValueError):
            self.service.reply(self.command(reply=99))

        self.repository.reply_to_game.assert_called_once_with(44, 23, 99, 9)
        self.notifier.assert_not_called()

    def test_absent_user_id_preserves_three_argument_repository_caller(self):
        command = self.command()
        command = AttendanceReplyCommand(
            person_id=command.person_id,
            game_id=command.game_id,
            reply=command.reply,
            game_start=command.game_start,
            notification=command.notification,
        )

        self.service.reply(command)

        self.repository.reply_to_game.assert_called_once_with(44, 23, 1)

    def test_naive_game_start_fails_before_repository(self):
        command = self.command()
        command = AttendanceReplyCommand(
            person_id=command.person_id,
            game_id=command.game_id,
            reply=command.reply,
            game_start=command.game_start.replace(tzinfo=None),
            notification=command.notification,
            user_id=command.user_id,
        )

        with self.assertRaises(ValueError):
            self.service.reply(command)

        self.repository.reply_to_game.assert_not_called()
        self.notifier.assert_not_called()

    def test_naive_clock_fails_before_persistence(self):
        service = AttendanceReplyService(
            self.repository,
            self.notifier,
            clock=lambda: datetime(2026, 8, 18, 12),
            logger=self.logger,
        )

        with self.assertRaises(ValueError):
            service.reply(self.command())

        self.repository.reply_to_game.assert_not_called()
        self.notifier.assert_not_called()

    def test_notification_message_preserves_existing_management_contract(self):
        notification = self.command().notification

        self.assertEqual(
            notification.management_message(),
            "【臨時改回覆】Fake Player改成「attending」：Fictional game",
        )

    def test_officer_game_label_names_the_opponent_in_taipei_time(self):
        from shared_module.attendance_reply import officer_game_label

        start = datetime(2026, 12, 25, 3, tzinfo=timezone.utc)
        self.assertEqual(
            officer_game_label(start, "臺大", "Example Opponent"),
            "12/25（五）11:00 vs Example Opponent",
        )
        self.assertEqual(
            officer_game_label(start, "Example Host", "台大"),
            "12/25（五）11:00 vs Example Host",
        )

    def test_game_already_started_at_notification_time_does_not_notify(self):
        result = self.service.reply(self.command(starts_in=timedelta(0)))

        self.assertTrue(result.changed)
        self.assertFalse(result.urgent)
        self.notifier.assert_not_called()


if __name__ == "__main__":
    unittest.main()
