"""FCM push delivery: token encryption, a bounded sender and an outbox drain.

Nothing here runs at import time. The drain needs one caller at a time (the job
holds a lock); per-device attempts are recorded so a retry never resends to a device
that already received the notification.
"""

from __future__ import annotations

from dataclasses import dataclass
from datetime import datetime
from typing import Callable, Optional

import requests
from cryptography.fernet import Fernet, InvalidToken

from .mobile_api import utc_now

FCM_ENDPOINT = "https://fcm.googleapis.com/v1/projects/{project}/messages:send"
FCM_TIMEOUT_SECONDS = 10
MAX_PUSH_ATTEMPTS = 5
REVOKING_ERRORS = frozenset({"unregistered", "sender_id_mismatch"})
RETRYABLE_ERRORS = frozenset(
    {"quota_exceeded", "unavailable", "internal", "third_party_auth_error"}
)


class PushConfigurationError(RuntimeError):
    """Push is not configured; the message never contains key material."""


class PushTokenCipher:
    """Symmetric encryption for provider tokens stored at rest."""

    def __init__(self, key: str):
        try:
            self._fernet = Fernet(key.encode("ascii"))
        except (AttributeError, ValueError, UnicodeEncodeError):
            raise PushConfigurationError("push token key is invalid") from None

    def encrypt(self, token: str) -> str:
        return self._fernet.encrypt(token.encode("utf-8")).decode("ascii")

    def decrypt(self, ciphertext: str) -> str:
        try:
            return self._fernet.decrypt(ciphertext.encode("ascii")).decode("utf-8")
        except (InvalidToken, ValueError, UnicodeError):
            raise PushConfigurationError("push token cannot be decrypted") from None


@dataclass(frozen=True)
class PushOutcome:
    status: str  # "sent" or "failed"
    error_code: Optional[str] = None
    retryable: bool = False
    revoke_device: bool = False


def _fcm_error_code(response) -> str:
    try:
        error = response.json().get("error", {})
        for detail in error.get("details", ()):
            code = detail.get("errorCode")
            if isinstance(code, str) and code.isascii() and len(code) <= 60:
                return code.lower()
        status = error.get("status")
        if isinstance(status, str) and status.isascii() and len(status) <= 60:
            return status.lower()
    except (ValueError, AttributeError, TypeError):
        pass
    return f"http_{response.status_code}"


class FcmSender:
    """Sends one message through the FCM HTTP v1 API.

    `session` is an authorized HTTP session (for example
    google.auth.transport.requests.AuthorizedSession). Errors are reduced to
    a short code; tokens and response bodies are never returned or logged.
    """

    def __init__(self, project_id: str, session, timeout: float = FCM_TIMEOUT_SECONDS):
        if not isinstance(project_id, str) or not project_id.strip():
            raise PushConfigurationError("FCM project is not configured")
        self.url = FCM_ENDPOINT.format(project=project_id)
        self.session, self.timeout = session, timeout

    def send(self, token: str, title: str, body: str, data: dict) -> PushOutcome:
        message = {
            "message": {
                "token": token,
                "notification": {"title": title, "body": body},
                "data": data,
                "apns": {"payload": {"aps": {"sound": "default"}}},
            }
        }
        try:
            response = self.session.post(self.url, json=message, timeout=self.timeout)
        except requests.RequestException:
            return PushOutcome("failed", "network", retryable=True)
        if 200 <= response.status_code < 300:
            return PushOutcome("sent")
        code = _fcm_error_code(response)
        if code in REVOKING_ERRORS:
            return PushOutcome("failed", code, revoke_device=True)
        retryable = code in RETRYABLE_ERRORS or response.status_code in {
            429,
            500,
            502,
            503,
            504,
        }
        return PushOutcome("failed", code, retryable=retryable)


class PushDispatcher:
    """Drains pending push deliveries into per-device FCM sends."""

    def __init__(
        self,
        repository,
        sender,
        cipher: PushTokenCipher,
        *,
        clock: Callable[[], datetime] = utc_now,
        max_attempts: int = MAX_PUSH_ATTEMPTS,
        activations=None,
    ):
        self.repository, self.sender, self.cipher = repository, sender, cipher
        self.clock, self.max_attempts = clock, max_attempts
        self.activations = activations

    def drain(self, limit: int = 20) -> dict:
        summary = {"deliveries": 0, "sent": 0, "failed": 0, "revoked": 0}
        for delivery_id in self.repository.pending_push_deliveries(limit=limit):
            job = self.repository.push_job(delivery_id, now=self.clock())
            retryable_failures = 0
            for target in job["targets"]:
                outcome = self._send(job, target)
                self.repository.record_push_attempt(
                    delivery_id=delivery_id,
                    device_registration_id=target["device_registration_id"],
                    outcome=outcome,
                    now=self.clock(),
                )
                summary["sent" if outcome.status == "sent" else "failed"] += 1
                summary["revoked"] += int(outcome.revoke_device)
                retryable_failures += int(outcome.retryable)
            self.repository.finish_push_delivery(
                delivery_id=delivery_id,
                retryable_failures=retryable_failures,
                max_attempts=self.max_attempts,
                expired=job["expired"],
                now=self.clock(),
            )
            summary["deliveries"] += 1
        if self.activations is not None:
            summary["activations"] = self.drain_activations(limit)
            summary["replies"] = self.drain_replies(limit)
        return summary

    def drain_replies(self, limit: int) -> int:
        """One "an officer replied" push per pending applicant's token."""
        from .portal_data.activation_push import REPLY_BODY, REPLY_DATA, REPLY_TITLE

        sent = 0
        for target in self.activations.replies_due(self.clock(), limit):
            try:
                token = self.cipher.decrypt(target.token_ciphertext)
            except PushConfigurationError:
                outcome = PushOutcome("failed", "token_unreadable")
            else:
                outcome = self.sender.send(
                    token, REPLY_TITLE, REPLY_BODY, dict(REPLY_DATA)
                )
            if outcome.status == "sent":
                result = "sent"
            elif outcome.retryable:
                result = "retry"
            else:
                result = "invalid"
            sent += int(result == "sent")
            self.activations.finish_reply(target.id, outcome=result, now=self.clock())
        return sent

    def drain_activations(self, limit: int) -> int:
        """One "account activated" push per approved applicant's token."""
        from .portal_data.activation_push import (
            ACTIVATION_BODY,
            ACTIVATION_DATA,
            ACTIVATION_TITLE,
        )

        sent = 0
        for target in self.activations.due(self.clock(), limit):
            try:
                token = self.cipher.decrypt(target.token_ciphertext)
            except PushConfigurationError:
                outcome = PushOutcome("failed", "token_unreadable")
            else:
                outcome = self.sender.send(
                    token, ACTIVATION_TITLE, ACTIVATION_BODY, dict(ACTIVATION_DATA)
                )
            sent += int(outcome.status == "sent")
            self.activations.finish(
                target.id,
                retry=outcome.status != "sent" and outcome.retryable,
                now=self.clock(),
            )
        return sent

    def _send(self, job: dict, target: dict) -> PushOutcome:
        try:
            token = self.cipher.decrypt(target["token_ciphertext"])
        except PushConfigurationError:
            return PushOutcome("failed", "token_unreadable", revoke_device=True)
        return self.sender.send(
            token,
            job["title"],
            job["body"],
            {"notification_id": f"notification_{job['notification_id']}"},
        )
