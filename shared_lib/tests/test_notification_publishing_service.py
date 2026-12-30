import unittest
from datetime import datetime, timezone

from shared_module.mobile_api import (
    IdempotencyConflict,
    InvalidArgument,
    MobilePrincipal,
    PermissionDenied,
)
from shared_module.mobile_notifications import (
    NotificationPublishingService,
    RejectingDeliveryAdapter,
)

NOW = datetime(2026, 8, 22, 12, tzinfo=timezone.utc)
OFFICER = MobilePrincipal("session", 23, 7, "officer", "Officer", 1)
BASIC = MobilePrincipal("basic-session", 24, 8, "basic", "Basic", 1)


class FakePublishingRepository:
    def __init__(self):
        self.recipients = [31, 29]
        self.commits = []
        self.registrations = []

    def expand_notification_recipients(self, audience, now):
        return list(self.recipients)

    def notification_game_exists(self, game_id):
        return game_id in {44, -9_223_372_036_854_775_808}

    def commit_notification_publish(self, **values):
        self.commits.append(values)
        return {
            "notification_id": 81,
            "recipient_count": len(values["recipient_ids"]),
            "deliveries": [
                {"channel": "in_app", "status": "succeeded", "retryable": False},
                {"channel": "push", "status": "pending", "retryable": True},
            ],
            "idempotent_replay": False,
        }

    def register_fake_device(self, **values):
        self.registrations.append(values)
        return {"registration_id": 5, "status": "active"}

    def revoke_fake_device(self, **values):
        self.registrations.append(values)
        return True

    def notification_recipient_directory(self, now, history_limit):
        self.directory_window = history_limit
        return {
            "history_games": 4,
            "players": [
                {"person_id": 5, "name": "乙", "replied": 1},
                {"person_id": 6, "name": "甲", "replied": 4},
                {"person_id": 7, "name": "丙", "replied": 1},
            ],
        }

    def record_push_permission(self, **values):
        self.registrations.append(values)
        return {"status": values["status"]}

    def push_permission_overview(self, now):
        later = datetime(2026, 8, 23, tzinfo=timezone.utc)
        return [
            {"person_id": 31, "display_name": "乙", "reports": []},
            {
                "person_id": 29,
                "display_name": "甲",
                "reports": [("denied", NOW), ("granted", later)],
            },
            {"person_id": 40, "display_name": "丙", "reports": [("denied", NOW)]},
            {
                "person_id": 42,
                "display_name": "戊",
                "reports": [("denied", later), ("granted", NOW)],
            },
            {
                "person_id": 41,
                "display_name": "丁",
                "reports": [("unsupported", NOW)],
            },
        ]


def draft():
    return {
        "type": "officer_team_broadcast",
        "title": "本週集合提醒",
        "body": "請於週六上午八點前抵達球場。",
        "audience": {"type": "team"},
        "destination": {"type": "notification"},
    }


class NotificationPublishingServiceTest(unittest.TestCase):
    def setUp(self):
        self.repository = FakePublishingRepository()
        self.service = NotificationPublishingService(self.repository, clock=lambda: NOW)

    def test_preview_is_server_expanded_bounded_and_deterministic(self):
        preview = self.service.preview(OFFICER, draft())
        self.assertEqual(preview["recipient_count"], 2)
        self.assertEqual(preview["confirmation_text"], "PUBLISH 2")
        self.assertEqual(len(preview["revision"]), 64)
        self.assertNotIn("recipient_ids", preview)

        self.repository.recipients.reverse()
        self.assertEqual(self.service.preview(OFFICER, draft()), preview)

    def test_confirm_revalidates_revision_and_commits_one_atomic_command(self):
        preview = self.service.preview(OFFICER, draft())
        result = self.service.confirm(
            OFFICER,
            draft(),
            preview_revision=preview["revision"],
            typed_confirmation=preview["confirmation_text"],
            idempotency_key="publish-command-0001",
        )
        self.assertEqual(result["notification_id"], "notification_81")
        self.assertEqual(result["deliveries"][1]["status"], "pending")
        committed = self.repository.commits[0]
        self.assertEqual(committed["recipient_ids"], (29, 31))
        self.assertEqual(committed["actor_person_id"], OFFICER.person_id)
        self.assertNotIn("provider", committed)

    def test_basic_stale_preview_and_wrong_confirmation_fail_before_commit(self):
        preview = self.service.preview(OFFICER, draft())
        attempts = (
            lambda: self.service.preview(BASIC, draft()),
            lambda: self.service.confirm(
                OFFICER,
                draft(),
                preview_revision="0" * 64,
                typed_confirmation=preview["confirmation_text"],
                idempotency_key="publish-command-0001",
            ),
            lambda: self.service.confirm(
                OFFICER,
                draft(),
                preview_revision=preview["revision"],
                typed_confirmation="PUBLISH",
                idempotency_key="publish-command-0001",
            ),
        )
        for attempt in attempts:
            with self.assertRaises(
                (PermissionDenied, IdempotencyConflict, InvalidArgument)
            ):
                attempt()
        self.assertEqual(self.repository.commits, [])

    def test_personal_game_and_team_types_are_not_interchangeable(self):
        invalid = draft()
        invalid["type"] = "officer_personal"
        with self.assertRaises(InvalidArgument):
            self.service.preview(OFFICER, invalid)

    def test_game_identifiers_are_canonical_signed_bigints(self):
        minimum = draft()
        minimum["type"] = "officer_game_broadcast"
        minimum["audience"] = {
            "type": "game",
            "game_id": "game_-9223372036854775808",
        }
        minimum["destination"] = {
            "type": "game",
            "game_id": "game_-9223372036854775808",
        }
        self.assertEqual(self.service.preview(OFFICER, minimum)["recipient_count"], 2)
        for malformed in (
            "game_01",
            "game_-9223372036854775809",
            "game_9223372036854775808",
        ):
            invalid = {
                **minimum,
                "audience": {"type": "game", "game_id": malformed},
                "destination": {"type": "game", "game_id": malformed},
            }
            with self.assertRaises(InvalidArgument):
                self.service.preview(OFFICER, invalid)

    def test_device_lifecycle_accepts_only_explicit_fake_provider_tokens(self):
        active = self.service.register_device(
            OFFICER,
            installation_id="fictional-installation-001",
            platform="android",
            provider="fake",
            token="fake-device-token-obvious-test-only-0001",
        )
        self.assertEqual(active, {"registration_id": "device_5", "status": "active"})
        self.assertNotIn("token", self.repository.registrations[0])
        self.assertEqual(self.repository.registrations[0]["session_id"], "session")
        self.assertNotEqual(
            self.repository.registrations[0]["installation_id_hash"],
            "fictional-installation-001",
        )
        revoked = self.service.revoke_device(
            OFFICER, installation_id="fictional-installation-001"
        )
        self.assertEqual(revoked, {"status": "revoked", "changed": True})
        self.assertEqual(self.repository.registrations[1]["session_id"], "session")
        with self.assertRaises(InvalidArgument):
            self.service.register_device(
                OFFICER,
                installation_id="fictional-installation-001",
                platform="android",
                provider="fcm",
                token="real-looking-token",
            )

    def test_rejecting_adapter_returns_bounded_retryable_failure(self):
        result = RejectingDeliveryAdapter().deliver({"private": "payload"})
        self.assertEqual(
            result,
            {
                "status": "failed",
                "error_code": "provider_not_configured",
                "retryable": True,
            },
        )


