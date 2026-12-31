"""Server-owned native auth and Basic API application contracts."""

from __future__ import annotations

import base64
import binascii
import hashlib
import hmac
import json
import logging
import secrets
from dataclasses import dataclass
from datetime import datetime, timedelta, timezone
from enum import Enum
from typing import Callable, Optional, Protocol

from .attendance_reply import (
    AttendanceReplyCommand,
    AttendanceReplyNotification,
    AttendanceReplyService,
    officer_game_label,
)
from .event_read import EventReadContractError, project_public_event
from .message_templates.general_message import reply_text_mapping

logger = logging.getLogger(__name__)


class MobileApiError(RuntimeError):
    code = "service_unavailable"
    status = 503


class AuthenticationError(MobileApiError):
    code, status = "unauthenticated", 401


class ProviderExchangeOutcomeUnknown(MobileApiError):
    """A single-use provider mutation may have completed and must not retry."""

    code, status = "provider_outcome_unknown", 503


class AppleLoginCompletionUnavailable(MobileApiError):
    """Provider code was consumed; app completion must not be blindly replayed."""

    retryable = False

    def __init__(self):
        super().__init__(
            "stage=app_completion; provider_exchange=completed; "
            "app_outcome=unconfirmed; do not replay the authorization code"
        )


class MalformedRequest(MobileApiError):
    code, status = "malformed_request", 400


class PermissionDenied(MobileApiError):
    code, status = "forbidden", 403


class IdentityPending(PermissionDenied):
    code = "identity_pending"

    def __init__(self, message: str, identity_id: int | None = None):
        super().__init__(message)
        self.identity_id = identity_id


class AccountUnavailable(PermissionDenied):
    code = "account_unavailable"


class NotFound(MobileApiError):
    code, status = "resource_not_found", 404


class Conflict(MobileApiError):
    code, status = "state_conflict", 409


class IdempotencyConflict(Conflict):
    code = "idempotency_conflict"


class InvalidArgument(MobileApiError):
    code, status = "validation_failed", 422


class AttendanceReplyValue(str, Enum):
    ATTENDING = "attending"
    NOT_ATTENDING = "not_attending"
    ARRIVING_LATE = "arriving_late"
    LEAVING_EARLY = "leaving_early"
    UNDECIDED = "undecided"

    @property
    def legacy_value(self) -> int:
        return list(type(self)).index(self) + 1

    @classmethod
    def from_legacy(cls, value: int) -> "AttendanceReplyValue":
        if type(value) is not int or not 1 <= value <= len(cls):
            raise InvalidArgument("unknown stored attendance reply")
        try:
            return list(cls)[value - 1]
        except IndexError:
            raise InvalidArgument("unknown stored attendance reply") from None


@dataclass(frozen=True)
class VerifiedAssertion:
    provider: str
    subject: str
    audience: str
    nonce: str | None
    expires_at: datetime


@dataclass(frozen=True)
class MobilePrincipal:
    session_id: str
    person_id: int
    identity_id: int
    access_level: str
    display_name: str
    access_epoch: int


BASIC_CAPABILITIES = (
    "games:read",
    "events:read",
    "attendance:reply:self",
    "notifications:read",
)
OFFICER_READ_CAPABILITIES = (
    "attendance:report:read",
    "notifications:publish",
)
MAX_POSTGRESQL_BIGINT = 9_223_372_036_854_775_807
NOTIFICATION_RETENTION = timedelta(days=90)


def _public_member_number(value: object) -> int | None:
    if type(value) is int and 0 <= value <= 999:
        return value
    return None


def mobile_capabilities(principal: MobilePrincipal) -> tuple[str, ...]:
    """Project bounded capabilities from the request-time Person principal."""
    if principal.access_level == "basic":
        return BASIC_CAPABILITIES
    if principal.access_level in {"officer", "admin"}:
        return BASIC_CAPABILITIES + OFFICER_READ_CAPABILITIES
    raise PermissionDenied("active Person lacks a supported mobile access level")


@dataclass(frozen=True)
class TokenPair:
    access_token: str
    refresh_token: str
    session_id: str
    expires_in: int


@dataclass(frozen=True)
class PendingReviewEnvelope:
    review_credential: str
    expires_in: int
    status: str = "pending"


class AssertionVerifier(Protocol):
    def verify(
        self, assertion: str, audience: str, nonce: str | None, now: datetime
    ) -> VerifiedAssertion: ...


class AppleCodeExchanger(Protocol):
    def exchange(
        self,
        authorization_code: str,
        *,
        expected_subject: str,
        nonce: str,
        now: datetime,
    ): ...


class SuccessorCipher(Protocol):
    def seal(self, value: bytes) -> bytes: ...
    def open(self, value: bytes) -> bytes: ...


class MobileAuthRepository(Protocol):
    def exchange(self, **values) -> MobilePrincipal: ...
    def rotate(self, **values) -> tuple[TokenPair, bool]: ...
    def logout(self, session_id: str, now: datetime) -> None: ...
    def principal(
        self,
        session_id: str,
        person_id: int,
        identity_id: int,
        access_epoch: int,
        now: datetime,
    ) -> MobilePrincipal | None: ...
    def idempotent(self, **values) -> tuple[int, dict, bool]: ...
    def reserve_apple_code(self, **values) -> None: ...
    def mark_apple_code(self, **values) -> None: ...
    def complete_apple_code_for_pending(self, **values) -> None: ...
    def ensure_apple_link_candidate(
        self, subject, request_id, now, *, first_login=False
    ) -> dict: ...


def utc_now() -> datetime:
    return datetime.now(timezone.utc)


def secret_hash(value: str) -> str:
    return hashlib.sha256(value.encode("utf-8")).hexdigest()


