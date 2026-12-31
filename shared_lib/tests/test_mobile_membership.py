import unittest
from datetime import datetime, timedelta, timezone
from types import SimpleNamespace

from shared_module.mobile_api import (
    Conflict,
    InvalidArgument,
    MobileApiError,
    MobilePrincipal,
    PermissionDenied,
)
from shared_module.mobile_membership import (
    MembershipAdminService,
    MembershipMaintenanceUnavailable,
    parse_admin_member_ids,
)
from shared_module.portal_data.attendance_pause import AttendancePauseUnavailable
from shared_module.portal_data.domain import (
    AuthorizationError,
    ConflictError,
    ReviewMessage,
)
from shared_module.settings import local_timezone

NOW = datetime(2026, 12, 15, 4, tzinfo=timezone.utc)
ADMIN = MobilePrincipal("admin-session", 1, 11, "basic", "Admin", 1)
PLAYER = MobilePrincipal("player-session", 2, 12, "officer", "Officer", 1)


class FakeIdentity:
    def __init__(self):
        self.calls = []

    def resolve_principal_by_ids(self, identity_id, person_id):
        return SimpleNamespace(person_id=person_id)

    def web_role_for_principal(self, principal):
        return "admin" if principal.person_id == 1 else "basic"

    def admin_dashboard(self, actor):
        if actor != 1:
            raise AuthorizationError("administrator required")
        return {
            "people": (
                {
                    "person_id": 5,
                    "display_name": "小王",
                    "formal_name": None,
                    "status": "active",
                    "access_level": "basic",
                    "member_id": 50,
                    "member": {"name": "王示範"},
                    "attendance_paused": True,
                    "qualifications": (
                        {
                            "name": "team_player",
                            "status": "active",
                            "valid_from": None,
                            "valid_until": None,
                            "version": 1,
                        },
                    ),
                },
                {
                    "person_id": 6,
                    "display_name": "客座阿明",
                    "formal_name": None,
                    "status": "active",
                    "access_level": "basic",
                    "member_id": None,
                    "member": None,
                    "qualifications": (
                        {
                            "name": "guest_player",
                            "status": "active",
                            "valid_from": NOW + timedelta(days=3),
                            "valid_until": NOW + timedelta(days=30),
                            "version": 2,
                        },
                    ),
                },
                {
                    "person_id": 7,
                    "display_name": "離隊者",
                    "formal_name": None,
                    "status": "inactive",
                    "access_level": "basic",
                    "member_id": 70,
                    "member": {"name": "甲離隊"},
                    "qualifications": (),
                },
            ),
            "identities": (
                {
                    "identity_id": 90,
                    "provider": "line",
                    "nickname": "新申請",
                    "identity_status": "pending",
                    "ignored": False,
                    "last_activity_at": NOW,
                    "stale": False,
                },
                {
                    "identity_id": 91,
                    "provider": "line",
                    "nickname": "已忽略",
                    "identity_status": "pending",
                    "ignored": True,
                    "last_activity_at": NOW,
                    "stale": True,
                },
                {
                    "identity_id": 92,
                    "provider": "apple",
                    "nickname": "已連結",
                    "identity_status": "linked",
                    "ignored": False,
                    "last_activity_at": NOW,
                    "stale": False,
                },
            ),
        }

    def set_attendance_pause(self, *args):
        self.calls.append(("pause", args))
        if args[1] == 404:
            raise AttendancePauseUnavailable()

    def grant_qualification(self, *args, **kwargs):
        self.calls.append(("grant", args, kwargs))

    def revoke_qualification(self, *args):
        self.calls.append(("revoke", args))

    def approve_member(self, *args):
        self.calls.append(("approve_member", args))

    def approve_non_member(self, *args, **kwargs):
        self.calls.append(("approve_non_member", args, kwargs))


class FakeConversation(FakeIdentity):
    def __init__(self):
        super().__init__()
        self.messages = [
            ReviewMessage(1, "applicant", "嗨，我是假申請者", NOW),
            ReviewMessage(2, "admin", "已刪除", NOW, True),
        ]

    def review_messages(self, identity_id):
        self.calls.append(("read", identity_id))
        return list(self.messages)

    def post_review_message(self, identity_id, body, request_id, actor_person_id=None):
        self.calls.append(("post", identity_id, body, request_id, actor_person_id))
        if request_id.endswith("replayed-1"):
            raise ConflictError("message request already applied")
        if request_id.endswith("closed-01"):
            raise ConflictError("review thread is closed")
        self.messages.append(ReviewMessage(3, "admin", body.strip(), NOW))


class FakeGuests:
    def __init__(self):
        self.calls = []

    def mutate_guest_qualification(self, actor, person_id, action, **values):
        self.calls.append((actor, person_id, action, values))
        if values["expected_version"] == 99:
            raise ConflictError("guest qualification version conflict")
        return {"status": "active"}


