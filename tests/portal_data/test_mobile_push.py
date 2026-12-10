import os
import unittest
from datetime import datetime, timedelta, timezone
from uuid import uuid4

import requests
from alembic import command
from alembic.config import Config
from cryptography.fernet import Fernet
from sqlalchemy import create_engine, select, text
from sqlalchemy.orm import Session

from shared_lib.shared_module.mobile_api import InvalidArgument, MobilePrincipal
from shared_lib.shared_module.mobile_notifications import NotificationPublishingService
from shared_lib.shared_module.mobile_push import (
    FcmSender,
    PushConfigurationError,
    PushDispatcher,
    PushOutcome,
    PushTokenCipher,
)
from shared_lib.shared_module.portal_data.local_database import (
    require_local_database_url,
)
from shared_lib.shared_module.portal_data.mobile_repository import MobileRepository
from shared_lib.shared_module.portal_data.models import (
    AuthIdentityRecord,
    MobileDeviceRegistrationRecord,
    MobileNotificationDeliveryRecord,
    MobileNotificationRecipientRecord,
    MobileNotificationRecord,
    MobilePushAttemptRecord,
    MobileSessionRecord,
    PersonRecord,
)

DATABASE_URL = os.environ.get("PORTAL_DATA_TEST_DATABASE_URL") or os.environ.get(
    "PORTAL_DATA_DATABASE_URL"
)
PUSH_REVISION = "0014_mobile_push_fcm"
NOW = datetime(2037, 1, 2, 3, 4, tzinfo=timezone.utc)
PRINCIPAL = MobilePrincipal("session", 23, 7, "basic", "Basic", 1)
FAKE_TOKEN = "fictional-fcm-token-" + "x" * 40


def cipher() -> PushTokenCipher:
    return PushTokenCipher(Fernet.generate_key().decode("ascii"))


class FakeResponse:
    def __init__(self, status_code, payload=None):
        self.status_code, self._payload = status_code, payload

    def json(self):
        if self._payload is None:
            raise ValueError("no body")
        return self._payload


class FakeSession:
    def __init__(self, response=None, error=None):
        self.response, self.error, self.calls = response, error, []

    def post(self, url, json, timeout):
        self.calls.append({"url": url, "json": json, "timeout": timeout})
        if self.error:
            raise self.error
        return self.response


def fcm_error(status, code):
    return {
        "error": {
            "status": status,
            "details": [
                {
                    "@type": "type.googleapis.com/google.firebase.fcm.v1.FcmError",
                    "errorCode": code,
                }
            ],
        }
    }


class PushTokenCipherTest(unittest.TestCase):
    def test_round_trip_and_ciphertext_hides_token(self):
        box = cipher()
        ciphertext = box.encrypt(FAKE_TOKEN)
        self.assertNotIn(FAKE_TOKEN, ciphertext)
        self.assertEqual(box.decrypt(ciphertext), FAKE_TOKEN)

    def test_invalid_key_and_foreign_ciphertext_fail_safely(self):
        with self.assertRaises(PushConfigurationError):
            PushTokenCipher("not-a-key")
        with self.assertRaises(PushConfigurationError):
            cipher().decrypt(cipher().encrypt(FAKE_TOKEN))


class FcmSenderTest(unittest.TestCase):
    def send(self, session):
        return FcmSender("fictional-project", session).send(
            FAKE_TOKEN, "集合提醒", "週六八點", {"notification_id": "notification_9"}
        )

    def test_success_posts_v1_message_with_timeout(self):
        session = FakeSession(FakeResponse(200, {"name": "projects/x/messages/1"}))
        self.assertEqual(self.send(session), PushOutcome("sent"))
        call = session.calls[0]
        self.assertEqual(
            call["url"],
            "https://fcm.googleapis.com/v1/projects/fictional-project/messages:send",
        )
        self.assertEqual(call["json"]["message"]["token"], FAKE_TOKEN)
        self.assertEqual(call["json"]["message"]["notification"]["title"], "集合提醒")
        self.assertGreater(call["timeout"], 0)

    def test_unregistered_token_revokes_device_without_retry(self):
        outcome = self.send(
            FakeSession(FakeResponse(404, fcm_error("NOT_FOUND", "UNREGISTERED")))
        )
        self.assertEqual(
            outcome, PushOutcome("failed", "unregistered", revoke_device=True)
        )

    def test_transient_errors_are_retryable_and_never_echo_the_token(self):
        cases = (
            FakeSession(FakeResponse(503, fcm_error("UNAVAILABLE", "UNAVAILABLE"))),
            FakeSession(FakeResponse(429, None)),
            FakeSession(error=requests.ConnectionError(FAKE_TOKEN)),
        )
        for session in cases:
            with self.subTest(session=session):
                outcome = self.send(session)
                self.assertEqual(outcome.status, "failed")
                self.assertTrue(outcome.retryable)
                self.assertFalse(outcome.revoke_device)
                self.assertNotIn(FAKE_TOKEN, outcome.error_code)

    def test_invalid_argument_is_a_permanent_failure(self):
        outcome = self.send(
            FakeSession(
                FakeResponse(400, fcm_error("INVALID_ARGUMENT", "INVALID_ARGUMENT"))
            )
        )
        self.assertEqual(outcome, PushOutcome("failed", "invalid_argument"))

    def test_missing_project_is_a_configuration_error(self):
        with self.assertRaises(PushConfigurationError):
            FcmSender("", FakeSession())