def canonical_hash(value: object) -> str:
    encoded = json.dumps(
        value, ensure_ascii=True, sort_keys=True, separators=(",", ":")
    )
    return secret_hash(encoded)


class HmacAccessTokenCodec:
    def __init__(self, key: bytes, *, ttl: timedelta = timedelta(minutes=15)):
        if len(key) < 32:
            raise ValueError("access token key must contain at least 32 bytes")
        self._key, self._ttl = key, ttl

    def issue(self, principal: MobilePrincipal, now: datetime) -> tuple[str, int]:
        expires = now + self._ttl
        payload = {
            "sid": principal.session_id,
            "sub": principal.person_id,
            "iid": principal.identity_id,
            "ep": principal.access_epoch,
            "exp": int(expires.timestamp()),
        }
        body = base64.urlsafe_b64encode(
            json.dumps(payload, sort_keys=True, separators=(",", ":")).encode()
        ).rstrip(b"=")
        signature = hmac.new(self._key, body, hashlib.sha256).digest()
        return b".".join(
            (body, base64.urlsafe_b64encode(signature).rstrip(b"="))
        ).decode(), int(self._ttl.total_seconds())

    def verify(self, token: str, now: datetime) -> dict:
        try:
            body_text, signature_text = token.split(".", 1)
            body = body_text.encode()
            signature = base64.urlsafe_b64decode(
                signature_text + "=" * (-len(signature_text) % 4)
            )
            expected = hmac.new(self._key, body, hashlib.sha256).digest()
            if not hmac.compare_digest(signature, expected):
                raise ValueError
            payload = json.loads(
                base64.urlsafe_b64decode(body_text + "=" * (-len(body_text) % 4))
            )
            if int(payload["exp"]) <= int(now.timestamp()):
                raise ValueError
            return payload
        except (
            binascii.Error,
            json.JSONDecodeError,
            KeyError,
            OverflowError,
            TypeError,
            UnicodeDecodeError,
            ValueError,
        ):
            raise AuthenticationError("invalid access token") from None

    def issue_review(self, identity_id: int, now: datetime) -> tuple[str, int]:
        expires = now + timedelta(minutes=10)
        payload = {
            "purpose": "pending_review",
            "iid": identity_id,
            "exp": int(expires.timestamp()),
        }
        body = base64.urlsafe_b64encode(
            json.dumps(payload, sort_keys=True, separators=(",", ":")).encode()
        ).rstrip(b"=")
        signature = hmac.new(self._key, body, hashlib.sha256).digest()
        return (
            b".".join(
                (body, base64.urlsafe_b64encode(signature).rstrip(b"="))
            ).decode(),
            600,
        )

    def verify_review(self, token: str, now: datetime) -> int:
        payload = self.verify(token, now)
        if (
            set(payload) != {"purpose", "iid", "exp"}
            or payload["purpose"] != "pending_review"
            or type(payload["iid"]) is not int
        ):
            raise AuthenticationError("invalid review credential")
        return payload["iid"]


class MobileAuthService:
    def __init__(
        self,
        repository: MobileAuthRepository,
        verifier: AssertionVerifier,
        cipher: SuccessorCipher,
        token_codec: HmacAccessTokenCodec,
        *,
        audience: str,
        verify_audience: bool = True,
        require_nonce: bool = True,
        clock: Callable[[], datetime] = utc_now,
        token_factory: Callable[[], str] = lambda: secrets.token_urlsafe(48),
    ):
        if not audience:
            raise ValueError("audience is required")
        self.repository, self.verifier, self.cipher = repository, verifier, cipher
        self.token_codec, self.audience, self.clock, self.token_factory = (
            token_codec,
            audience,
            clock,
            token_factory,
        )
        self.verify_audience, self.require_nonce = verify_audience, require_nonce

    def exchange(
        self,
        *,
        assertion: str,
        nonce: str | None,
        login_attempt_id: str,
        installation_id: str,
        platform: str,
    ) -> TokenPair:
        self._bounded(assertion, 1, 2048)
        for value in (login_attempt_id, installation_id):
            self._bounded(value, 16, 200)
        if self.require_nonce:
            self._bounded(nonce, 16, 200)
        elif nonce is not None:
            raise InvalidArgument("nonce is not supported for this provider")
        if platform not in {"ios", "android"}:
            raise InvalidArgument("unsupported platform")
        now = self.clock()
        verified = self.verifier.verify(assertion, self.audience, nonce, now)
        if (
            (self.verify_audience and verified.audience != self.audience)
            or (self.require_nonce and verified.nonce != nonce)
            or verified.expires_at <= now
        ):
            raise AuthenticationError("invalid provider assertion")
        refresh = self.token_factory()
        try:
            principal = self.repository.exchange(
                provider=verified.provider,
                subject=verified.subject,
                assertion_hash=secret_hash(assertion),
                login_attempt_hash=secret_hash(login_attempt_id),
                installation_id_hash=secret_hash(installation_id),
                platform=platform,
                refresh_hash=secret_hash(refresh),
                now=now,
            )
        except IdentityPending as error:
            if error.identity_id is None:
                raise
            credential, expires = self.token_codec.issue_review(error.identity_id, now)
            return PendingReviewEnvelope(credential, expires)
        access, expires = self.token_codec.issue(principal, now)
        return TokenPair(access, refresh, principal.session_id, expires)

    def refresh(
        self, *, refresh_token: str, refresh_attempt_id: str, installation_id: str
    ) -> TokenPair:
        self._bounded(refresh_token, 32, 2048)
        self._bounded(refresh_attempt_id, 16, 200)
        self._bounded(installation_id, 16, 200)
        now, successor = self.clock(), self.token_factory()
        pair, _replayed = self.repository.rotate(
            refresh_hash=secret_hash(refresh_token),
            attempt_id_hash=secret_hash(refresh_attempt_id),
            request_hash=canonical_hash(
                {
                    "refresh": secret_hash(refresh_token),
                    "installation": secret_hash(installation_id),
                }
            ),
            installation_id_hash=secret_hash(installation_id),
            successor_hash=secret_hash(successor),
            successor=successor,
            cipher=self.cipher,
            token_codec=self.token_codec,
            now=now,
        )
        return pair

    def authenticate(self, token: str) -> MobilePrincipal:
        now = self.clock()
        payload = self.token_codec.verify(token, now)
        if set(payload) != {"sid", "sub", "iid", "ep", "exp"}:
            raise AuthenticationError("invalid access token")
        principal = self.repository.principal(
            payload["sid"],
            int(payload["sub"]),
            int(payload["iid"]),
            int(payload["ep"]),
            now,
        )
        if principal is None:
            raise AuthenticationError("inactive session")
        return principal

    @staticmethod
    def _bounded(value: str, minimum: int, maximum: int) -> None:
        if not isinstance(value, str) or not minimum <= len(value) <= maximum:
            raise InvalidArgument("required field is malformed")


