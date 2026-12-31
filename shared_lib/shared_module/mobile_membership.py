"""Administrator membership management for the mobile API.

The mobile API decides who is an administrator exactly like the Web Portal:
the same authority mode and allowlist, resolved per request. Every write goes
through the existing audited Portal repositories; this module only parses
mobile requests, maps domain errors and projects bounded responses.
"""

from __future__ import annotations

from datetime import date, datetime, time, timedelta, timezone
from typing import Callable

from .mobile_api import (
    Conflict,
    InvalidArgument,
    MobileApiError,
    MobilePrincipal,
    PermissionDenied,
)
from .settings import local_timezone

MANAGED_QUALIFICATIONS = frozenset({"affiliate", "staff"})
GUEST_ACTIONS = frozenset({"grant", "extend", "revoke"})


class MembershipMaintenanceUnavailable(MobileApiError):
    code = "maintenance_unavailable"


def parse_admin_member_ids(value: str | None) -> frozenset[int]:
    """Same comma-separated Member id allowlist the Web Portal reads."""
    ids = set()
    for part in (value or "").split(","):
        part = part.strip()
        if part.isascii() and part.isdecimal() and int(part) > 0:
            ids.add(int(part))
    return frozenset(ids)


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


def _text(body: dict, name: str, *, required: bool = True) -> str | None:
    value = body.get(name)
    if value is None and not required:
        return None
    if not isinstance(value, str):
        raise InvalidArgument(f"{name} is required")
    return value


def _local_day(body: dict, name: str, *, end: bool = False) -> datetime | None:
    """Asia/Taipei calendar day; an end day includes that whole day."""
    value = body.get(name)
    if value is None:
        return None
    if not isinstance(value, str):
        raise InvalidArgument(f"{name} must be a YYYY-MM-DD date")
    try:
        day = date.fromisoformat(value)
    except ValueError:
        raise InvalidArgument(f"{name} must be a YYYY-MM-DD date") from None
    if end:
        day += timedelta(days=1)
    return datetime.combine(day, time(), tzinfo=local_timezone)


def _utc(value: datetime | None) -> str | None:
    return (
        None
        if value is None
        else value.astimezone(timezone.utc).isoformat().replace("+00:00", "Z")
    )


def _state(qualification: dict, now: datetime) -> str:
    if qualification["status"] != "active":
        return "revoked"
    if qualification["valid_from"] is not None and qualification["valid_from"] > now:
        return "scheduled"
    if qualification["valid_until"] is not None and qualification["valid_until"] <= now:
        return "expired"
    return "active"


