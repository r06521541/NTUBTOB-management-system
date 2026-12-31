import unittest
from datetime import datetime, timezone

from shared_module.mobile_api import (
    Conflict,
    InvalidArgument,
    MobilePrincipal,
    PermissionDenied,
)
from shared_module.mobile_events import EventManagementService
from shared_module.portal_data.domain import (
    AuthorizationError,
    ConflictError,
    ValidationError,
)

OFFICER = MobilePrincipal("officer-session", 7, 17, "officer", "Officer", 1)
BASIC = MobilePrincipal("basic-session", 8, 18, "basic", "Player", 1)
START = datetime(2026, 12, 25, 3, 0, tzinfo=timezone.utc)


def _event(event_id=4, status="draft", activities=()):
    return {
        "id": event_id,
        "title": "Fictional year-end dinner",
        "event_type": "meal",
        "status": status,
        "start_at": START,
        "end_at": None,
        "published_at": None,
        "version": 2,
        "created_by_person_id": 7,
        "eligibility": ("team_player", "affiliate"),
        "activities": tuple(activities),
    }


class FakeEvents:
    def __init__(self):
        self.calls = []
        self.error = None
        self.events = {4: _event()}
        self.cancelled_games = ()

    def _record(self, name, *args, **kwargs):
        self.calls.append((name, args, kwargs))
        if self.error is not None:
            raise self.error

    def managed_events(self, actor):
        self._record("managed_events", actor)
        return tuple(self.events.values())

    def managed_event(self, actor, event_id):
        self._record("managed_event", actor, event_id)
        if event_id not in self.events:
            raise ConflictError("event not found")
        return self.events[event_id]

    def create_event(self, actor, title, event_type, start_at, eligibility, end_at):
        self._record(
            "create_event", actor, title, event_type, start_at, eligibility, end_at
        )
        return 4

    def update_event(self, *args):
        self._record("update_event", *args)

    def add_game_activity(self, *args):
        self._record("add_game_activity", *args)

    def publish_event(self, *args):
        self._record("publish_event", *args)

    def delete_draft_event(self, *args):
        self._record("delete_draft_event", *args)

    def cancel_event(self, *args):
        self._record("cancel_event", *args)
        return {**self.events[4], "cancelled_games": self.cancelled_games}

    def add_activity(self, *args):
        self._record("add_activity", *args)
        return 9

    def update_activity(self, *args):
        self._record("update_activity", *args)

    def delete_activity(self, *args, **kwargs):
        self._record("delete_activity", *args, **kwargs)

    def move_activity(self, *args, **kwargs):
        self._record("move_activity", *args, **kwargs)

    def preview_event_notification(self, actor, event_id):
        self._record("preview_event_notification", actor, event_id)
        return {
            "event_id": event_id,
            "event_version": 3,
            "notification_type": "event_published",
            "recipient_count": 12,
            "revision": "a" * 64,
            "confirmation_text": "NOTIFY 12",
        }

    def confirm_event_notification(self, actor, event_id, **values):
        self._record("confirm_event_notification", actor, event_id, **values)
        return {"notification_id": 30, "recipient_count": 12, "replayed": False}