class AppleLifecycleAuthService(MobileAuthService):
    """Nonce-bound Apple login plus one-shot provider credential acquisition."""

    def __init__(
        self,
        repository: MobileAuthRepository,
        verifier: AssertionVerifier,
        cipher: SuccessorCipher,
        provider_cipher: SuccessorCipher,
        token_codec: HmacAccessTokenCodec,
        exchanger: AppleCodeExchanger,
        *,
        audience: str,
        allow_first_login: bool = False,
        clock: Callable[[], datetime] = utc_now,
        token_factory: Callable[[], str] = lambda: secrets.token_urlsafe(48),
    ):
        super().__init__(
            repository,
            verifier,
            cipher,
            token_codec,
            audience=audience,
            clock=clock,
            token_factory=token_factory,
        )
        self.exchanger = exchanger
        self.provider_cipher = provider_cipher
        # Kept off in normal bootstrap until approval and deletion ship together.
        if type(allow_first_login) is not bool:
            raise ValueError("first-login option must be boolean")
        self.allow_first_login = allow_first_login

    def exchange(
        self,
        *,
        assertion: str,
        authorization_code: str,
        nonce: str | None,
        login_attempt_id: str,
        installation_id: str,
        platform: str,
    ) -> TokenPair:
        self._bounded(assertion, 1, 16_384)
        self._bounded(authorization_code, 1, 4096)
        self._bounded(nonce, 16, 200)
        for value in (login_attempt_id, installation_id):
            self._bounded(value, 16, 200)
        if platform != "ios":
            raise InvalidArgument("Apple sign-in requires iOS")
        now = self.clock()
        verified = self.verifier.verify(assertion, self.audience, nonce, now)
        if (
            verified.provider != "apple"
            or verified.audience != self.audience
            or verified.nonce != nonce
            or verified.expires_at <= now
        ):
            raise AuthenticationError("invalid provider assertion")
        code_hash = secret_hash(authorization_code)
        attempt_hash = secret_hash(login_attempt_id)
        if self.allow_first_login:
            candidate = self.repository.ensure_apple_link_candidate(
                verified.subject,
                "apple-enrollment-" + attempt_hash,
                now,
                first_login=True,
            )
            if candidate["status"] not in {"pending", "linked"}:
                raise AccountUnavailable("Apple identity is unavailable")
        self.repository.reserve_apple_code(
            code_hash=code_hash,
            login_attempt_hash=attempt_hash,
            now=now,
        )
        try:
            credential = self.exchanger.exchange(
                authorization_code,
                expected_subject=verified.subject,
                nonce=nonce,
                now=now,
            )
        except ProviderExchangeOutcomeUnknown:
            self.repository.mark_apple_code(
                code_hash=code_hash, state="unknown", now=now
            )
            raise
        except AuthenticationError:
            self.repository.mark_apple_code(
                code_hash=code_hash, state="rejected", now=now
            )
            raise
        try:
            return self._complete_apple_login(
                verified,
                assertion,
                installation_id,
                platform,
                credential,
                code_hash,
                attempt_hash,
                now,
            )
        except MobileApiError:
            raise
        except Exception:
            # Even a commit response can be lost. Preserve known provider success,
            # never expose driver/token detail or infer that app storage rolled back.
            raise AppleLoginCompletionUnavailable() from None

    def _complete_apple_login(
        self,
        verified,
        assertion,
        installation_id,
        platform,
        credential,
        code_hash,
        attempt_hash,
        now,
    ):
        refresh = self.token_factory()
        try:
            principal = self.repository.exchange(
                provider="apple",
                subject=verified.subject,
                assertion_hash=secret_hash(assertion),
                login_attempt_hash=attempt_hash,
                installation_id_hash=secret_hash(installation_id),
                platform=platform,
                refresh_hash=secret_hash(refresh),
                provider_code_hash=code_hash,
                encrypted_provider_refresh=self.provider_cipher.seal(
                    credential.refresh_token.encode("utf-8")
                ),
                provider_refresh_hash=secret_hash(credential.refresh_token),
                now=now,
            )
        except IdentityPending as error:
            if error.identity_id is None:
                raise
            self.repository.complete_apple_code_for_pending(
                code_hash=code_hash,
                identity_id=error.identity_id,
                subject=verified.subject,
                encrypted_provider_refresh=self.provider_cipher.seal(
                    credential.refresh_token.encode("utf-8")
                ),
                provider_refresh_hash=secret_hash(credential.refresh_token),
                now=now,
            )
            review, expires = self.token_codec.issue_review(error.identity_id, now)
            return PendingReviewEnvelope(review, expires)
        except AccountUnavailable:
            self.repository.mark_apple_code(
                code_hash=code_hash, state="completed", now=now
            )
            raise
        access, expires = self.token_codec.issue(principal, now)
        return TokenPair(access, refresh, principal.session_id, expires)