class MembershipAdminService:
    def __init__(
        self,
        identity,
        guests,
        *,
        identity_writes_enabled: Callable[[], bool] = lambda: False,
        clock: Callable[[], datetime] | None = None,
    ):
        self.identity = identity
        self.guests = guests
        self.identity_writes_enabled = identity_writes_enabled
        self.clock = clock or (lambda: datetime.now(timezone.utc))

    # -- authority -------------------------------------------------------

    def _is_admin(self, principal: MobilePrincipal) -> bool:
        if self.identity is None:
            return False
        try:
            resolved = self.identity.resolve_principal_by_ids(
                principal.identity_id, principal.person_id
            )
            return (
                resolved is not None
                and self.identity.web_role_for_principal(resolved) == "admin"
            )
        except Exception:
            # Unknown authority state is never treated as administrator.
            return False

    def _require_admin(self, principal: MobilePrincipal) -> None:
        if not self._is_admin(principal):
            raise PermissionDenied("administrator required")

    def access(self, principal: MobilePrincipal) -> dict:
        return {"admin": self._is_admin(principal)}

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
                raise PermissionDenied("administrator required") from None
            if name == "ValidationError":
                raise InvalidArgument(str(error)) from None
            if name == "ConflictError":
                raise Conflict(str(error)) from None
            if name == "AttendancePauseUnavailable":
                raise MobileApiError("attendance pause is unavailable") from None
            raise

    # -- reads -----------------------------------------------------------

    def directory(self, principal: MobilePrincipal) -> dict:
        self._require_admin(principal)
        dashboard = self._call(
            lambda: self.identity.admin_dashboard(principal.person_id)
        )
        now = self.clock()
        people = []
        for person in dashboard["people"]:
            member = person.get("member")
            name = (
                (member or {}).get("name")
                or person.get("formal_name")
                or person["display_name"]
            )
            people.append(
                {
                    "person_id": f"person_{person['person_id']}",
                    "name": name,
                    "display_name": person["display_name"],
                    "status": person["status"],
                    "access_level": person["access_level"],
                    "member": person.get("member_id") is not None,
                    "attendance_paused": bool(person.get("attendance_paused")),
                    "qualifications": [
                        {
                            "qualification": item["name"],
                            "state": _state(item, now),
                            "valid_from": _utc(item["valid_from"]),
                            "valid_until": _utc(item["valid_until"]),
                            "version": item.get("version"),
                        }
                        for item in person["qualifications"]
                    ],
                }
            )
        people.sort(key=lambda item: (item["status"] != "active", item["name"]))
        pending = [
            {
                "identity_id": f"identity_{item['identity_id']}",
                "provider": item["provider"],
                "nickname": item["nickname"],
                "last_activity_at": _utc(item["last_activity_at"]),
                "stale": bool(item["stale"]),
            }
            for item in dashboard["identities"]
            if item["identity_status"] == "pending" and not item.get("ignored")
        ]
        return {
            "people": people,
            "pending_identities": pending,
            "member_targets": self._member_targets(dashboard),
            "identity_writes_enabled": bool(self.identity_writes_enabled()),
        }

    @staticmethod
    def _member_targets(dashboard: dict) -> list[dict]:
        """Existing Member people an applicant may be linked to (as on the web)."""
        return [
            {
                "member_id": person["member_id"],
                "name": (person.get("member") or {}).get("name")
                or person.get("formal_name")
                or person["display_name"],
            }
            for person in dashboard["people"]
            if type(person.get("member_id")) is int
            and person["member_id"] > 0
            and person.get("status") in {"active", "inactive"}
        ]

    def review_messages(self, principal: MobilePrincipal, identity_key: str) -> dict:
        """The conversation with one pending applicant, oldest first."""
        self._require_admin(principal)
        identity_id = _key("identity_", identity_key)
        messages = self._call(lambda: self.identity.review_messages(identity_id))
        return {
            "identity_id": f"identity_{identity_id}",
            "messages": [
                {
                    "id": f"message_{message.id}",
                    "sender": message.sender_role,
                    "body": "" if message.redacted else (message.body or ""),
                    "created_at": _utc(message.created_at),
                    "redacted": bool(message.redacted),
                }
                for message in messages
            ],
        }

    # -- writes ----------------------------------------------------------

    def reply_to_applicant(
        self, principal: MobilePrincipal, identity_key: str, body: dict
    ) -> dict:
        self._require_admin(principal)
        if not self.identity_writes_enabled():
            raise MembershipMaintenanceUnavailable(
                "identity maintenance is not enabled"
            )
        identity_id = _key("identity_", identity_key)
        message = _text(body, "body")
        request_id = _text(body, "request_id")
        if not 8 <= len(request_id) <= 80:
            raise InvalidArgument("request_id is required")
        try:
            self._call(
                lambda: self.identity.post_review_message(
                    identity_id,
                    message,
                    f"mobile-admin-review-{request_id}",
                    actor_person_id=principal.person_id,
                )
            )
        except Conflict as error:
            # A retried send that already landed is a success.
            if "already applied" not in str(error):
                raise
        return self.review_messages(principal, identity_key)

    def change_attendance_pause(
        self, principal: MobilePrincipal, person_key: str, body: dict
    ) -> dict:
        self._require_admin(principal)
        person_id = _key("person_", person_key)
        paused = body.get("paused")
        if type(paused) is not bool:
            raise InvalidArgument("paused must be a boolean")
        self._call(
            lambda: self.identity.set_attendance_pause(
                principal.person_id, person_id, paused
            )
        )
        return {"person_id": f"person_{person_id}", "paused": paused}

    def change_qualification(
        self, principal: MobilePrincipal, person_key: str, body: dict
    ) -> dict:
        self._require_admin(principal)
        person_id = _key("person_", person_key)
        qualification = _text(body, "qualification")
        action = _text(body, "action")
        if qualification not in MANAGED_QUALIFICATIONS:
            raise InvalidArgument("only affiliate or staff can be changed here")
        reason = _text(body, "reason")
        request_id = _text(body, "request_id")
        if action == "grant":
            valid_from = _local_day(body, "valid_from")
            valid_until = _local_day(body, "valid_until", end=True)
            self._call(
                lambda: self.identity.grant_qualification(
                    principal.person_id,
                    person_id,
                    qualification,
                    reason,
                    request_id,
                    valid_from=valid_from,
                    valid_until=valid_until,
                )
            )
        elif action == "revoke":
            self._call(
                lambda: self.identity.revoke_qualification(
                    principal.person_id, person_id, qualification, reason, request_id
                )
            )
        else:
            raise InvalidArgument("action must be grant or revoke")
        return {"person_id": f"person_{person_id}", "changed": True}

    def change_guest(
        self, principal: MobilePrincipal, person_key: str, body: dict
    ) -> dict:
        self._require_admin(principal)
        if self.guests is None:
            raise MobileApiError("guest management is unavailable")
        person_id = _key("person_", person_key)
        action = _text(body, "action")
        if action not in GUEST_ACTIONS:
            raise InvalidArgument("action must be grant, extend or revoke")
        expected_version = body.get("expected_version")
        if type(expected_version) is not int or expected_version < 0:
            raise InvalidArgument("expected_version is required")
        reason = _text(body, "reason")
        request_id = _text(body, "request_id")
        valid_from = _local_day(body, "valid_from") if action == "grant" else None
        valid_until = (
            _local_day(body, "valid_until", end=True)
            if action in {"grant", "extend"}
            else None
        )
        result = self._call(
            lambda: self.guests.mutate_guest_qualification(
                principal.person_id,
                person_id,
                action,
                expected_version=expected_version,
                reason=reason,
                request_id=request_id,
                valid_from=valid_from,
                valid_until=valid_until,
            )
        )
        return {
            "person_id": f"person_{person_id}",
            "changed": True,
            "replayed": bool((result or {}).get("replayed")),
        }

    def approve_identity(
        self, principal: MobilePrincipal, identity_key: str, body: dict
    ) -> dict:
        self._require_admin(principal)
        if not self.identity_writes_enabled():
            raise MembershipMaintenanceUnavailable(
                "identity maintenance is not enabled"
            )
        identity_id = _key("identity_", identity_key)
        kind = _text(body, "kind")
        reason = _text(body, "reason")
        request_id = _text(body, "request_id")
        if kind == "member":
            member_id = body.get("member_id")
            if type(member_id) is not int or member_id <= 0:
                raise InvalidArgument("member_id is required")
            dashboard = self._call(
                lambda: self.identity.admin_dashboard(principal.person_id)
            )
            if member_id not in {
                item["member_id"] for item in self._member_targets(dashboard)
            }:
                raise InvalidArgument("member_id is not an eligible Member")
            self._call(
                lambda: self.identity.approve_member(
                    principal.person_id, identity_id, member_id, reason, request_id
                )
            )
        elif kind == "non_member":
            display_name = _text(body, "display_name")
            qualifications = body.get("qualifications", [])
            if not isinstance(qualifications, list) or not set(qualifications) <= set(
                MANAGED_QUALIFICATIONS
            ):
                raise InvalidArgument("qualifications may only be affiliate or staff")
            self._call(
                lambda: self.identity.approve_non_member(
                    principal.person_id,
                    identity_id,
                    display_name,
                    reason,
                    request_id,
                    formal_name=_text(body, "formal_name", required=False) or None,
                    qualifications=qualifications,
                )
            )
        else:
            raise InvalidArgument("kind must be member or non_member")
        return {"identity_id": f"identity_{identity_id}", "approved": True}