class EventManagementServiceTest(unittest.TestCase):
    def setUp(self):
        self.events = FakeEvents()
        self.service = EventManagementService(self.events)

    def test_basic_people_are_refused_before_the_repository(self):
        with self.assertRaises(PermissionDenied):
            self.service.list(BASIC)
        self.assertEqual(self.events.calls, [])

    def test_repository_authority_errors_map_to_api_errors(self):
        for error, expected in (
            (AuthorizationError("event manager required"), PermissionDenied),
            (ValidationError("event title is invalid"), InvalidArgument),
            (ConflictError("editable event required"), Conflict),
        ):
            self.events.error = error
            with self.assertRaises(expected):
                self.service.list(OFFICER)

    def test_projection_uses_public_keys_and_utc_times(self):
        self.events.events[4] = _event(
            activities=[
                {
                    "id": 12,
                    "event_id": 4,
                    "title": "Second",
                    "activity_type": "transport",
                    "position": 2,
                    "start_at": START,
                    "end_at": None,
                    "game_id": None,
                },
                {
                    "id": 11,
                    "event_id": 4,
                    "title": "First",
                    "activity_type": "meal",
                    "position": 1,
                    "start_at": START,
                    "end_at": START,
                    "game_id": None,
                },
            ]
        )
        event = self.service.get(OFFICER, "event_4")["event"]
        self.assertEqual(event["event_id"], "event_4")
        self.assertEqual(event["start_at"], "2026-12-25T03:00:00Z")
        self.assertEqual(event["eligibility"], ["affiliate", "team_player"])
        self.assertEqual(
            [item["activity_id"] for item in event["activities"]],
            ["activity_11", "activity_12"],
        )
        self.assertNotIn("created_by_person_id", event)

    def test_create_parses_offset_times_and_returns_the_draft(self):
        result = self.service.create(
            OFFICER,
            {
                "title": "Fictional year-end dinner",
                "event_type": "meal",
                "start_at": "2026-12-25T11:00:00+08:00",
                "eligibility": ["team_player"],
            },
        )
        name, args, _ = self.events.calls[0]
        self.assertEqual(name, "create_event")
        self.assertEqual(args[0], 7)
        self.assertEqual(args[3], START)
        self.assertIsNone(args[5])
        self.assertEqual(result["event"]["event_id"], "event_4")

    def test_times_without_offset_and_bad_keys_are_rejected(self):
        body = {
            "title": "x",
            "event_type": "meal",
            "start_at": "2026-12-25T11:00:00",
            "eligibility": ["team_player"],
        }
        with self.assertRaises(InvalidArgument):
            self.service.create(OFFICER, body)
        with self.assertRaises(InvalidArgument):
            self.service.create(
                OFFICER, {**body, "start_at": START.isoformat(), "eligibility": []}
            )
        with self.assertRaises(InvalidArgument):
            self.service.get(OFFICER, "event_04")
        with self.assertRaises(InvalidArgument):
            self.service.publish(OFFICER, "4", {"request_id": "r"})
        self.assertEqual(self.events.calls, [])

    def test_update_passes_version_and_request_id(self):
        self.service.update(
            OFFICER,
            "event_4",
            {
                "title": "Renamed",
                "event_type": "social",
                "start_at": "2026-12-25T03:00:00Z",
                "end_at": None,
                "eligibility": ["team_player"],
                "expected_version": 2,
                "request_id": "edit-0001",
            },
        )
        name, args, _ = self.events.calls[0]
        self.assertEqual(name, "update_event")
        self.assertEqual(args[1], 4)
        self.assertEqual(args[-2:], (2, "edit-0001"))
        with self.assertRaises(InvalidArgument):
            self.service.update(
                OFFICER,
                "event_4",
                {
                    "title": "Renamed",
                    "event_type": "social",
                    "start_at": "2026-12-25T03:00:00Z",
                    "eligibility": ["team_player"],
                    "expected_version": True,
                    "request_id": "edit-0002",
                },
            )

    def test_publish_and_cancel_return_the_event(self):
        published = self.service.publish(OFFICER, "event_4", {"request_id": "p-1"})
        cancelled = self.service.cancel(OFFICER, "event_4", {"request_id": "c-1"})
        self.assertEqual(published["event"]["event_id"], "event_4")
        self.assertEqual(cancelled["event"]["event_id"], "event_4")
        self.assertEqual(self.events.calls[0], ("publish_event", (7, 4, "p-1"), {}))
        self.assertEqual(self.events.calls[2], ("cancel_event", (7, 4, "c-1", ()), {}))

    def test_cancel_takes_named_friendlies_along_and_tells_officers(self):
        notices = []
        service = EventManagementService(self.events, notify_officers=notices.append)
        body = {"request_id": "c-1", "cancel_game_ids": ["game_9", "game_8"]}
        self.events.cancelled_games = (
            {"start_at": START, "home_team": "臺大", "away_team": "Example"},
        )
        service.cancel(OFFICER, "event_4", body)
        self.assertEqual(
            self.events.calls[0], ("cancel_event", (7, 4, "c-1", (8, 9)), {})
        )
        self.assertEqual(
            notices,
            [
                "【比賽取消】Officer取消了 12/25（五）11:00 vs Example，"
                "已發過邀請的話會自動通知隊員。"
            ],
        )
        self.events.cancelled_games = ()
        service.cancel(OFFICER, "event_4", body)
        self.assertEqual(len(notices), 1)

    def test_a_failed_officer_notice_does_not_fail_the_cancellation(self):
        def broken(_message):
            raise RuntimeError("offline")

        self.events.cancelled_games = (
            {"start_at": START, "home_team": "臺大", "away_team": "Example"},
        )
        service = EventManagementService(self.events, notify_officers=broken)
        with self.assertLogs(level="WARNING"):
            result = service.cancel(OFFICER, "event_4", {"request_id": "c-1"})
        self.assertEqual(result["event"]["event_id"], "event_4")

    def test_only_managers_delete_drafts(self):
        self.assertIsNone(self.service.delete_draft(OFFICER, "event_4"))
        self.assertEqual(self.events.calls, [("delete_draft_event", (7, 4), {})])
        with self.assertRaises(PermissionDenied):
            self.service.delete_draft(BASIC, "event_4")
        self.events.error = ConflictError("only a draft event can be deleted")
        with self.assertRaises(Conflict):
            self.service.delete_draft(OFFICER, "event_4")

    def test_cancel_rejects_malformed_game_ids(self):
        for value in ("game_9", ["9"], [9], ["game_9"] * 21, None):
            with self.subTest(value=value), self.assertRaises(InvalidArgument):
                self.service.cancel(
                    OFFICER,
                    "event_4",
                    {"request_id": "c-1", "cancel_game_ids": value},
                )
        self.assertEqual(self.events.calls, [])

    def test_activity_changes(self):
        self.service.add_activity(
            OFFICER,
            "event_4",
            {
                "title": "Dinner",
                "activity_type": "meal",
                "start_at": "2026-12-25T11:00:00+08:00",
                "end_at": "2026-12-25T13:00:00+08:00",
                "request_id": "a-1",
            },
        )
        self.service.change_activity(
            OFFICER, "event_4", "activity_9", {"action": "up", "request_id": "m-1"}
        )
        self.service.change_activity(
            OFFICER, "event_4", "activity_9", {"action": "delete", "request_id": "d-1"}
        )
        names = [call[0] for call in self.events.calls if call[0] != "managed_event"]
        self.assertEqual(names, ["add_activity", "move_activity", "delete_activity"])
        self.assertEqual(
            self.events.calls[2],
            ("move_activity", (7, 4, 9, "up"), {"request_id": "m-1"}),
        )
        with self.assertRaises(InvalidArgument):
            self.service.change_activity(
                OFFICER,
                "event_4",
                "activity_9",
                {"action": "sideways", "request_id": "x"},
            )

    def test_a_game_is_added_by_id_and_shown_as_a_link(self):
        self.events.events[4] = _event(
            activities=(
                {
                    "id": 9,
                    "title": "比賽 vs Example",
                    "activity_type": "game",
                    "position": 1,
                    "start_at": START,
                    "end_at": None,
                    "game_id": 31,
                },
            )
        )
        result = self.service.add_game(
            OFFICER, "event_4", {"game_id": "game_31", "request_id": "g-1"}
        )
        self.assertEqual(
            self.events.calls[0], ("add_game_activity", (7, 4, 31, "g-1"), {})
        )
        self.assertEqual(result["event"]["activities"][0]["linked_game_id"], "game_31")
        for game_id in (None, 31, "31", "game_0", "event_31"):
            with self.assertRaises(InvalidArgument):
                self.service.add_game(
                    OFFICER, "event_4", {"game_id": game_id, "request_id": "g-2"}
                )
        with self.assertRaises(PermissionDenied):
            self.service.add_game(
                BASIC, "event_4", {"game_id": "game_31", "request_id": "g-3"}
            )

    def test_notification_preview_and_confirm(self):
        preview = self.service.preview_notification(OFFICER, "event_4")
        self.assertEqual(
            preview,
            {
                "notification_type": "event_published",
                "recipient_count": 12,
                "revision": "a" * 64,
                "confirmation_text": "NOTIFY 12",
            },
        )
        result = self.service.confirm_notification(
            OFFICER,
            "event_4",
            {
                "notification_type": "event_published",
                "preview_revision": "a" * 64,
                "typed_confirmation": "NOTIFY 12",
                "request_id": "n-1",
            },
        )
        self.assertEqual(result, {"recipient_count": 12, "replayed": False})
        self.assertEqual(
            self.events.calls[-1],
            (
                "confirm_event_notification",
                (7, 4),
                {
                    "notification_type": "event_published",
                    "preview_revision": "a" * 64,
                    "typed_confirmation": "NOTIFY 12",
                    "request_id": "n-1",
                },
            ),
        )


if __name__ == "__main__":
    unittest.main()