class AppleNotificationService:
    def __init__(self, repository, verifier, *, audience: str, clock=utc_now):
        if (
            not isinstance(audience, str)
            or not 1 <= len(audience) <= 255
            or not audience.isascii()
            or not audience.isprintable()
        ):
            raise ValueError("Apple notification audience is required")
        self.repository = repository
        self.verifier = verifier
        self.audience = audience
        self.clock = clock

    def receive(self, signed_payload: str) -> bool:
        now = self.clock()
        verified = self.verifier.verify(signed_payload, self.audience, now)
        return self.repository.apply_apple_notification(
            jti_hash=secret_hash(verified.jti),
            event_type=verified.event_type,
            subject=verified.subject,
            event_at=verified.event_at,
            now=now,
        )


class BasicApiService:
    def __init__(
        self,
        data_repository,
        attendance: AttendanceReplyService,
        auth_repository: MobileAuthRepository,
        *,
        clock: Callable[[], datetime] = utc_now,
    ):
        self.data, self.attendance, self.auth, self.clock = (
            data_repository,
            attendance,
            auth_repository,
            clock,
        )

    def games(self, principal: MobilePrincipal, *, include_uninvited: bool = False):
        if not include_uninvited:
            return self.data.scoped_games(principal.person_id, self.clock())
        return self.data.scoped_games(
            principal.person_id, self.clock(), include_uninvited=True
        )

    def events(self, principal: MobilePrincipal):
        if "events:read" not in mobile_capabilities(principal):
            raise PermissionDenied("event read capability required")
        return self.data.scoped_events(principal.person_id, self.clock())

    def update_profile(self, principal: MobilePrincipal, display_name: str, key: str):
        if not isinstance(key, str) or not 16 <= len(key) <= 200:
            raise InvalidArgument("Idempotency-Key required")
        if not isinstance(display_name, str):
            raise InvalidArgument("display_name is malformed")
        cleaned = display_name.strip()
        if not 1 <= len(cleaned) <= 120:
            raise InvalidArgument("display_name must contain 1 to 120 characters")
        request_hash = canonical_hash({"display_name": cleaned})

        def mutation():
            try:
                person = self.data.update_profile(
                    principal.person_id,
                    principal.person_id,
                    cleaned,
                    f"mobile-profile-{secret_hash(principal.session_id + ':' + key)}",
                )
            except Exception as error:
                from .portal_data.domain import (
                    AuthorizationError,
                    ConflictError,
                    ValidationError,
                )

                if isinstance(error, AuthorizationError):
                    raise PermissionDenied(str(error)) from None
                if isinstance(error, ConflictError):
                    raise Conflict(str(error)) from None
                if isinstance(error, ValidationError):
                    raise InvalidArgument(str(error)) from None
                raise
            changed = principal.display_name != person.display_name
            refreshed = MobilePrincipal(
                principal.session_id,
                person.id,
                principal.identity_id,
                person.access_level,
                person.display_name,
                principal.access_epoch,
            )
            return 200, {
                "person": {
                    "id": f"person_{person.id}",
                    "display_name": person.display_name,
                    "access_level": person.access_level,
                    "capabilities": list(mobile_capabilities(refreshed)),
                },
                "changed": changed,
            }

        return self.auth.idempotent(
            session_id=principal.session_id,
            person_id=principal.person_id,
            method="PATCH",
            route="/api/v1/me",
            key_hash=secret_hash(key),
            request_hash=request_hash,
            mutation=mutation,
            now=self.clock(),
        )

    @staticmethod
    def _notification_cursor(value: str | None) -> tuple[datetime, int] | None:
        if value is None:
            return None
        if not value or len(value) > 256:
            raise InvalidArgument("cursor is malformed")
        try:
            decoded = json.loads(
                base64.urlsafe_b64decode(value + "=" * (-len(value) % 4)).decode(
                    "utf-8"
                )
            )
            if set(decoded) != {"created_at", "notification_id"}:
                raise ValueError
            created_at = datetime.fromisoformat(
                decoded["created_at"].replace("Z", "+00:00")
            )
            notification_id = decoded["notification_id"]
            if (
                created_at.tzinfo is None
                or type(notification_id) is not int
                or notification_id <= 0
                or notification_id > MAX_POSTGRESQL_BIGINT
            ):
                raise ValueError
            return created_at.astimezone(timezone.utc), notification_id
        except (
            binascii.Error,
            json.JSONDecodeError,
            KeyError,
            TypeError,
            UnicodeError,
            ValueError,
        ):
            raise InvalidArgument("cursor is malformed") from None

    @staticmethod
    def _encode_notification_cursor(row: dict) -> str:
        created_at = row["_cursor_created_at"].astimezone(timezone.utc)
        value = json.dumps(
            {
                "created_at": created_at.isoformat().replace("+00:00", "Z"),
                "notification_id": row["id"],
            },
            sort_keys=True,
            separators=(",", ":"),
        ).encode("utf-8")
        return base64.urlsafe_b64encode(value).rstrip(b"=").decode("ascii")

    @staticmethod
    def _public_notification(row: dict) -> dict:
        def utc(value):
            return (
                None
                if value is None
                else value.astimezone(timezone.utc).isoformat().replace("+00:00", "Z")
            )

        notification_id = BasicApiService._notification_id(row["id"])
        if row["visible_until"] != row["created_at"] + NOTIFICATION_RETENTION:
            raise InvalidArgument("stored notification visibility is malformed")
        destination_type = row.get("destination_type", "notification")
        if destination_type == "notification":
            destination = {
                "type": "notification",
                "notification_id": f"notification_{notification_id}",
            }
        elif destination_type == "game":
            destination = {
                "type": "game",
                "game_id": f"game_{row['destination_game_id']}",
            }
        elif destination_type == "event":
            event_id = row.get("destination_event_id")
            if type(event_id) is not int or event_id <= 0:
                raise InvalidArgument("stored notification destination is malformed")
            destination = {"type": "event", "event_id": f"event_{event_id}"}
        else:
            raise InvalidArgument("stored notification destination is malformed")
        return {
            "id": f"notification_{notification_id}",
            "type": row["type"],
            "title": row["title"],
            "body": row["body"],
            "created_at": utc(row["created_at"]),
            "visible_until": utc(row["visible_until"]),
            "read_at": utc(row["read_at"]),
            "destination": destination,
            "publisher_name": row.get("publisher_name"),
        }

    @staticmethod
    def _notification_id(value: int) -> int:
        if type(value) is not int or not 1 <= value <= MAX_POSTGRESQL_BIGINT:
            raise InvalidArgument("notification_id is malformed")
        return value

    def notifications_page(
        self,
        principal: MobilePrincipal,
        cursor: str | None,
        limit: int,
        unread_only: bool,
    ) -> dict:
        if not 1 <= limit <= 100:
            raise InvalidArgument("limit must be between 1 and 100")
        decoded_cursor = self._notification_cursor(cursor)
        rows = self.auth.notification_page(
            principal.person_id,
            self.clock(),
            decoded_cursor,
            limit + 1,
            unread_only,
        )
        has_more = len(rows) > limit
        page = rows[:limit]
        return {
            "items": [self._public_notification(row) for row in page],
            "next_cursor": (
                self._encode_notification_cursor(page[-1])
                if has_more and page
                else None
            ),
        }

    def notification(self, principal: MobilePrincipal, notification_id: int) -> dict:
        notification_id = self._notification_id(notification_id)
        row = self.auth.notification_detail(
            principal.person_id, notification_id, self.clock()
        )
        if row is None:
            raise NotFound("notification not found")
        return self._public_notification(row)

    def notification_unread_count(self, principal: MobilePrincipal) -> int:
        return self.auth.notification_unread_count(principal.person_id, self.clock())

    def mark_notification_read(
        self, principal: MobilePrincipal, notification_id: int
    ) -> dict:
        notification_id = self._notification_id(notification_id)
        result = self.auth.mark_notification_read(
            principal.person_id, notification_id, self.clock()
        )
        if result is None:
            raise NotFound("notification not found")
        read_at, changed = result
        return {
            "notification_id": f"notification_{notification_id}",
            "read_at": read_at.astimezone(timezone.utc)
            .isoformat()
            .replace("+00:00", "Z"),
            "changed": changed,
        }

    def mark_all_notifications_read(self, principal: MobilePrincipal) -> dict:
        now = self.clock()
        changed, unread = self.auth.mark_all_notifications_read(
            principal.person_id, now
        )
        return {"changed_count": changed, "unread_count": unread}

    def games_page(
        self,
        principal: MobilePrincipal,
        cursor: str | None,
        limit: int,
        *,
        include_uninvited: bool = False,
    ) -> dict:
        if not 1 <= limit <= 100:
            raise InvalidArgument("limit must be between 1 and 100")
        offset = 0
        if cursor:
            try:
                offset = int(
                    base64.urlsafe_b64decode(cursor + "=" * (-len(cursor) % 4)).decode(
                        "ascii"
                    )
                )
            except (ValueError, UnicodeError):
                raise InvalidArgument("cursor is malformed") from None
            if offset < 0:
                raise InvalidArgument("cursor is malformed")
        games = self.games(principal, include_uninvited=include_uninvited)
        page = games[offset : offset + limit]
        next_offset = offset + len(page)
        next_cursor = None
        if next_offset < len(games):
            next_cursor = (
                base64.urlsafe_b64encode(str(next_offset).encode("ascii"))
                .rstrip(b"=")
                .decode("ascii")
            )
        return {
            "items": [self._public_game(game) for game in page],
            "next_cursor": next_cursor,
        }

    def events_page(
        self, principal: MobilePrincipal, cursor: str | None, limit: int
    ) -> dict:
        if not 1 <= limit <= 100:
            raise InvalidArgument("limit must be between 1 and 100")
        offset = 0
        if cursor:
            if not isinstance(cursor, str) or len(cursor) > 256:
                raise InvalidArgument("cursor is malformed")
            try:
                offset = int(
                    base64.urlsafe_b64decode(cursor + "=" * (-len(cursor) % 4)).decode(
                        "ascii"
                    )
                )
            except (binascii.Error, ValueError, UnicodeError):
                raise InvalidArgument("cursor is malformed") from None
            if offset < 0:
                raise InvalidArgument("cursor is malformed")
        events = self.events(principal)
        page = events[offset : offset + limit]
        next_offset = offset + len(page)
        next_cursor = None
        if next_offset < len(events):
            next_cursor = (
                base64.urlsafe_b64encode(str(next_offset).encode("ascii"))
                .rstrip(b"=")
                .decode("ascii")
            )
        return {
            "items": [self._public_event(event) for event in page],
            "next_cursor": next_cursor,
        }

    def attendance_view(self, principal: MobilePrincipal, game_id: int) -> dict:
        self._game(principal, game_id)
        own = self.data.own_attendance_reply(principal.person_id, game_id)
        summary = self.data.attendance_summaries((game_id,), use_display_name=True).get(
            game_id
        )
        participants = []
        if summary is not None:
            participants = [
                {
                    "person_id": f"person_{item['person_id']}",
                    "display_name": item["name"],
                    "reply": AttendanceReplyValue.from_legacy(item["reply"]).value,
                    "qualification": item["qualification"],
                }
                for item in summary.participants
            ]
        return {
            "game_id": f"game_{game_id}",
            "own_reply": (
                None if own is None else AttendanceReplyValue.from_legacy(own).value
            ),
            "replied": participants,
        }

    def attendance_report(
        self,
        principal: MobilePrincipal,
        game_id: int,
        *,
        history_limit: int = 12,
        minimum_rate: int = 0,
    ) -> dict:
        if "attendance:report:read" not in mobile_capabilities(principal):
            raise PermissionDenied("attendance report capability required")
        if history_limit not in {5, 8, 12, 20} or minimum_rate not in set(
            range(0, 101, 10)
        ):
            raise InvalidArgument("attendance report threshold is invalid")
        self._game(principal, game_id)
        report = self.data.game_attendance_report(
            game_id,
            at=self.clock(),
            history_limit=history_limit,
            minimum_rate=minimum_rate,
        )
        if report is None:
            raise NotFound("game not found")

        def replied_person(item: dict) -> dict:
            return {
                "person_id": f"person_{item['person_id']}",
                "display_name": item["name"],
                "reply": AttendanceReplyValue.from_legacy(item["reply"]).value,
                "member_number": _public_member_number(item.get("member_number")),
            }

        def stable(items):
            return sorted(
                items,
                key=lambda item: (
                    item["display_name"].casefold(),
                    item["person_id"],
                ),
            )

        unanswered = [
            {
                "person_id": f"person_{item['person_id']}",
                "display_name": item["name"],
                "observed_replies": item["replied"],
                "observed_games": item["total"],
                "response_rate": item["rate"],
                "participation_rate": item["participation_rate"],
                "nonparticipation_rate": item["nonparticipation_rate"],
            }
            for item in report["unanswered"]
        ]
        generated_at = report["generated_at"]
        if isinstance(generated_at, datetime):
            generated_at = (
                generated_at.astimezone(timezone.utc).isoformat().replace("+00:00", "Z")
            )
        return {
            "game_id": f"game_{report['game_id']}",
            "generated_at": generated_at,
            "observation": {
                "history_games": report["history_games"],
                "history_limit": report["history_limit"],
                "minimum_response_rate": report["minimum_rate"],
            },
            "attending": stable([replied_person(item) for item in report["attending"]]),
            "not_attending": stable(
                [replied_person(item) for item in report["not_attending"]]
            ),
            "not_yet_replied": sorted(
                unanswered,
                key=lambda item: (
                    -item["response_rate"],
                    -item["observed_replies"],
                    item["display_name"].casefold(),
                    item["person_id"],
                ),
            ),
        }

    def game(self, principal: MobilePrincipal, game_id: int):
        return self._public_game(self._game(principal, game_id))

    def event(self, principal: MobilePrincipal, event_id: int):
        if "events:read" not in mobile_capabilities(principal):
            raise PermissionDenied("event read capability required")
        event = self.data.scoped_event(principal.person_id, event_id, self.clock())
        if event is None:
            raise NotFound("event not found")
        return self._public_event(event)

    @staticmethod
    def _raise_event_mutation_error(error: Exception) -> None:
        from .portal_data.domain import (
            AuthorizationError,
            ConflictError,
            ValidationError,
        )

        if isinstance(error, AuthorizationError):
            raise PermissionDenied(str(error)) from None
        if isinstance(error, ConflictError):
            raise Conflict(str(error)) from None
        if isinstance(error, ValidationError):
            raise InvalidArgument(str(error)) from None
        raise error

    @staticmethod
    def _event_reply(value: object) -> str:
        if value not in {"attending", "not_attending", "maybe"}:
            raise InvalidArgument("unknown Event attendance reply")
        return str(value)

    def event_attendance_reply(
        self,
        principal: MobilePrincipal,
        event_id: int,
        reply: object,
        apply_all: object,
        key: str,
    ) -> tuple[int, dict, bool]:
        value = self._event_reply(reply)
        if type(apply_all) is not bool:
            raise InvalidArgument("apply_to_activities must be a boolean")
        if not isinstance(key, str) or not 16 <= len(key) <= 200:
            raise InvalidArgument("Idempotency-Key required")
        request_body = {"reply": value, "apply_to_activities": apply_all}

        def response(changed):
            return 200, {
                "event": self.event(principal, event_id),
                "changed": changed,
            }

        def reconcile():
            try:
                state = self.data.event_attendance(
                    principal.person_id, event_id, self.clock()
                )
            except Exception as error:
                self._raise_event_mutation_error(error)
            if state["own_reply"] != value:
                return None
            if apply_all and any(
                item is not None and item["own_reply"] != value
                for item in state["activities"].values()
            ):
                return None
            return response(None)

        def mutation():
            try:
                result = self.data.reply_to_event_attendance(
                    principal.person_id,
                    event_id,
                    value,
                    apply_all,
                    self.clock(),
                )
            except Exception as error:
                self._raise_event_mutation_error(error)
            return response(result["changed"])

        return self.auth.idempotent(
            session_id=principal.session_id,
            person_id=principal.person_id,
            method="PUT",
            route=f"/api/v1/events/event_{event_id}/attendance-reply",
            key_hash=secret_hash(key),
            request_hash=canonical_hash(request_body),
            mutation=mutation,
            reconcile=reconcile,
            now=self.clock(),
        )

    def activity_attendance_reply(
        self,
        principal: MobilePrincipal,
        event_id: int,
        activity_id: int,
        reply: object,
        key: str,
    ) -> tuple[int, dict, bool]:
        value = self._event_reply(reply)
        if not isinstance(key, str) or not 16 <= len(key) <= 200:
            raise InvalidArgument("Idempotency-Key required")
        activity_key = f"activity_{activity_id}"
        request_body = {"reply": value}

        def response(changed):
            return 200, {
                "event": self.event(principal, event_id),
                "activity_id": activity_key,
                "changed": changed,
            }

        def reconcile():
            try:
                state = self.data.event_attendance(
                    principal.person_id, event_id, self.clock()
                )
            except Exception as error:
                self._raise_event_mutation_error(error)
            item = state["activities"].get(activity_id)
            return (
                response(None)
                if item is not None and item["own_reply"] == value
                else None
            )

        def mutation():
            event = self.event(principal, event_id)
            activity = next(
                (item for item in event["activities"] if item["id"] == activity_key),
                None,
            )
            if activity is None:
                raise NotFound("activity not found")
            if activity["linked_game_id"] is not None:
                raise Conflict("linked Game uses Game attendance")
            try:
                result = self.data.reply_to_activity_attendance(
                    principal.person_id,
                    event_id,
                    activity_id,
                    value,
                    self.clock(),
                )
            except Exception as error:
                self._raise_event_mutation_error(error)
            return response(result["changed"])

        return self.auth.idempotent(
            session_id=principal.session_id,
            person_id=principal.person_id,
            method="PUT",
            route=(
                f"/api/v1/events/event_{event_id}/activities/"
                f"activity_{activity_id}/attendance-reply"
            ),
            key_hash=secret_hash(key),
            request_hash=canonical_hash(request_body),
            mutation=mutation,
            reconcile=reconcile,
            now=self.clock(),
        )

    def _game(self, principal: MobilePrincipal, game_id: int):
        game = self.data.scoped_game(principal.person_id, game_id, self.clock())
        if game is None:
            raise NotFound("game not found")
        return game

    @staticmethod
    def _public_game(game: dict) -> dict:
        result = dict(game)
        result["id"] = f"game_{result['id']}"
        start = result.get("start_at")
        if isinstance(start, datetime):
            result["start_at"] = (
                start.astimezone(timezone.utc).isoformat().replace("+00:00", "Z")
            )
        return result

    @staticmethod
    def _public_event(event: dict) -> dict:
        try:
            return project_public_event(event)
        except EventReadContractError as error:
            raise InvalidArgument(str(error)) from None

    def attendance_reply(
        self,
        principal: MobilePrincipal,
        game_id: int,
        reply: int,
        key: str,
        notification,
    ) -> tuple[int, dict, bool]:
        try:
            value = AttendanceReplyValue(reply)
        except ValueError:
            raise InvalidArgument("unknown attendance reply") from None
        game = self._game(principal, game_id)
        request = {"reply": value.value}
        # Officers read the game and reply the same way as from LINE or the portal.
        notification = AttendanceReplyNotification(
            officer_game_label(game["start_at"], game["home_team"], game["away_team"]),
            notification.person_name,
            reply_text_mapping.get(value.legacy_value, str(value.value)),
        )

        def response(changed, updated_at, notification):
            return 200, {
                "game_id": f"game_{game_id}",
                "reply": value.value,
                "changed": changed,
                "updated_at": updated_at.astimezone(timezone.utc)
                .isoformat()
                .replace("+00:00", "Z"),
                "notification": notification,
            }

        def reconcile():
            state = self.data.own_attendance_reply_state(principal.person_id, game_id)
            if state is None or state["reply"] != value.legacy_value:
                return None
            return response(
                None,
                state["updated_at"],
                {
                    "status": "unknown",
                    "code": "attendance_notification_outcome_unknown",
                },
            )

        def mutation():
            result = self.attendance.reply(
                AttendanceReplyCommand(
                    principal.person_id,
                    game_id,
                    value.legacy_value,
                    game["start_at"],
                    notification,
                )
            )
            state = self.data.own_attendance_reply_state(principal.person_id, game_id)
            if state is None or state["reply"] != value.legacy_value:
                raise MobileApiError("saved attendance readback is unavailable")
            return response(
                result.changed,
                state["updated_at"],
                {
                    "status": result.notification_status.value,
                    "code": getattr(result, "notification_error", None),
                },
            )

        return self.auth.idempotent(
            session_id=principal.session_id,
            person_id=principal.person_id,
            method="PUT",
            route=f"/api/v1/games/game_{game_id}/attendance-reply",
            key_hash=secret_hash(key),
            request_hash=canonical_hash(request),
            mutation=mutation,
            reconcile=reconcile,
            now=self.clock(),
        )


