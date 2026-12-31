"""Officer publishing contracts with durable in-app history and inert delivery seams."""

from __future__ import annotations

import hmac
from datetime import datetime
from typing import Callable

from .mobile_api import (
    IdempotencyConflict,
    InvalidArgument,
    MobileApiError,
    MobilePrincipal,
    PermissionDenied,
    canonical_hash,
    mobile_capabilities,
    secret_hash,
    utc_now,
)

PUBLISH_CAPABILITY = "notifications:publish"
PUBLISH_TYPES = {
    "individual": "officer_personal",
    "game": "officer_game_broadcast",
    "team": "officer_team_broadcast",
}
MAX_RECIPIENTS = 500
# Reply rate for the individual picker uses the same window as the report.
RECIPIENT_HISTORY_GAMES = 12
# Statuses an installation may report.
PUSH_PERMISSION_STATUSES = ("granted", "denied", "not_determined", "unsupported")
# "line" turns the App-first choice off; "later" only postpones the question.
PREFERENCE_CHOICES = ("app_first", "line", "later")
# Officer list order: who needs follow-up first, reachable players last.
PUSH_PERMISSION_ORDER = (
    "denied",
    "not_determined",
    "unreported",
    "unsupported",
    "granted",
)


class RejectingDeliveryAdapter:
    """The only runtime-safe provider seam until a later task provisions one."""

    def deliver(self, _delivery: dict) -> dict:
        return {
            "status": "failed",
            "error_code": "provider_not_configured",
            "retryable": True,
        }


FCM_TOKEN_MAX_LENGTH = 4096


class NotificationPreferenceService:
    """A person's own choice of where game invitations should reach them."""

    def __init__(self, repository, *, clock: Callable[[], datetime] = utc_now):
        self.repository, self.clock = repository, clock

    def get(self, principal: MobilePrincipal) -> dict:
        return self._answer(
            lambda: self.repository.get(principal.person_id, self.clock())
        )

    def choose(self, principal: MobilePrincipal, choice) -> dict:
        if not isinstance(choice, str) or choice not in PREFERENCE_CHOICES:
            raise InvalidArgument("notification preference is malformed")
        return self._answer(
            lambda: self.repository.choose(principal.person_id, choice, self.clock())
        )

    @staticmethod
    def _answer(read) -> dict:
        from .portal_data.notification_preference import (
            NotificationPreferenceUnavailable,
        )

        try:
            preference = read()
        except NotificationPreferenceUnavailable:
            raise MobileApiError("notification preference is unavailable") from None
        return {
            "app_first": preference.app_first,
            "app_reachable": preference.app_reachable,
            "should_ask": preference.should_ask,
        }


class AttendancePauseService:
    """A person's own switch for attendance reminders."""

    def __init__(self, repository, *, clock: Callable[[], datetime] = utc_now):
        self.repository, self.clock = repository, clock

    def get(self, principal: MobilePrincipal) -> dict:
        return self._answer(lambda: self.repository.get(principal.person_id))

    def choose(self, principal: MobilePrincipal, paused) -> dict:
        if type(paused) is not bool:
            raise InvalidArgument("paused must be a boolean")
        return self._answer(
            lambda: self.repository.choose(principal.person_id, paused, self.clock())
        )

    @staticmethod
    def _answer(read) -> dict:
        from .portal_data.attendance_pause import AttendancePauseUnavailable

        try:
            return {"paused": read()}
        except AttendancePauseUnavailable:
            raise MobileApiError("attendance pause is unavailable") from None