class FakeOutboxRepository:
    def __init__(self, box, targets, *, expired=False):
        self.box, self.targets, self.expired = box, targets, expired
        self.attempts, self.finished = [], []

    def pending_push_deliveries(self, *, limit):
        return [41][:limit]

    def push_job(self, delivery_id, *, now):
        return {
            "notification_id": 9,
            "title": "集合提醒",
            "body": "週六八點",
            "expired": self.expired,
            "targets": [] if self.expired else self.targets,
        }

    def record_push_attempt(self, **values):
        self.attempts.append(values)

    def finish_push_delivery(self, **values):
        self.finished.append(values)


class ScriptedSender:
    def __init__(self, outcomes):
        self.outcomes, self.tokens = list(outcomes), []

    def send(self, token, title, body, data):
        self.tokens.append(token)
        return self.outcomes.pop(0)


class PushDispatcherTest(unittest.TestCase):
    def test_drain_sends_each_device_and_reports_retryable_failures(self):
        box = cipher()
        repository = FakeOutboxRepository(
            box,
            [
                {
                    "device_registration_id": 1,
                    "token_ciphertext": box.encrypt("t1" * 20),
                },
                {
                    "device_registration_id": 2,
                    "token_ciphertext": box.encrypt("t2" * 20),
                },
                {
                    "device_registration_id": 3,
                    "token_ciphertext": box.encrypt("t3" * 20),
                },
            ],
        )
        sender = ScriptedSender(
            [
                PushOutcome("sent"),
                PushOutcome("failed", "unavailable", retryable=True),
                PushOutcome("failed", "unregistered", revoke_device=True),
            ]
        )
        summary = PushDispatcher(repository, sender, box, clock=lambda: NOW).drain()
        self.assertEqual(
            summary, {"deliveries": 1, "sent": 1, "failed": 2, "revoked": 1}
        )
        self.assertEqual(sender.tokens, ["t1" * 20, "t2" * 20, "t3" * 20])
        self.assertEqual(
            [attempt["device_registration_id"] for attempt in repository.attempts],
            [1, 2, 3],
        )
        self.assertEqual(repository.finished[0]["retryable_failures"], 1)
        self.assertFalse(repository.finished[0]["expired"])

    def test_unreadable_token_revokes_device_without_calling_provider(self):
        box = cipher()
        repository = FakeOutboxRepository(
            box,
            [{"device_registration_id": 1, "token_ciphertext": cipher().encrypt("x")}],
        )
        sender = ScriptedSender([])
        PushDispatcher(repository, sender, box, clock=lambda: NOW).drain()
        self.assertEqual(sender.tokens, [])
        self.assertTrue(repository.attempts[0]["outcome"].revoke_device)

    def test_expired_notification_is_closed_without_sending(self):
        box = cipher()
        repository = FakeOutboxRepository(box, [], expired=True)
        sender = ScriptedSender([])
        PushDispatcher(repository, sender, box, clock=lambda: NOW).drain()
        self.assertEqual(sender.tokens, [])
        self.assertTrue(repository.finished[0]["expired"])


class FakeRegistrationRepository:
    def __init__(self):
        self.fcm = []

    def register_fcm_device(self, **values):
        self.fcm.append(values)
        return {"registration_id": 6, "status": "active"}


