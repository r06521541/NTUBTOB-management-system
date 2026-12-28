import unittest
from datetime import datetime, timezone
from types import SimpleNamespace

from cryptography.fernet import Fernet
from shared_module.mobile_api import (
    AuthenticationError,
    HmacAccessTokenCodec,
    InvalidArgument,
    MobileApiError,
    PendingReviewService,
)
from shared_module.mobile_push import PushDispatcher, PushOutcome, PushTokenCipher
from shared_module.portal_data.activation_push import (
    ACTIVATION_DATA,
    ACTIVATION_TITLE,
    REPLY_DATA,
    REPLY_TITLE,
    ActivationIdentityNotPending,
    ActivationPushUnavailable,
    ActivationTarget,
)

NOW = datetime(2026, 12, 24, 4, tzinfo=timezone.utc)
CIPHER = PushTokenCipher(Fernet.generate_key().decode("ascii"))
TOKEN = "fictional-fcm-token-" + "x" * 40
DEVICE = {
    "installation_id": "fictional-installation-0001",
    "platform": "ios",
    "token": TOKEN,
}


class FakeActivations:
    def __init__(self, error=None):
        self.error = error
        self.registered = []

    def register(self, identity_id, **values):
        if self.error:
            raise self.error
        self.registered.append((identity_id, values))


def service(activations, cipher=CIPHER):
    return PendingReviewService(
        SimpleNamespace(),
        HmacAccessTokenCodec(b"x" * 32),
        clock=lambda: NOW,
        activation=activations,
        push_cipher=cipher,
    )


class RegisterActivationPushTest(unittest.TestCase):
    def test_token_is_kept_encrypted_with_hashes_only(self):
        activations = FakeActivations()
        self.assertEqual(
            service(activations).register_activation_push(77, **DEVICE),
            {"status": "registered"},
        )
        ((identity_id, values),) = activations.registered
        self.assertEqual(identity_id, 77)
        self.assertEqual(values["platform"], "ios")
        self.assertEqual(values["now"], NOW)
        self.assertNotIn(TOKEN, str(values))
        self.assertNotIn(DEVICE["installation_id"], str(values))
        self.assertEqual(CIPHER.decrypt(values["token_ciphertext"]), TOKEN)

    def test_malformed_devices_are_rejected(self):
        for change in (
            {"platform": "web"},
            {"installation_id": "short"},
            {"token": "short"},
            {"token": "has space " + "x" * 40},
        ):
            with self.subTest(change=change):
                with self.assertRaises(InvalidArgument):
                    service(FakeActivations()).register_activation_push(
                        77, **{**DEVICE, **change}
                    )

    def test_unavailable_and_no_longer_pending(self):
        with self.assertRaises(MobileApiError):
            service(None).register_activation_push(77, **DEVICE)
        with self.assertRaises(MobileApiError):
            service(FakeActivations(), cipher=None).register_activation_push(
                77, **DEVICE
            )
        unavailable = FakeActivations(ActivationPushUnavailable("0015"))
        with self.assertRaises(MobileApiError) as raised:
            service(unavailable).register_activation_push(77, **DEVICE)
        self.assertEqual(raised.exception.status, 503)
        approved = FakeActivations(ActivationIdentityNotPending("linked"))
        with self.assertRaises(AuthenticationError):
            service(approved).register_activation_push(77, **DEVICE)


class FakeQueue:
    def __init__(self, targets, replies=()):
        self.targets = targets
        self.replies = list(replies)
        self.finished = []
        self.replied = []

    def due(self, now, limit):
        self.limit = limit
        return self.targets

    def finish(self, target_id, *, retry, now):
        self.finished.append((target_id, retry))

    def replies_due(self, now, limit):
        return self.replies

    def finish_reply(self, target_id, *, outcome, now):
        self.replied.append((target_id, outcome))


class FakeSender:
    def __init__(self, outcomes):
        self.outcomes = list(outcomes)
        self.sent = []

    def send(self, token, title, body, data):
        self.sent.append((token, title, data))
        return self.outcomes.pop(0)


class NoDeliveries:
    def pending_push_deliveries(self, *, limit):
        return []


class ActivationDrainTest(unittest.TestCase):
    def test_each_approved_token_gets_one_push_then_leaves(self):
        queue = FakeQueue(
            [
                ActivationTarget(1, CIPHER.encrypt(TOKEN)),
                ActivationTarget(2, CIPHER.encrypt(TOKEN + "b")),
                ActivationTarget(3, CIPHER.encrypt(TOKEN + "c")),
                ActivationTarget(4, "unreadable"),
            ]
        )
        sender = FakeSender(
            [
                PushOutcome("sent"),
                PushOutcome("failed", "unavailable", retryable=True),
                PushOutcome("failed", "unregistered", revoke_device=True),
            ]
        )
        summary = PushDispatcher(
            NoDeliveries(), sender, CIPHER, clock=lambda: NOW, activations=queue
        ).drain(limit=7)
        self.assertEqual(summary["activations"], 1)
        self.assertEqual(queue.limit, 7)
        self.assertEqual(
            queue.finished, [(1, False), (2, True), (3, False), (4, False)]
        )
        self.assertEqual(sender.sent[0], (TOKEN, ACTIVATION_TITLE, ACTIVATION_DATA))
        self.assertEqual(len(sender.sent), 3)

    def test_each_unannounced_officer_reply_gets_one_push(self):
        queue = FakeQueue(
            [],
            replies=[
                ActivationTarget(5, CIPHER.encrypt(TOKEN)),
                ActivationTarget(6, CIPHER.encrypt(TOKEN + "b")),
                ActivationTarget(7, CIPHER.encrypt(TOKEN + "c")),
                ActivationTarget(8, "unreadable"),
            ],
        )
        sender = FakeSender(
            [
                PushOutcome("sent"),
                PushOutcome("failed", "unavailable", retryable=True),
                PushOutcome("failed", "unregistered", revoke_device=True),
            ]
        )
        summary = PushDispatcher(
            NoDeliveries(), sender, CIPHER, clock=lambda: NOW, activations=queue
        ).drain()
        self.assertEqual(summary["replies"], 1)
        self.assertEqual(
            queue.replied,
            [(5, "sent"), (6, "retry"), (7, "invalid"), (8, "invalid")],
        )
        self.assertEqual(sender.sent[0], (TOKEN, REPLY_TITLE, REPLY_DATA))

    def test_without_activations_the_summary_is_unchanged(self):
        summary = PushDispatcher(NoDeliveries(), FakeSender([]), CIPHER).drain()
        self.assertNotIn("activations", summary)
        self.assertNotIn("replies", summary)


if __name__ == "__main__":
    unittest.main()