# App Review sign-in. Apple reviewers cannot use a team member's LINE account,
# so a long random code (a runtime Secret, set only while a build is in review)
# signs in as one reserved identity. The identity is stored under the existing
# "google" provider: Google subjects are numeric, so this subject cannot collide,
# and no schema change is needed. The first sign-in only creates a pending
# identity; an administrator must link it to a dedicated Basic Person before it
# can open a session, and revoking that identity or removing the code ends access.
REVIEW_LOGIN_PROVIDER = "google"
REVIEW_LOGIN_SUBJECT = "app-review"
REVIEW_LOGIN_AUDIENCE = "app-review-code"
REVIEW_LOGIN_REQUEST_ID = "app-review-code-login"


def review_login_code_is_valid(code: object) -> bool:
    return (
        isinstance(code, str)
        and 32 <= len(code) <= 256
        and code.isascii()
        and code.isprintable()
        and not any(character.isspace() for character in code)
    )


class _ReviewCodeAssertionVerifier:
    """Reachable only through ReviewCodeLoginService after the code matched."""

    def verify(self, assertion, audience, nonce, now):
        return VerifiedAssertion(
            REVIEW_LOGIN_PROVIDER,
            REVIEW_LOGIN_SUBJECT,
            audience,
            None,
            now + timedelta(minutes=5),
        )


