import unittest
from datetime import datetime, timezone
from unittest.mock import Mock

from shared_module.mobile_api import InvalidArgument, MobileApiError, MobilePrincipal
from shared_module.mobile_notifications import AttendancePauseService
from shared_module.portal_data.attendance_pause import AttendancePauseUnavailable

NOW = datetime(2026, 12, 31, 4, tzinfo=timezone.utc)
PLAYER = MobilePrincipal("session", 7, 12, "basic", "Player", 1)


class AttendancePauseServiceTest(unittest.TestCase):
    def setUp(self):
        self.repository = Mock()
        self.service = AttendancePauseService(self.repository, clock=lambda: NOW)

    def test_a_person_only_reads_and_changes_their_own_pause(self):
        self.repository.get.return_value = False
        self.repository.choose.return_value = True
        self.assertEqual(self.service.get(PLAYER), {"paused": False})
        self.assertEqual(self.service.choose(PLAYER, True), {"paused": True})
        self.repository.get.assert_called_once_with(7)
        self.repository.choose.assert_called_once_with(7, True, NOW)

    def test_the_choice_must_be_a_boolean(self):
        for value in (None, "true", 1):
            with self.assertRaises(InvalidArgument):
                self.service.choose(PLAYER, value)
        self.repository.choose.assert_not_called()

    def test_an_older_database_is_unavailable(self):
        self.repository.get.side_effect = AttendancePauseUnavailable()
        with self.assertRaisesRegex(MobileApiError, "unavailable"):
            self.service.get(PLAYER)


if __name__ == "__main__":
    unittest.main()