class MembershipAdminServiceTest(unittest.TestCase):
    def setUp(self):
        self.identity = FakeIdentity()
        self.guests = FakeGuests()
        self.writes = True
        self.service = MembershipAdminService(
            self.identity,
            self.guests,
            identity_writes_enabled=lambda: self.writes,
            clock=lambda: NOW,
        )

    def test_only_administrators_get_access_and_reads(self):
        self.assertEqual(self.service.access(ADMIN), {"admin": True})
        # An officer is not an administrator.
        self.assertEqual(self.service.access(PLAYER), {"admin": False})
        with self.assertRaises(PermissionDenied):
            self.service.directory(PLAYER)
        with self.assertRaises(PermissionDenied):
            self.service.change_qualification(
                PLAYER,
                "person_5",
                {
                    "action": "grant",
                    "qualification": "staff",
                    "reason": "協助比賽",
                    "request_id": "r1",
                },
            )
        unavailable = MembershipAdminService(None, None)
        self.assertEqual(unavailable.access(ADMIN), {"admin": False})

    def test_directory_projects_people_states_and_pending_identities(self):
        result = self.service.directory(ADMIN)
        names = [person["name"] for person in result["people"]]
        # Active first, by name; Member name wins over the nickname.
        self.assertEqual(names, ["客座阿明", "王示範", "甲離隊"])
        guest = result["people"][0]["qualifications"][0]
        self.assertEqual(guest["state"], "scheduled")
        self.assertEqual(guest["version"], 2)
        self.assertTrue(guest["valid_from"].endswith("Z"))
        self.assertEqual(
            [item["identity_id"] for item in result["pending_identities"]],
            ["identity_90"],
        )
        self.assertEqual(
            result["member_targets"],
            [{"member_id": 50, "name": "王示範"}, {"member_id": 70, "name": "甲離隊"}],
        )
        self.assertTrue(result["identity_writes_enabled"])

    def test_administrators_pause_and_resume_attendance_reminders(self):
        people = self.service.directory(ADMIN)["people"]
        paused = {item["person_id"]: item["attendance_paused"] for item in people}
        self.assertEqual(
            paused, {"person_5": True, "person_6": False, "person_7": False}
        )
        change = self.service.change_attendance_pause
        self.assertEqual(
            change(ADMIN, "person_6", {"paused": True}),
            {"person_id": "person_6", "paused": True},
        )
        change(ADMIN, "person_6", {"paused": False})
        self.assertEqual(
            self.identity.calls, [("pause", (1, 6, True)), ("pause", (1, 6, False))]
        )
        with self.assertRaises(PermissionDenied):
            change(PLAYER, "person_6", {"paused": True})
        for body in ({}, {"paused": "true"}, {"paused": 1}):
            with self.assertRaises(InvalidArgument):
                change(ADMIN, "person_6", body)
        with self.assertRaisesRegex(MobileApiError, "unavailable"):
            change(ADMIN, "person_404", {"paused": True})

    def test_qualification_changes_are_limited_to_affiliate_and_staff(self):
        with self.assertRaises(InvalidArgument):
            self.service.change_qualification(
                ADMIN,
                "person_5",
                {
                    "action": "revoke",
                    "qualification": "team_player",
                    "reason": "離隊",
                    "request_id": "r1",
                },
            )
        self.service.change_qualification(
            ADMIN,
            "person_6",
            {
                "action": "grant",
                "qualification": "staff",
                "reason": "球季協助",
                "request_id": "r2",
                "valid_from": "2026-12-20",
                "valid_until": "2026-12-31",
            },
        )
        action, args, kwargs = self.identity.calls[-1]
        self.assertEqual((action, args[:3]), ("grant", (1, 6, "staff")))
        self.assertEqual(
            kwargs["valid_from"], datetime(2026, 12, 20, tzinfo=local_timezone)
        )
        # The end date includes that whole Taipei day.
        self.assertEqual(
            kwargs["valid_until"], datetime(2027, 1, 1, tzinfo=local_timezone)
        )
        with self.assertRaises(InvalidArgument):
            self.service.change_qualification(
                ADMIN,
                "person_06",
                {
                    "action": "revoke",
                    "qualification": "staff",
                    "reason": "結束",
                    "request_id": "r3",
                },
            )

    def test_guest_changes_use_versions_and_map_conflicts(self):
        self.service.change_guest(
            ADMIN,
            "person_6",
            {
                "action": "extend",
                "expected_version": 2,
                "reason": "延長一季",
                "request_id": "g1",
                "valid_until": "2027-06-30",
            },
        )
        actor, person_id, action, values = self.guests.calls[-1]
        self.assertEqual((actor, person_id, action), (1, 6, "extend"))
        self.assertIsNone(values["valid_from"])
        self.assertEqual(
            values["valid_until"], datetime(2027, 7, 1, tzinfo=local_timezone)
        )
        with self.assertRaises(Conflict):
            self.service.change_guest(
                ADMIN,
                "person_6",
                {
                    "action": "revoke",
                    "expected_version": 99,
                    "reason": "提早結束",
                    "request_id": "g2",
                },
            )
        with self.assertRaises(PermissionDenied):
            self.service.change_guest(
                PLAYER,
                "person_6",
                {
                    "action": "revoke",
                    "expected_version": 2,
                    "reason": "提早結束",
                    "request_id": "g3",
                },
            )

    def test_identity_approval_checks_targets_and_maintenance(self):
        body = {
            "kind": "member",
            "member_id": 50,
            "reason": "確認為隊員",
            "request_id": "a1",
        }
        self.service.approve_identity(ADMIN, "identity_90", body)
        self.assertEqual(
            self.identity.calls[-1], ("approve_member", (1, 90, 50, "確認為隊員", "a1"))
        )
        with self.assertRaises(InvalidArgument):
            self.service.approve_identity(
                ADMIN, "identity_90", {**body, "member_id": 999}
            )
        with self.assertRaises(InvalidArgument):
            self.service.approve_identity(
                ADMIN,
                "identity_90",
                {
                    "kind": "non_member",
                    "display_name": "新朋友",
                    "qualifications": ["team_player"],
                    "reason": "確認身分",
                    "request_id": "a2",
                },
            )
        self.service.approve_identity(
            ADMIN,
            "identity_90",
            {
                "kind": "non_member",
                "display_name": "新朋友",
                "qualifications": ["staff"],
                "reason": "確認身分",
                "request_id": "a3",
            },
        )
        self.assertEqual(self.identity.calls[-1][2]["qualifications"], ["staff"])
        self.writes = False
        with self.assertRaises(MembershipMaintenanceUnavailable):
            self.service.approve_identity(ADMIN, "identity_90", body)

    def test_admin_allowlist_parsing_matches_the_web(self):
        self.assertEqual(parse_admin_member_ids(" 3, 7,x,0,-1,"), frozenset({3, 7}))
        self.assertEqual(parse_admin_member_ids(None), frozenset())