class NotificationPublishingService:
    def __init__(
        self,
        repository,
        *,
        clock: Callable[[], datetime] = utc_now,
        push_cipher=None,
        preferences=None,
    ):
        self.repository, self.clock = repository, clock
        # Adds how many players chose the App to the officer overview.
        self.preferences = preferences
        # FCM registration is accepted only when a token cipher is configured.
        self.push_cipher = push_cipher

    @staticmethod
    def _authorize(principal: MobilePrincipal) -> None:
        if PUBLISH_CAPABILITY not in mobile_capabilities(principal):
            raise PermissionDenied("notification publishing capability required")

    @staticmethod
    def _bounded_text(value, minimum: int, maximum: int, field: str) -> str:
        if not isinstance(value, str) or value != value.strip():
            raise InvalidArgument(f"{field} is malformed")
        if not minimum <= len(value) <= maximum or not value.isprintable():
            raise InvalidArgument(f"{field} is malformed")
        return value

    @staticmethod
    def _positive_identifier(value, prefix: str, field: str) -> int:
        if not isinstance(value, str) or not value.startswith(prefix):
            raise InvalidArgument(f"{field} is malformed")
        suffix = value[len(prefix) :]
        if not suffix.isascii() or not suffix.isdigit() or suffix.startswith("0"):
            raise InvalidArgument(f"{field} is malformed")
        parsed = int(suffix)
        if parsed > 9_223_372_036_854_775_807:
            raise InvalidArgument(f"{field} is malformed")
        return parsed

    @staticmethod
    def _game_identifier(value) -> int:
        if not isinstance(value, str) or not value.startswith("game_"):
            raise InvalidArgument("game_id is malformed")
        suffix = value[5:]
        try:
            parsed = int(suffix)
        except (TypeError, ValueError):
            raise InvalidArgument("game_id is malformed") from None
        if (
            parsed < -9_223_372_036_854_775_808
            or parsed > 9_223_372_036_854_775_807
            or parsed == 0
            or str(parsed) != suffix
        ):
            raise InvalidArgument("game_id is malformed")
        return parsed

    @classmethod
    def _draft(cls, value: dict) -> dict:
        if not isinstance(value, dict) or set(value) != {
            "type",
            "title",
            "body",
            "audience",
            "destination",
        }:
            raise InvalidArgument("notification draft is malformed")
        audience = value["audience"]
        if not isinstance(audience, dict) or "type" not in audience:
            raise InvalidArgument("audience is malformed")
        audience_type = audience["type"]
        if audience_type not in PUBLISH_TYPES or value["type"] != PUBLISH_TYPES.get(
            audience_type
        ):
            raise InvalidArgument("notification type does not match audience")
        if audience_type == "individual":
            if set(audience) != {"type", "person_id"}:
                raise InvalidArgument("audience is malformed")
            normalized_audience = {
                "type": audience_type,
                "person_id": cls._positive_identifier(
                    audience["person_id"], "person_", "person_id"
                ),
            }
        elif audience_type == "game":
            if set(audience) != {"type", "game_id"}:
                raise InvalidArgument("audience is malformed")
            normalized_audience = {
                "type": audience_type,
                "game_id": cls._game_identifier(audience["game_id"]),
            }
        else:
            if set(audience) != {"type"}:
                raise InvalidArgument("audience is malformed")
            normalized_audience = {"type": audience_type}

        destination = value["destination"]
        if not isinstance(destination, dict) or destination.get("type") not in {
            "notification",
            "game",
        }:
            raise InvalidArgument("destination is malformed")
        if destination["type"] == "notification":
            if set(destination) != {"type"}:
                raise InvalidArgument("destination is malformed")
            normalized_destination = {"type": "notification"}
        else:
            if set(destination) != {"type", "game_id"}:
                raise InvalidArgument("destination is malformed")
            normalized_destination = {
                "type": "game",
                "game_id": cls._game_identifier(destination["game_id"]),
            }
            if audience_type == "game" and (
                normalized_destination["game_id"] != normalized_audience["game_id"]
            ):
                raise InvalidArgument("game destination does not match audience")

        return {
            "type": value["type"],
            "title": cls._bounded_text(value["title"], 1, 120, "title"),
            "body": cls._bounded_text(value["body"], 1, 500, "body"),
            "audience": normalized_audience,
            "destination": normalized_destination,
        }

    def _preview(
        self, principal: MobilePrincipal, draft: dict
    ) -> tuple[dict, tuple[int, ...]]:
        self._authorize(principal)
        normalized = self._draft(draft)
        if normalized["destination"][
            "type"
        ] == "game" and not self.repository.notification_game_exists(
            normalized["destination"]["game_id"]
        ):
            raise InvalidArgument("game destination is unavailable")
        recipients = tuple(
            sorted(
                set(
                    self.repository.expand_notification_recipients(
                        normalized["audience"], self.clock()
                    )
                )
            )
        )
        if (
            not recipients
            or len(recipients) > MAX_RECIPIENTS
            or any(
                type(person_id) is not int or person_id <= 0 for person_id in recipients
            )
        ):
            raise InvalidArgument("recipient expansion is empty or outside bounds")
        revision = canonical_hash({"draft": normalized, "recipient_ids": recipients})
        return (
            {
                "draft": normalized,
                "recipient_count": len(recipients),
                "revision": revision,
                "confirmation_text": f"PUBLISH {len(recipients)}",
            },
            recipients,
        )

    def preview(self, principal: MobilePrincipal, draft: dict) -> dict:
        preview, _recipients = self._preview(principal, draft)
        return preview

    def confirm(
        self,
        principal: MobilePrincipal,
        draft: dict,
        *,
        preview_revision: str,
        typed_confirmation: str,
        idempotency_key: str,
    ) -> dict:
        preview, recipients = self._preview(principal, draft)
        if not isinstance(preview_revision, str) or not hmac.compare_digest(
            preview_revision, preview["revision"]
        ):
            raise IdempotencyConflict("notification preview revision changed")
        if typed_confirmation != preview["confirmation_text"]:
            raise InvalidArgument("typed confirmation does not match preview")
        if (
            not isinstance(idempotency_key, str)
            or not 16 <= len(idempotency_key) <= 200
        ):
            raise InvalidArgument("Idempotency-Key required")
        now = self.clock()
        result = self.repository.commit_notification_publish(
            session_id=principal.session_id,
            actor_person_id=principal.person_id,
            key_hash=secret_hash(idempotency_key),
            request_hash=canonical_hash(
                {
                    "draft": preview["draft"],
                    "preview_revision": preview_revision,
                    "typed_confirmation": typed_confirmation,
                }
            ),
            draft=preview["draft"],
            preview_revision=preview_revision,
            recipient_ids=recipients,
            now=now,
        )
        return {
            **result,
            "notification_id": f"notification_{result['notification_id']}",
        }

    def register_device(
        self,
        principal: MobilePrincipal,
        *,
        installation_id: str,
        platform: str,
        provider: str,
        token: str,
    ) -> dict:
        if provider == "fcm" and self.push_cipher is not None:
            return self._register_fcm_device(
                principal,
                installation_id=installation_id,
                platform=platform,
                token=token,
            )
        if platform not in {"ios", "android"} or provider != "fake":
            raise InvalidArgument("fake device registration required")
        if (
            not isinstance(installation_id, str)
            or not 16 <= len(installation_id) <= 200
            or not isinstance(token, str)
            or not 32 <= len(token) <= 500
            or not token.startswith("fake-device-token-")
        ):
            raise InvalidArgument("fake device registration is malformed")
        result = self.repository.register_fake_device(
            person_id=principal.person_id,
            session_id=principal.session_id,
            installation_id_hash=secret_hash(installation_id),
            platform=platform,
            token_hash=secret_hash(token),
            now=self.clock(),
        )
        return {
            "registration_id": f"device_{result['registration_id']}",
            "status": result["status"],
        }

    def _register_fcm_device(
        self, principal: MobilePrincipal, *, installation_id, platform, token
    ) -> dict:
        if (
            platform not in {"ios", "android"}
            or not isinstance(installation_id, str)
            or not 16 <= len(installation_id) <= 200
            or not isinstance(token, str)
            or not 32 <= len(token) <= FCM_TOKEN_MAX_LENGTH
            or not token.isascii()
            or not token.isprintable()
            or any(character.isspace() for character in token)
        ):
            raise InvalidArgument("device registration is malformed")
        result = self.repository.register_fcm_device(
            person_id=principal.person_id,
            session_id=principal.session_id,
            installation_id_hash=secret_hash(installation_id),
            platform=platform,
            token_hash=secret_hash(token),
            token_ciphertext=self.push_cipher.encrypt(token),
            now=self.clock(),
        )
        return {
            "registration_id": f"device_{result['registration_id']}",
            "status": result["status"],
        }

    def revoke_device(
        self, principal: MobilePrincipal, *, installation_id: str
    ) -> dict:
        if (
            not isinstance(installation_id, str)
            or not 16 <= len(installation_id) <= 200
        ):
            raise InvalidArgument("installation_id is malformed")
        changed = self.repository.revoke_fake_device(
            person_id=principal.person_id,
            session_id=principal.session_id,
            installation_id_hash=secret_hash(installation_id),
            now=self.clock(),
        )
        return {"status": "revoked", "changed": changed}

    def report_push_permission(
        self, principal: MobilePrincipal, *, installation_id, platform, status
    ) -> dict:
        if (
            not isinstance(installation_id, str)
            or not 16 <= len(installation_id) <= 200
            or platform not in {"ios", "android"}
            or status not in PUSH_PERMISSION_STATUSES
        ):
            raise InvalidArgument("push permission report is malformed")
        return self.repository.record_push_permission(
            person_id=principal.person_id,
            session_id=principal.session_id,
            installation_id_hash=secret_hash(installation_id),
            platform=platform,
            status=status,
            now=self.clock(),
        )

    def recipient_directory(self, principal: MobilePrincipal) -> dict:
        """People an officer can notify one by one, most responsive first."""
        self._authorize(principal)
        directory = self.repository.notification_recipient_directory(
            self.clock(), RECIPIENT_HISTORY_GAMES
        )
        total = directory["history_games"]
        players = [
            {
                "person_id": f"person_{row['person_id']}",
                "display_name": row["name"],
                "observed_replies": row["replied"],
                "observed_games": total,
                "response_rate": round(row["replied"] * 100 / total) if total else None,
            }
            for row in directory["players"]
        ]
        players.sort(
            key=lambda player: (
                -(player["response_rate"] or 0),
                player["display_name"].casefold(),
                player["person_id"],
            )
        )
        return {"history_games": total, "players": players}

    def push_permission_overview(self, principal: MobilePrincipal) -> dict:
        """Each player's most recently active phone, for officer follow-up."""
        self._authorize(principal)
        now = self.clock()
        players = []
        rows = self.repository.push_permission_overview(now)
        for row in rows:
            # The phone that reported last is the one in use; older phones
            # may be retired and should not count as reachable.
            latest = max(row["reports"], key=lambda report: report[1], default=None)
            summary = "unreported" if latest is None else latest[0]
            players.append(
                {
                    "person_id": f"person_{row['person_id']}",
                    "display_name": row["display_name"],
                    "status": summary,
                    "last_reported_at": (
                        None if latest is None else latest[1].isoformat()
                    ),
                }
            )
        players.sort(
            key=lambda player: (
                PUSH_PERMISSION_ORDER.index(player["status"]),
                player["display_name"],
            )
        )
        counts = {status: 0 for status in PUSH_PERMISSION_ORDER}
        for player in players:
            counts[player["status"]] += 1
        return {
            "generated_at": now.isoformat(),
            "counts": counts,
            "app_first": (
                None
                if self.preferences is None
                else self.preferences.app_first_summary(
                    [row["person_id"] for row in rows], now
                )
            ),
            "players": players,
        }

    def reject_delivery(self, delivery_id: int) -> dict:
        if type(delivery_id) is not int or delivery_id <= 0:
            raise InvalidArgument("delivery_id is malformed")
        return self.repository.attempt_rejecting_delivery(
            delivery_id=delivery_id,
            adapter=RejectingDeliveryAdapter(),
            now=self.clock(),
        )