class FcmRegistrationTest(unittest.TestCase):
    def setUp(self):
        self.box = cipher()
        self.repository = FakeRegistrationRepository()
        self.service = NotificationPublishingService(
            self.repository, clock=lambda: NOW, push_cipher=self.box
        )

    def test_fcm_token_is_stored_encrypted_and_hashed(self):
        result = self.service.register_device(
            PRINCIPAL,
            installation_id="fictional-installation-001",
            platform="ios",
            provider="fcm",
            token=FAKE_TOKEN,
        )
        self.assertEqual(result, {"registration_id": "device_6", "status": "active"})
        stored = self.repository.fcm[0]
        self.assertNotIn("token", stored)
        self.assertNotEqual(stored["token_hash"], FAKE_TOKEN)
        self.assertEqual(self.box.decrypt(stored["token_ciphertext"]), FAKE_TOKEN)

    def test_malformed_fcm_registration_is_rejected(self):
        for token in ("short", "has space " + "x" * 40, "x" * 5000):
            with self.subTest(token=token[:12]), self.assertRaises(InvalidArgument):
                self.service.register_device(
                    PRINCIPAL,
                    installation_id="fictional-installation-001",
                    platform="ios",
                    provider="fcm",
                    token=token,
                )
        self.assertEqual(self.repository.fcm, [])