class ReviewCodeLoginService:
    def __init__(
        self,
        repository,
        cipher: SuccessorCipher,
        token_codec: HmacAccessTokenCodec,
        code: str,
        *,
        clock: Callable[[], datetime] = utc_now,
        token_factory: Callable[[], str] = lambda: secrets.token_urlsafe(48),
    ):
        if not review_login_code_is_valid(code):
            raise ValueError(
                "review login code must be 32-256 visible ASCII characters"
            )
        self._code_digest = hashlib.sha256(code.encode("ascii")).digest()
        self.repository = repository
        self.auth = MobileAuthService(
            repository,
            _ReviewCodeAssertionVerifier(),
            cipher,
            token_codec,
            audience=REVIEW_LOGIN_AUDIENCE,
            require_nonce=False,
            clock=clock,
            token_factory=token_factory,
        )

    def exchange(
        self, *, code, login_attempt_id, installation_id, platform
    ) -> TokenPair | PendingReviewEnvelope:
        if not (
            isinstance(code, str)
            and len(code) <= 256
            and code.isascii()
            and hmac.compare_digest(
                hashlib.sha256(code.encode("ascii")).digest(), self._code_digest
            )
        ):
            raise AuthenticationError("invalid review code")
        self.repository.ensure_google_link_candidate(
            REVIEW_LOGIN_SUBJECT, REVIEW_LOGIN_REQUEST_ID, self.auth.clock()
        )
        return self.auth.exchange(
            # Fresh per attempt: the exchange ledger rejects replayed assertions.
            assertion="review-code:" + secrets.token_urlsafe(24),
            nonce=None,
            login_attempt_id=login_attempt_id,
            installation_id=installation_id,
            platform=platform,
        )