class AdminReviewConversationTest(unittest.TestCase):
    def setUp(self):
        self.identity = FakeConversation()
        self.writes = True
        self.service = MembershipAdminService(
            self.identity, None, identity_writes_enabled=lambda: self.writes
        )

    def test_admins_read_the_conversation_and_redacted_bodies_stay_hidden(self):
        result = self.service.review_messages(ADMIN, "identity_41")
        self.assertEqual(result["identity_id"], "identity_41")
        self.assertEqual(
            [
                (m["id"], m["sender"], m["body"], m["redacted"])
                for m in result["messages"]
            ],
            [
                ("message_1", "applicant", "嗨，我是假申請者", False),
                ("message_2", "admin", "", True),
            ],
        )
        self.assertEqual(result["messages"][0]["created_at"], "2026-12-15T04:00:00Z")
        with self.assertRaises(PermissionDenied):
            self.service.review_messages(PLAYER, "identity_41")
        with self.assertRaises(InvalidArgument):
            self.service.review_messages(ADMIN, "identity_041")

    def test_reply_is_sent_as_the_admin_and_returns_the_conversation(self):
        result = self.service.reply_to_applicant(
            ADMIN,
            "identity_41",
            {"body": "歡迎！請問你是哪一屆的？", "request_id": "fake-req-01"},
        )
        self.assertIn(
            (
                "post",
                41,
                "歡迎！請問你是哪一屆的？",
                "mobile-admin-review-fake-req-01",
                1,
            ),
            self.identity.calls,
        )
        self.assertEqual(result["messages"][-1]["sender"], "admin")

    def test_replayed_reply_succeeds_and_other_conflicts_surface(self):
        result = self.service.reply_to_applicant(
            ADMIN, "identity_41", {"body": "再一次", "request_id": "replayed-1"}
        )
        self.assertEqual(len(result["messages"]), 2)
        with self.assertRaises(Conflict):
            self.service.reply_to_applicant(
                ADMIN, "identity_41", {"body": "關了", "request_id": "closed-01"}
            )

    def test_reply_needs_admin_maintenance_and_a_request_id(self):
        body = {"body": "嗨", "request_id": "fake-req-02"}
        with self.assertRaises(PermissionDenied):
            self.service.reply_to_applicant(PLAYER, "identity_41", body)
        with self.assertRaises(InvalidArgument):
            self.service.reply_to_applicant(
                ADMIN, "identity_41", {"body": "嗨", "request_id": "short"}
            )
        self.writes = False
        with self.assertRaises(MembershipMaintenanceUnavailable):
            self.service.reply_to_applicant(ADMIN, "identity_41", body)


if __name__ == "__main__":
    unittest.main()
