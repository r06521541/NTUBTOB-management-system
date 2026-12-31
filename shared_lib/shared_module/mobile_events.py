"""Officer event management for the mobile API.

Every write goes through the same audited Portal repository the Web Portal
uses (``PostgresTeamPortalRepository``), which decides who may manage events
(officer, or an administrator on the allowlist). This module only parses
mobile requests, maps domain errors and projects bounded responses.
"""

from __future__ import annotations

import logging
from datetime import datetime, timezone
from typing import Callable

from .attendance_reply import officer_game_label
from .mobile_api import (
    Conflict,
    InvalidArgument,
    MobileApiError,
    MobilePrincipal,
    PermissionDenied,
)

EVENT_MANAGER_LEVELS = frozenset({"officer", "admin"})
MOVE_DIRECTIONS = frozenset({"up", "down"})


def _key(prefix: str, value: str) -> int:
    if not isinstance(value, str) or not value.startswith(prefix):
        raise InvalidArgument(f"{prefix.rstrip('_')} id is malformed")
    digits = value[len(prefix) :]
    if not digits.isascii() or not digits.isdecimal() or digits.startswith("0"):
        raise InvalidArgument(f"{prefix.rstrip('_')} id is malformed")
    number = int(digits)
    if not 1 <= number <= 9_223_372_036_854_775_807:
        raise InvalidArgument(f"{prefix.rstrip('_')} id is malformed")
    return number


def _text(body: dict, name: str) -> str:
    value = body.get(name)
    if not isinstance(value, str):
        raise InvalidArgument(f"{name} is required")
    return value


def _instant(body: dict, name: str, *, required: bool = True) -> datetime | None:
    """ISO 8601 instant that carries its own offset."""
    value = body.get(name)
    if value is None and not required:
        return None
    if not isinstance(value, str) or len(value) > 40:
        raise InvalidArgument(f"{name} must be an ISO 8601 time with offset")
    try:
        parsed = datetime.fromisoformat(value.replace("Z", "+00:00"))
    except ValueError:
        raise InvalidArgument(f"{name} must be an ISO 8601 time with offset") from None
    if parsed.tzinfo is None:
        raise InvalidArgument(f"{name} must be an ISO 8601 time with offset")
    return parsed


def _version(body: dict) -> int:
    value = body.get("expected_version")
    if type(value) is not int or value < 1:
        raise InvalidArgument("expected_version is required")
    return value


def _eligibility(body: dict) -> list[str]:
    value = body.get("eligibility")
    if (
        not isinstance(value, list)
        or not 1 <= len(value) <= 4
        or any(not isinstance(item, str) for item in value)
    ):
        raise InvalidArgument("eligibility must list one to four qualifications")
    return value


def _game_ids(body: dict, name: str) -> tuple[int, ...]:
    value = body.get(name, [])
    if not isinstance(value, list) or len(value) > 20:
        raise InvalidArgument(f"{name} must list at most 20 games")
    return tuple(sorted({_key("game_", item) for item in value}))


def _utc(value: datetime | None) -> str | None:
    if value is None:
        return None
    if value.tzinfo is None:
        value = value.replace(tzinfo=timezone.utc)
    return value.astimezone(timezone.utc).isoformat().replace("+00:00", "Z")


def _project(event: dict) -> dict:
    return {
        "event_id": f"event_{event['id']}",
        "title": event["title"],
        "event_type": event["event_type"],
        "status": event["status"],
        "start_at": _utc(event["start_at"]),
        "end_at": _utc(event["end_at"]),
        "published_at": _utc(event["published_at"]),
        "version": event["version"],
        "eligibility": sorted(event["eligibility"]),
        "activities": [
            {
                "activity_id": f"activity_{activity['id']}",
                "title": activity["title"],
                "activity_type": activity["activity_type"],
                "start_at": _utc(activity["start_at"]),
                "end_at": _utc(activity["end_at"]),
                "linked_game_id": (
                    f"game_{activity['game_id']}"
                    if activity.get("game_id") is not None
                    else None
                ),
                "cancellable_friendly": bool(activity.get("cancellable_friendly")),
            }
            for activity in sorted(
                event["activities"], key=lambda item: (item["position"], item["id"])
            )
        ],
    }