class PendingReviewService:
    def __init__(
        self,
        lifecycle,
        token_codec: HmacAccessTokenCodec,
        *,
        clock: Callable[[], datetime] = utc_now,
        on_applicant_message: Optional[Callable[[], None]] = None,
        activation=None,
        push_cipher=None,
    ):
        self.lifecycle, self.token_codec, self.clock = lifecycle, token_codec, clock
        self.on_applicant_message = on_applicant_message
        self.activation, self.push_cipher = activation, push_cipher

    def register_activation_push(
        self, identity_id: int, *, installation_id, platform, token
    ) -> dict:
        """Keep this installation's push token for one "account activated" push."""
        if self.activation is None or self.push_cipher is None:
            raise MobileApiError("activation push is unavailable")
        if (
            platform not in {"ios", "android"}
            or not isinstance(installation_id, str)
            or not 16 <= len(installation_id) <= 200
            or not isinstance(token, str)
            or not 32 <= len(token) <= 4096
            or not token.isascii()
            or not token.isprintable()
            or any(character.isspace() for character in token)
        ):
            raise InvalidArgument("device registration is malformed")
        from .portal_data.activation_push import (
            ActivationIdentityNotPending,
            ActivationPushUnavailable,
        )

        try:
            self.activation.register(
                identity_id,
                installation_id_hash=secret_hash(installation_id),
                platform=platform,
                token_hash=secret_hash(token),
                token_ciphertext=self.push_cipher.encrypt(token),
                now=self.clock(),
            )
        except ActivationPushUnavailable:
            raise MobileApiError("activation push is unavailable") from None
        except ActivationIdentityNotPending:
            raise AuthenticationError(
                "review unavailable; repeat normal authentication"
            ) from None
        return {"status": "registered"}

    def authenticate(self, token: str) -> int:
        identity_id = self.token_codec.verify_review(token, self.clock())
        if self.lifecycle.identity_status_for_id(identity_id) != "pending":
            raise AuthenticationError("review expired; repeat normal authentication")
        return identity_id

    def status(self, identity_id: int) -> dict:
        if self.lifecycle.identity_status_for_id(identity_id) != "pending":
            raise AuthenticationError(
                "review unavailable; repeat normal authentication"
            )
        messages = self.lifecycle.review_messages(identity_id)
        return {
            "status": "pending",
            "messages": [
                {
                    "id": f"message_{message.id}",
                    "sender": message.sender_role,
                    "body": "" if message.redacted else (message.body or ""),
                    "created_at": message.created_at.astimezone(timezone.utc)
                    .isoformat()
                    .replace("+00:00", "Z"),
                    "redacted": bool(message.redacted),
                }
                for message in messages
            ],
        }

    def append(self, identity_id: int, body: str, key: str) -> dict:
        if not isinstance(key, str) or not 16 <= len(key) <= 200:
            raise InvalidArgument("Idempotency-Key required")
        try:
            self.lifecycle.post_review_message(
                identity_id,
                body,
                f"mobile-review-{secret_hash(str(identity_id) + ':' + key)}",
                now=self.clock(),
            )
        except Exception as error:
            from .portal_data.domain import (
                AuthorizationError,
                ConflictError,
                ValidationError,
            )

            if isinstance(error, AuthorizationError):
                raise AuthenticationError(
                    "review unavailable; repeat normal authentication"
                ) from None
            if isinstance(error, ConflictError):
                raise Conflict(str(error)) from None
            if isinstance(error, ValidationError):
                raise InvalidArgument(str(error)) from None
            raise
        if self.on_applicant_message is not None:
            # Best effort: the message and its App alert are already stored.
            try:
                self.on_applicant_message()
            except Exception as error:
                logger.warning(
                    "applicant message alert failed: %s", type(error).__name__
                )
        return self.status(identity_id)