@unittest.skipUnless(DATABASE_URL, "PostgreSQL push tests need a local test DB")
class MobilePushPostgresTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.engine = create_engine(require_local_database_url(DATABASE_URL))
        command.upgrade(Config("alembic.ini"), PUSH_REVISION)

    @classmethod
    def tearDownClass(cls):
        cls.engine.dispose()

    def setUp(self):
        self.box = cipher()
        self.repository = MobileRepository(self.engine)
        self.people, self.notifications = [], []
        self.devices = [self._device("ios"), self._device("android")]

    def tearDown(self):
        with self.engine.begin() as connection:
            for notification_id in self.notifications:
                for statement in (
                    "DELETE FROM ntubtob.mobile_push_attempts WHERE delivery_id IN "
                    "(SELECT id FROM ntubtob.mobile_notification_deliveries "
                    "WHERE notification_id=:id)",
                    "DELETE FROM ntubtob.mobile_notification_deliveries "
                    "WHERE notification_id=:id",
                    "DELETE FROM ntubtob.mobile_notification_recipients "
                    "WHERE notification_id=:id",
                    "DELETE FROM ntubtob.mobile_notifications WHERE id=:id",
                ):
                    connection.execute(text(statement), {"id": notification_id})
            for person_id in self.people:
                for table in (
                    "mobile_device_registrations",
                    "mobile_sessions",
                    "auth_identities",
                ):
                    connection.execute(
                        text(f"DELETE FROM ntubtob.{table} WHERE person_id=:id"),
                        {"id": person_id},
                    )
                connection.execute(
                    text("DELETE FROM ntubtob.people WHERE id=:id"), {"id": person_id}
                )

    def _device(self, platform):
        with Session(self.engine) as session, session.begin():
            person = PersonRecord(
                display_name="Fictional push tester",
                portal_access_level="basic",
                portal_status="active",
                version=1,
                created_at=NOW,
                updated_at=NOW,
            )
            session.add(person)
            session.flush()
            identity = AuthIdentityRecord(
                provider="line",
                provider_subject="fake-push-" + str(uuid4()),
                person_id=person.id,
                status="linked",
                created_at=NOW,
                updated_at=NOW,
            )
            session.add(identity)
            session.flush()
            installation_hash = uuid4().hex * 2
            mobile_session = MobileSessionRecord(
                id=str(uuid4()),
                auth_identity_id=identity.id,
                person_id=person.id,
                installation_id_hash=installation_hash,
                platform=platform,
                status="active",
                access_epoch=1,
                refresh_family_expires_at=NOW + timedelta(days=1),
                created_at=NOW,
                updated_at=NOW,
            )
            session.add(mobile_session)
            person_id, session_id = person.id, mobile_session.id
        self.people.append(person_id)
        token = f"fictional-fcm-token-{uuid4().hex}"
        result = self.repository.register_fcm_device(
            person_id=person_id,
            session_id=session_id,
            installation_id_hash=installation_hash,
            platform=platform,
            token_hash=uuid4().hex * 2,
            token_ciphertext=self.box.encrypt(token),
            now=NOW,
        )
        return {"id": result["registration_id"], "person_id": person_id, "token": token}

    def _notification(self, *, visible_until=None):
        with Session(self.engine) as session, session.begin():
            notification = MobileNotificationRecord(
                notification_type="officer_team_broadcast",
                title="集合提醒",
                body="週六八點",
                destination_type="notification",
                created_at=NOW,
                visible_until=visible_until or NOW + timedelta(days=90),
            )
            session.add(notification)
            session.flush()
            for device in self.devices:
                session.add(
                    MobileNotificationRecipientRecord(
                        notification_id=notification.id,
                        person_id=device["person_id"],
                        created_at=NOW,
                    )
                )
            delivery = MobileNotificationDeliveryRecord(
                notification_id=notification.id,
                channel="push",
                status="pending",
                attempt_count=0,
                retryable=True,
                created_at=NOW,
                updated_at=NOW,
            )
            session.add(delivery)
            session.flush()
            self.notifications.append(notification.id)
            return delivery.id

    def _drain(self, outcomes):
        sender = ScriptedSender(outcomes)
        summary = PushDispatcher(
            self.repository, sender, self.box, clock=lambda: NOW
        ).drain()
        return sender, summary

    def _delivery(self, delivery_id):
        with Session(self.engine) as session:
            return session.get(MobileNotificationDeliveryRecord, delivery_id)

    def test_tokens_are_stored_encrypted(self):
        with Session(self.engine) as session:
            stored = session.scalar(
                select(MobileDeviceRegistrationRecord.token_ciphertext).where(
                    MobileDeviceRegistrationRecord.id == self.devices[0]["id"]
                )
            )
        self.assertNotIn(self.devices[0]["token"], stored)
        self.assertEqual(self.box.decrypt(stored), self.devices[0]["token"])

    def test_retry_only_resends_to_devices_that_did_not_receive_it(self):
        delivery_id = self._notification()
        sender, _ = self._drain(
            [PushOutcome("sent"), PushOutcome("failed", "unavailable", retryable=True)]
        )
        self.assertEqual(sender.tokens, [d["token"] for d in self.devices])
        first = self._delivery(delivery_id)
        self.assertEqual((first.status, first.retryable), ("failed", True))

        sender, _ = self._drain([PushOutcome("sent")])
        self.assertEqual(sender.tokens, [self.devices[1]["token"]])
        done = self._delivery(delivery_id)
        self.assertEqual(
            (done.status, done.retryable, done.attempt_count), ("succeeded", False, 2)
        )
        with Session(self.engine) as session:
            statuses = session.scalars(
                select(MobilePushAttemptRecord.status).where(
                    MobilePushAttemptRecord.delivery_id == delivery_id
                )
            ).all()
        self.assertEqual(sorted(statuses), ["sent", "sent"])
        sender, summary = self._drain([])
        self.assertEqual((sender.tokens, summary["deliveries"]), ([], 0))

    def test_unregistered_device_is_revoked_and_not_targeted_again(self):
        self._notification()
        self._drain(
            [
                PushOutcome("sent"),
                PushOutcome("failed", "unregistered", revoke_device=True),
            ]
        )
        with Session(self.engine) as session:
            status = session.scalar(
                select(MobileDeviceRegistrationRecord.status).where(
                    MobileDeviceRegistrationRecord.id == self.devices[1]["id"]
                )
            )
        self.assertEqual(status, "revoked")
        self._notification()
        sender, _ = self._drain([PushOutcome("sent")])
        self.assertEqual(sender.tokens, [self.devices[0]["token"]])

    def test_retries_stop_after_the_attempt_limit(self):
        delivery_id = self._notification()
        failure = PushOutcome("failed", "unavailable", retryable=True)
        for _ in range(5):
            self._drain([failure, failure])
        exhausted = self._delivery(delivery_id)
        self.assertEqual((exhausted.status, exhausted.retryable), ("failed", False))
        self.assertEqual(exhausted.attempt_count, 5)

    def test_expired_notification_is_closed_without_sending(self):
        delivery_id = self._notification(visible_until=NOW - timedelta(seconds=1))
        sender, _ = self._drain([])
        self.assertEqual(sender.tokens, [])
        expired = self._delivery(delivery_id)
        self.assertEqual((expired.status, expired.error_code), ("failed", "expired"))

    def test_fake_registrations_still_work_on_the_new_schema(self):
        device = self.devices[0]
        with Session(self.engine) as session:
            mobile_session = session.scalar(
                select(MobileSessionRecord).where(
                    MobileSessionRecord.person_id == device["person_id"]
                )
            )
        result = self.repository.register_fake_device(
            person_id=device["person_id"],
            session_id=mobile_session.id,
            installation_id_hash=mobile_session.installation_id_hash,
            platform=mobile_session.platform,
            token_hash=uuid4().hex * 2,
            now=NOW,
        )
        with Session(self.engine) as session:
            row = session.get(MobileDeviceRegistrationRecord, result["registration_id"])
            self.assertEqual((row.provider, row.token_ciphertext), ("fake", None))


if __name__ == "__main__":
    unittest.main()