class EventManagementService:
    def __init__(
        self, events, *, notify_officers: Callable[[str], object] | None = None
    ):
        self.events = events
        self._notify_officers = notify_officers

    @staticmethod
    def _require_manager(principal: MobilePrincipal) -> int:
        # A cheap first gate; the repository makes the real decision.
        if principal.access_level not in EVENT_MANAGER_LEVELS:
            raise PermissionDenied("event manager required")
        return principal.person_id

    @staticmethod
    def _call(operation):
        try:
            return operation()
        except MobileApiError:
            raise
        except Exception as error:
            if "shared_module.portal_data" not in error.__class__.__module__:
                raise
            name = error.__class__.__name__
            if name == "AuthorizationError":
                raise PermissionDenied("event manager required") from None
            if name == "ValidationError":
                raise InvalidArgument(str(error)) from None
            if name == "ConflictError":
                raise Conflict(str(error)) from None
            raise

    def _event(self, actor: int, event_id: int) -> dict:
        return {
            "event": _project(
                self._call(lambda: self.events.managed_event(actor, event_id))
            )
        }

    # -- reads -----------------------------------------------------------

    def list(self, principal: MobilePrincipal) -> dict:
        actor = self._require_manager(principal)
        events = self._call(lambda: self.events.managed_events(actor))
        return {"events": [_project(event) for event in events]}

    def get(self, principal: MobilePrincipal, event_key: str) -> dict:
        actor = self._require_manager(principal)
        return self._event(actor, _key("event_", event_key))

    # -- event writes ----------------------------------------------------

    def create(self, principal: MobilePrincipal, body: dict) -> dict:
        actor = self._require_manager(principal)
        title = _text(body, "title")
        event_type = _text(body, "event_type")
        start_at = _instant(body, "start_at")
        end_at = _instant(body, "end_at", required=False)
        eligibility = _eligibility(body)
        event_id = self._call(
            lambda: self.events.create_event(
                actor, title, event_type, start_at, eligibility, end_at
            )
        )
        return self._event(actor, event_id)

    def update(self, principal: MobilePrincipal, event_key: str, body: dict) -> dict:
        actor = self._require_manager(principal)
        event_id = _key("event_", event_key)
        title = _text(body, "title")
        event_type = _text(body, "event_type")
        start_at = _instant(body, "start_at")
        end_at = _instant(body, "end_at", required=False)
        eligibility = _eligibility(body)
        version = _version(body)
        request_id = _text(body, "request_id")
        self._call(
            lambda: self.events.update_event(
                actor,
                event_id,
                title,
                event_type,
                start_at,
                end_at,
                eligibility,
                version,
                request_id,
            )
        )
        return self._event(actor, event_id)

    def delete_draft(self, principal: MobilePrincipal, event_key: str) -> None:
        actor = self._require_manager(principal)
        event_id = _key("event_", event_key)
        self._call(lambda: self.events.delete_draft_event(actor, event_id))

    def publish(self, principal: MobilePrincipal, event_key: str, body: dict) -> dict:
        actor = self._require_manager(principal)
        event_id = _key("event_", event_key)
        request_id = _text(body, "request_id")
        self._call(lambda: self.events.publish_event(actor, event_id, request_id))
        return self._event(actor, event_id)

    def cancel(self, principal: MobilePrincipal, event_key: str, body: dict) -> dict:
        actor = self._require_manager(principal)
        event_id = _key("event_", event_key)
        request_id = _text(body, "request_id")
        game_ids = _game_ids(body, "cancel_game_ids")
        result = self._call(
            lambda: self.events.cancel_event(actor, event_id, request_id, game_ids)
        )
        self._tell_officers(principal, result.get("cancelled_games", ()))
        return self._event(actor, event_id)

    def _tell_officers(self, principal: MobilePrincipal, games) -> None:
        """The same Discord notice the Portal sends for a cancelled game."""
        if self._notify_officers is None:
            return
        for game in games:
            label = officer_game_label(
                game["start_at"], game["home_team"], game["away_team"]
            )
            try:
                self._notify_officers(
                    f"【比賽取消】{principal.display_name}取消了 {label}，"
                    "已發過邀請的話會自動通知隊員。"
                )
            except Exception as error:
                # The games are already cancelled; a lost notice must not make
                # the App retry.
                logging.warning(
                    "game_cancellation_notice_failed error=%s",
                    error.__class__.__name__,
                )

    # -- activity writes -------------------------------------------------

    def add_activity(
        self, principal: MobilePrincipal, event_key: str, body: dict
    ) -> dict:
        actor = self._require_manager(principal)
        event_id = _key("event_", event_key)
        title = _text(body, "title")
        activity_type = _text(body, "activity_type")
        start_at = _instant(body, "start_at")
        end_at = _instant(body, "end_at", required=False)
        request_id = _text(body, "request_id")
        self._call(
            lambda: self.events.add_activity(
                actor, event_id, title, activity_type, start_at, end_at, request_id
            )
        )
        return self._event(actor, event_id)

    def add_game(self, principal: MobilePrincipal, event_key: str, body: dict) -> dict:
        """Put an existing game into the event."""
        actor = self._require_manager(principal)
        event_id = _key("event_", event_key)
        game_id = _key("game_", _text(body, "game_id"))
        request_id = _text(body, "request_id")
        self._call(
            lambda: self.events.add_game_activity(actor, event_id, game_id, request_id)
        )
        return self._event(actor, event_id)

    def update_activity(
        self,
        principal: MobilePrincipal,
        event_key: str,
        activity_key: str,
        body: dict,
    ) -> dict:
        actor = self._require_manager(principal)
        event_id = _key("event_", event_key)
        activity_id = _key("activity_", activity_key)
        title = _text(body, "title")
        activity_type = _text(body, "activity_type")
        start_at = _instant(body, "start_at")
        end_at = _instant(body, "end_at", required=False)
        request_id = _text(body, "request_id")
        self._call(
            lambda: self.events.update_activity(
                actor,
                event_id,
                activity_id,
                title,
                activity_type,
                start_at,
                end_at,
                request_id,
            )
        )
        return self._event(actor, event_id)

    def change_activity(
        self,
        principal: MobilePrincipal,
        event_key: str,
        activity_key: str,
        body: dict,
    ) -> dict:
        """Delete an activity, or move it one place up or down."""
        actor = self._require_manager(principal)
        event_id = _key("event_", event_key)
        activity_id = _key("activity_", activity_key)
        action = _text(body, "action")
        request_id = _text(body, "request_id")
        if action == "delete":
            self._call(
                lambda: self.events.delete_activity(
                    actor, event_id, activity_id, request_id=request_id
                )
            )
        elif action in MOVE_DIRECTIONS:
            self._call(
                lambda: self.events.move_activity(
                    actor, event_id, activity_id, action, request_id=request_id
                )
            )
        else:
            raise InvalidArgument("action must be delete, up or down")
        return self._event(actor, event_id)

    # -- notification ----------------------------------------------------

    def preview_notification(self, principal: MobilePrincipal, event_key: str) -> dict:
        actor = self._require_manager(principal)
        event_id = _key("event_", event_key)
        preview = self._call(
            lambda: self.events.preview_event_notification(actor, event_id)
        )
        return {
            "notification_type": preview["notification_type"],
            "recipient_count": preview["recipient_count"],
            "revision": preview["revision"],
            "confirmation_text": preview["confirmation_text"],
        }

    def confirm_notification(
        self, principal: MobilePrincipal, event_key: str, body: dict
    ) -> dict:
        actor = self._require_manager(principal)
        event_id = _key("event_", event_key)
        notification_type = _text(body, "notification_type")
        revision = _text(body, "preview_revision")
        typed = _text(body, "typed_confirmation")
        request_id = _text(body, "request_id")
        result = self._call(
            lambda: self.events.confirm_event_notification(
                actor,
                event_id,
                notification_type=notification_type,
                preview_revision=revision,
                typed_confirmation=typed,
                request_id=request_id,
            )
        )
        return {
            "recipient_count": result["recipient_count"],
            "replayed": bool(result.get("replayed", False)),
        }