if __name__ == "__main__":
    unittest.main()


class PushPermissionTrackingTest(unittest.TestCase):
    def setUp(self):
        self.repository = FakePublishingRepository()
        self.service = NotificationPublishingService(self.repository, clock=lambda: NOW)

    def test_report_stores_only_a_hash_of_the_installation(self):
        result = self.service.report_push_permission(
            BASIC,
            installation_id="fictional-installation-0001",
            platform="ios",
            status="denied",
        )
        self.assertEqual(result, {"status": "denied"})
        stored = self.repository.registrations[-1]
        self.assertEqual(stored["person_id"], BASIC.person_id)
        self.assertEqual(stored["session_id"], BASIC.session_id)
        self.assertNotIn("fictional-installation", stored["installation_id_hash"])
        self.assertEqual(len(stored["installation_id_hash"]), 64)
        self.assertEqual(stored["now"], NOW)

    def test_malformed_reports_are_rejected(self):
        for installation_id, platform, status in (
            ("short", "ios", "granted"),
            ("fictional-installation-0001", "web", "granted"),
            ("fictional-installation-0001", "ios", "maybe"),
            ("fictional-installation-0001", "ios", "unreported"),
            (None, "ios", "granted"),
        ):
            with self.subTest(platform=platform, status=status):
                with self.assertRaises(InvalidArgument):
                    self.service.report_push_permission(
                        BASIC,
                        installation_id=installation_id,
                        platform=platform,
                        status=status,
                    )
        self.assertEqual(self.repository.registrations, [])

    def test_overview_needs_the_publishing_capability(self):
        with self.assertRaises(PermissionDenied):
            self.service.push_permission_overview(BASIC)

    def test_overview_follows_each_players_latest_phone(self):
        overview = self.service.push_permission_overview(OFFICER)
        self.assertEqual(
            [
                (player["display_name"], player["status"])
                for player in overview["players"]
            ],
            [
                ("丙", "denied"),
                ("戊", "denied"),
                ("乙", "unreported"),
                ("丁", "unsupported"),
                ("甲", "granted"),
            ],
        )
        self.assertEqual(
            overview["counts"],
            {
                "denied": 2,
                "not_determined": 0,
                "unreported": 1,
                "unsupported": 1,
                "granted": 1,
            },
        )
        self.assertEqual(overview["players"][2]["last_reported_at"], None)
        self.assertIsNone(overview["app_first"])

    def test_overview_counts_who_chose_the_app(self):
        asked = []

        class Preferences:
            def app_first_summary(self, person_ids, now):
                asked.extend(person_ids)
                return {"chosen": 2, "reachable": 1}

        self.service.preferences = Preferences()
        overview = self.service.push_permission_overview(OFFICER)
        self.assertEqual(overview["app_first"], {"chosen": 2, "reachable": 1})
        self.assertEqual(len(asked), len(overview["players"]))
        self.assertEqual(
            overview["players"][4]["last_reported_at"], "2026-08-23T00:00:00+00:00"
        )
        self.assertEqual(overview["players"][0]["person_id"], "person_40")


class RecipientDirectoryTest(unittest.TestCase):
    def setUp(self):
        self.repository = FakePublishingRepository()
        self.service = NotificationPublishingService(self.repository, clock=lambda: NOW)

    def test_directory_needs_the_publishing_capability(self):
        with self.assertRaises(PermissionDenied):
            self.service.recipient_directory(BASIC)

    def test_directory_sorts_by_reply_rate_then_name(self):
        directory = self.service.recipient_directory(OFFICER)
        self.assertEqual(self.repository.directory_window, 12)
        self.assertEqual(directory["history_games"], 4)
        self.assertEqual(
            [
                (p["display_name"], p["response_rate"], p["person_id"])
                for p in directory["players"]
            ],
            [("甲", 100, "person_6"), ("丙", 25, "person_7"), ("乙", 25, "person_5")],
        )
