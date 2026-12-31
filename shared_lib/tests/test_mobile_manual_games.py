import unittest
from datetime import datetime, timezone
from unittest.mock import Mock

from shared_module.mobile_api import (
    Conflict,
    IdempotencyConflict,
    InvalidArgument,
    MobileApiError,
    MobilePrincipal,
    PermissionDenied,
)
from shared_module.mobile_manual_games import ManualGameService
from shared_module.portal_data.domain import ConflictError
from shared_module.portal_data.manual_games import (
    ManualGamesUnavailable,
    ReusedRequestKey,
)

NOW = datetime(2026, 12, 31, 4, tzinfo=timezone.utc)
OFFICER = MobilePrincipal("session", 7, 12, "officer", "Officer", 1)
PLAYER = MobilePrincipal("session", 8, 13, "basic", "Player", 1)
KEY = "fictional-key-0001"
BODY = {
    "kind": "friendly",
    "opponent": " Example ",
    "side": "home",
    "start_at": "2027-01-09T09:00:00+08:00",
    "duration_minutes": 150,
    "location": "Example Field",
}


class ManualGameServiceTest(unittest.TestCase):
    def setUp(self):
        self.repository = Mock()
        self.repository.create.return_value = (
            {"id": 9, "start_at": datetime(2027, 1, 9, 1, tzinfo=timezone.utc)},
            False,
        )
        self.service = ManualGameService(self.repository, clock=lambda: NOW)

    def test_creates_with_a_key_bound_to_the_person(self):
        game, replayed = self.service.create(OFFICER, BODY, KEY)
        self.assertEqual(game, {"id": "game_9", "start_at": "2027-01-09T01:00:00Z"})
        self.assertFalse(replayed)
        call = self.repository.create.call_args
        self.assertEqual(call.args[0], 7)
        self.assertEqual(call.args[1].opponent, "Example")
        other = MobilePrincipal("session", 9, 14, "admin", "Admin", 1)
        self.service.create(other, BODY, KEY)
        again = self.repository.create.call_args
        self.assertEqual(call.kwargs["request_hash"], again.kwargs["request_hash"])
        self.assertNotEqual(call.kwargs["request_key"], again.kwargs["request_key"])
        self.assertNotIn(KEY, call.kwargs["request_key"])

    def test_players_and_malformed_requests_never_reach_the_repository(self):
        with self.assertRaises(PermissionDenied):
            self.service.create(PLAYER, BODY, KEY)
        with self.assertRaises(PermissionDenied):
            self.service.options(PLAYER)
        for body, key in (
            (BODY, "short"),
            ({**BODY, "start_at": "2027-01-09T09:00:00"}, KEY),
            ({**BODY, "start_at": None}, KEY),
            ({**BODY, "opponent": 5}, KEY),
        ):
            with self.assertRaises(InvalidArgument):
                self.service.create(OFFICER, body, key)
        self.repository.create.assert_not_called()

    def test_repository_errors_become_api_errors(self):
        for error, expected in (
            (ConflictError("taken"), Conflict),
            (ReusedRequestKey(), IdempotencyConflict),
            (ManualGamesUnavailable(), MobileApiError),
        ):
            self.repository.create.side_effect = error
            with self.assertRaises(expected) as caught:
                self.service.create(OFFICER, BODY, KEY)
            self.assertIs(type(caught.exception), expected)


if __name__ == "__main__":
    unittest.main()
