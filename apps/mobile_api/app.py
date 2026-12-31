from __future__ import annotations

import json
from dataclasses import dataclass
from datetime import timezone
from typing import Callable
from uuid import uuid4

from flask import Flask, abort, jsonify, request
from shared_module.account_deletion import (
    AccountDeletionService,
    AccountDeletionUnavailable,
)
from shared_module.attendance_reply import AttendanceReplyNotification
from shared_module.event_read import EventReadContractError, parse_event_key
from shared_module.mobile_api import (
    MAX_POSTGRESQL_BIGINT,
    AuthenticationError,
    BasicApiService,
    InvalidArgument,
    MalformedRequest,
    MobileApiError,
    MobileAuthService,
    NotFound,
    mobile_capabilities,
)


@dataclass(frozen=True)
class Dependencies:
    auth: MobileAuthService
    basic: BasicApiService
    publishing: object
    revision_check: Callable[[], bool]
    review: object | None = None
    google_auth: MobileAuthService | None = None
    identity_link: object | None = None
    apple_auth: MobileAuthService | None = None
    apple_lifecycle_ready: Callable[[], bool] | None = None
    apple_notifications: object | None = None
    account_deletion: AccountDeletionService | None = None
    membership: object | None = None
    events: object | None = None
    review_code_login: object | None = None
    notification_preference: object | None = None
    attendance_pause: object | None = None
    manual_games: object | None = None


def create_app(dependencies: Dependencies) -> Flask:
    app = Flask(__name__)
    account_deletion_paths = {
        "/api/v1/me/account-deletion",
        "/api/v1/account-deletion/status",
    }

    @app.before_request
    def require_revision():
        if request.path != "/health":
            try:
                ready = dependencies.revision_check()
            except Exception:
                ready = False
            if not ready:
                if request.path in account_deletion_paths:
                    raise AccountDeletionUnavailable()
                raise MobileApiError("required database revision is unavailable")

    @app.errorhandler(MobileApiError)
    def mobile_error(error):
        return (
            jsonify(
                {
                    "error": {
                        "code": error.code,
                        "message": str(error),
                        "request_id": request_id(),
                        "retryable": getattr(
                            error, "retryable", error.status in {429, 503}
                        ),
                        "retry_after_seconds": None,
                        "field_errors": [],
                    }
                }
            ),
            error.status,
        )

    @app.errorhandler(404)
    def missing_route(_error):
        return (
            jsonify(
                {
                    "error": {
                        "code": "resource_not_found",
                        "message": "resource not found",
                        "request_id": request_id(),
                        "retryable": False,
                        "retry_after_seconds": None,
                        "field_errors": [],
                    }
                }
            ),
            404,
        )

    @app.errorhandler(Exception)
    def unexpected_error(_error):
        app.logger.error("mobile_api_unexpected_error")
        return (
            jsonify(
                {
                    "error": {
                        "code": "server_error",
                        "message": "unexpected server error",
                        "request_id": request_id(),
                        "retryable": False,
                        "retry_after_seconds": None,
                        "field_errors": [],
                    }
                }
            ),
            500,
        )

    @app.get("/health")
    def health():
        return {"status": "ok"}

    def request_id():
        value = request.headers.get("X-Request-ID", "")
        if value and len(value) <= 100 and value.isascii() and value.isprintable():
            return value
        return str(uuid4())

    def json_body(allowed):
        body = request.get_json(silent=True)
        if not isinstance(body, dict):
            raise MalformedRequest("JSON object required")
        if set(body) - set(allowed):
            raise InvalidArgument("unknown JSON field")
        return body

    def authenticate():
        value = request.headers.get("Authorization", "")
        if not value.startswith("Bearer ") or len(value) > 4103:
            raise AuthenticationError("Bearer token required")
        return dependencies.auth.authenticate(value[7:])

    @app.after_request
    def account_deletion_no_store(response):
        if request.path in account_deletion_paths:
            response.headers["Cache-Control"] = "no-store"
        return response

    def account_deletion_service():
        if dependencies.account_deletion is None:
            raise AccountDeletionUnavailable()
        if request.args:
            raise InvalidArgument("query parameters are not supported")
        return dependencies.account_deletion

    def deletion_field(name):
        # Read at most one small single-field document, including chunked input.
        if not request.is_json or (request.content_length or 0) > 256:
            raise MalformedRequest("bounded JSON document required")
        data = request.stream.read(257)
        if len(data) > 256:
            raise MalformedRequest("bounded JSON document required")

        def unique_object(pairs):
            result = {}
            for key, value in pairs:
                if key in result:
                    raise ValueError
                result[key] = value
            return result

        try:
            body = json.loads(data, object_pairs_hook=unique_object)
        except (ValueError, UnicodeError):
            raise MalformedRequest("JSON object with unique fields required") from None
        if not isinstance(body, dict):
            raise MalformedRequest("JSON object required")
        if set(body) != {name}:
            raise InvalidArgument(f"exact {name} field required")
        return body[name]

    def authenticate_review():
        if dependencies.review is None:
            raise AuthenticationError("review unavailable")
        value = request.headers.get("Authorization", "")
        if not value.startswith("Bearer ") or len(value) > 4103:
            raise AuthenticationError("Bearer token required")
        return dependencies.review.authenticate(value[7:])

    def game_id(value):
        if not value.startswith("game_"):
            raise MalformedRequest("game_id is malformed")
        try:
            parsed = int(value[5:])
        except ValueError:
            raise MalformedRequest("game_id is malformed") from None
        if parsed == 0:
            raise MalformedRequest("game_id is malformed")
        return parsed

    def event_id(value):
        try:
            return parse_event_key(value)
        except EventReadContractError:
            raise MalformedRequest("event_id is malformed") from None

    def activity_id(value):
        if not isinstance(value, str) or not value.startswith("activity_"):
            raise MalformedRequest("activity_id is malformed")
        try:
            return parse_event_key("event_" + value[9:])
        except EventReadContractError:
            raise MalformedRequest("activity_id is malformed") from None

    def notification_id(value):
        if not isinstance(value, str) or not 14 <= len(value) <= 32:
            raise MalformedRequest("notification_id is malformed")
        if not value.startswith("notification_"):
            raise MalformedRequest("notification_id is malformed")
        suffix = value[13:]
        if not suffix.isascii() or not suffix.isdigit() or suffix.startswith("0"):
            raise MalformedRequest("notification_id is malformed")
        try:
            parsed = int(suffix)
        except ValueError:
            raise MalformedRequest("notification_id is malformed") from None
        if parsed > MAX_POSTGRESQL_BIGINT:
            raise MalformedRequest("notification_id is malformed")
        return parsed

    @app.post("/api/v1/auth/line/exchange")
    def exchange():
        body = json_body(
            {"id_token", "nonce", "login_attempt_id", "installation_id", "platform"}
        )
        result = dependencies.auth.exchange(
            assertion=body.get("id_token"),
            nonce=body.get("nonce"),
            login_attempt_id=body.get("login_attempt_id"),
            installation_id=body.get("installation_id"),
            platform=body.get("platform"),
        )
        return jsonify(result.__dict__), (
            202 if hasattr(result, "review_credential") else 201
        )

    @app.post("/api/v1/auth/google/exchange")
    def google_exchange():
        if dependencies.google_auth is None:
            raise MobileApiError("Google sign-in is unavailable")
        body = json_body(
            {"id_token", "login_attempt_id", "installation_id", "platform"}
        )
        result = dependencies.google_auth.exchange(
            assertion=body.get("id_token"),
            nonce=None,
            login_attempt_id=body.get("login_attempt_id"),
            installation_id=body.get("installation_id"),
            platform=body.get("platform"),
        )
        return jsonify(result.__dict__), (
            202 if hasattr(result, "review_credential") else 201
        )

    @app.post("/api/v1/auth/review-code/exchange")
    def review_code_exchange():
        # Disabled unless the review code Secret is configured; then the route
        # does not exist, so production builds outside review expose nothing.
        if dependencies.review_code_login is None:
            abort(404)
        body = json_body({"code", "login_attempt_id", "installation_id", "platform"})
        result = dependencies.review_code_login.exchange(
            code=body.get("code"),
            login_attempt_id=body.get("login_attempt_id"),
            installation_id=body.get("installation_id"),
            platform=body.get("platform"),
        )
        return jsonify(result.__dict__), (
            202 if hasattr(result, "review_credential") else 201
        )

    @app.post("/api/v1/auth/apple/exchange")
    def apple_exchange():
        if (
            dependencies.apple_auth is None
            or dependencies.apple_lifecycle_ready is None
            or not dependencies.apple_lifecycle_ready()
        ):
            raise MobileApiError("Apple sign-in is unavailable")
        body = json_body(
            {
                "id_token",
                "authorization_code",
                "nonce",
                "login_attempt_id",
                "installation_id",
                "platform",
            }
        )
        if body.get("platform") != "ios":
            raise InvalidArgument("Apple sign-in requires iOS")
        result = dependencies.apple_auth.exchange(
            assertion=body.get("id_token"),
            authorization_code=body.get("authorization_code"),
            nonce=body.get("nonce"),
            login_attempt_id=body.get("login_attempt_id"),
            installation_id=body.get("installation_id"),
            platform=body.get("platform"),
        )
        return jsonify(result.__dict__), (
            202 if hasattr(result, "review_credential") else 201
        )

    @app.post("/api/v1/auth/apple/notifications")
    def apple_notifications():
        if (
            dependencies.apple_notifications is None
            or dependencies.apple_lifecycle_ready is None
            or not dependencies.apple_lifecycle_ready()
        ):
            raise MobileApiError("Apple notifications are unavailable")
        if (
            request.mimetype != "application/x-www-form-urlencoded"
            or request.content_length is None
            or not 1 <= request.content_length <= 20_000
            or set(request.form) != {"payload"}
            or len(request.form.getlist("payload")) != 1
        ):
            raise MalformedRequest("Apple notification form is malformed")
        dependencies.apple_notifications.receive(request.form["payload"])
        return "", 204

    @app.get("/api/v1/auth/identities")
    def linked_identities():
        principal = authenticate()
        if dependencies.identity_link is None:
            raise MobileApiError("identity linking is unavailable")
        items = dependencies.identity_link.repository.linked_identity_labels(
            principal.person_id
        )
        return jsonify(
            {
                "items": [
                    {
                        "provider": item["provider"],
                        "label": item["label"],
                        "linked_at": item["linked_at"]
                        .astimezone(timezone.utc)
                        .isoformat()
                        .replace("+00:00", "Z"),
                    }
                    for item in items
                ]
            }
        )

    def provider_auth(provider, body):
        service = {
            "line": dependencies.auth,
            "google": dependencies.google_auth,
            "apple": dependencies.apple_auth,
        }.get(provider)
        if service is None:
            raise NotFound("identity provider not found")
        nonce = body.get("nonce") if provider in {"line", "apple"} else None
        verified = service.verifier.verify(
            body.get("id_token"), service.audience, nonce, service.clock()
        )
        return service, verified

    @app.post("/api/v1/auth/identity-link/candidates/<provider>")
    def identity_link_candidate(provider):
        if dependencies.identity_link is None or provider not in {
            "line",
            "google",
            "apple",
        }:
            raise NotFound("identity provider not found")
        allowed = {"id_token", "login_attempt_id", "installation_id"}
        if provider in {"line", "apple"}:
            allowed.add("nonce")
        body = json_body(allowed)
        _service, verified = provider_auth(provider, body)
        result = dependencies.identity_link.begin_candidate(
            provider=provider,
            subject=verified.subject,
            raw_assertion=body.get("id_token"),
            attempt_id=body.get("login_attempt_id"),
            binding=body.get("installation_id"),
        )
        return jsonify(result), 201

    @app.post("/api/v1/auth/identity-link/proofs/<provider>")
    def identity_link_proof(provider):
        if dependencies.identity_link is None or provider not in {
            "line",
            "google",
            "apple",
        }:
            raise NotFound("identity provider not found")
        allowed = {
            "candidate_credential",
            "id_token",
            "login_attempt_id",
            "installation_id",
        }
        if provider in {"line", "apple"}:
            allowed.add("nonce")
        body = json_body(allowed)
        _service, verified = provider_auth(provider, body)
        result = dependencies.identity_link.issue_fresh_proof(
            candidate_credential=body.get("candidate_credential"),
            provider=provider,
            subject=verified.subject,
            attempt_id=body.get("login_attempt_id"),
            binding=body.get("installation_id"),
        )
        return jsonify(result), 201

    @app.post("/api/v1/auth/identity-link/confirm")
    def identity_link_confirm():
        if dependencies.identity_link is None:
            raise MobileApiError("identity linking is unavailable")
        body = json_body(
            {
                "candidate_credential",
                "proof_credential",
                "installation_id",
                "platform",
                "outcome",
                "confirmed",
            }
        )
        if body.get("confirmed") is not True:
            raise InvalidArgument("explicit identity-link confirmation is required")
        current_person_id = None
        if body.get("outcome") == "self_link":
            current_person_id = authenticate().person_id
        result = dependencies.identity_link.confirm_mobile(
            candidate_credential=body.get("candidate_credential"),
            proof_credential=body.get("proof_credential"),
            binding=body.get("installation_id"),
            outcome=body.get("outcome"),
            current_person_id=current_person_id,
            platform=body.get("platform"),
        )
        return jsonify(result.mobile_public())

    @app.post("/api/v1/auth/identity-link/cancel")
    def identity_link_cancel():
        json_body(set())
        return jsonify({"status": "cancelled_on_this_device"})

    @app.post("/api/v1/auth/refresh")
    def refresh():
        body = json_body({"refresh_token", "installation_id"})
        result = dependencies.auth.refresh(
            refresh_token=body.get("refresh_token"),
            refresh_attempt_id=request.headers.get("Refresh-Attempt-ID", ""),
            installation_id=body.get("installation_id"),
        )
        return jsonify(result.__dict__)

    @app.post("/api/v1/auth/logout")
    def logout():
        principal = authenticate()
        dependencies.auth.repository.logout(
            principal.session_id, dependencies.auth.clock()
        )
        return "", 204

    @app.get("/api/v1/me")
    def me():
        principal = authenticate()
        return jsonify(
            {
                "id": f"person_{principal.person_id}",
                "display_name": principal.display_name,
                "access_level": principal.access_level,
                "capabilities": list(mobile_capabilities(principal)),
            }
        )

    @app.patch("/api/v1/me")
    def update_me():
        principal = authenticate()
        body = json_body({"display_name"})
        status, result, replayed = dependencies.basic.update_profile(
            principal,
            body.get("display_name"),
            request.headers.get("Idempotency-Key", ""),
        )
        return jsonify({**result, "idempotent_replay": replayed}), status

    def notification_preferences():
        if dependencies.notification_preference is None:
            raise MobileApiError("notification preference is unavailable")
        return dependencies.notification_preference

    @app.get("/api/v1/me/notification-preference")
    def notification_preference():
        return jsonify(notification_preferences().get(authenticate()))

    @app.put("/api/v1/me/notification-preference")
    def choose_notification_preference():
        principal = authenticate()
        body = json_body({"choice"})
        return jsonify(notification_preferences().choose(principal, body.get("choice")))

    def attendance_pauses():
        if dependencies.attendance_pause is None:
            raise MobileApiError("attendance pause is unavailable")
        return dependencies.attendance_pause

    @app.get("/api/v1/me/attendance-pause")
    def attendance_pause():
        return jsonify(attendance_pauses().get(authenticate()))

    @app.put("/api/v1/me/attendance-pause")
    def choose_attendance_pause():
        principal = authenticate()
        body = json_body({"paused"})
        return jsonify(attendance_pauses().choose(principal, body.get("paused")))

    @app.get("/api/v1/me/account-deletion")
    def account_deletion_status():
        service = account_deletion_service()
        return jsonify(service.status(authenticate()))

    @app.post("/api/v1/me/account-deletion")
    def request_account_deletion():
        service = account_deletion_service()
        principal = authenticate()
        return (
            jsonify(
                service.request(
                    principal,
                    deletion_field("confirmed"),
                    request.headers.get("Idempotency-Key", ""),
                )
            ),
            202,
        )

    @app.post("/api/v1/account-deletion/status")
    def account_deletion_outcome():
        # No Bearer: a completed deletion has already removed every session.
        service = account_deletion_service()
        return jsonify(service.outcome(deletion_field("id")))

    @app.get("/api/v1/auth/line/review")
    def pending_review():
        return jsonify(dependencies.review.status(authenticate_review()))

    @app.post("/api/v1/auth/line/review/messages")
    def pending_review_message():
        identity_id = authenticate_review()
        body = json_body({"body"})
        return jsonify(
            dependencies.review.append(
                identity_id,
                body.get("body"),
                request.headers.get("Idempotency-Key", ""),
            )
        )

    @app.put("/api/v1/auth/line/review/device")
    def pending_review_device():
        identity_id = authenticate_review()
        body = json_body({"installation_id", "platform", "provider", "token"})
        if body.get("provider") != "fcm":
            raise InvalidArgument("provider must be fcm")
        return jsonify(
            dependencies.review.register_activation_push(
                identity_id,
                installation_id=body.get("installation_id"),
                platform=body.get("platform"),
                token=body.get("token"),
            )
        )

    @app.get("/api/v1/games")
    def games():
        raw_limit = request.args.get("limit", "20")
        try:
            limit = int(raw_limit)
        except ValueError:
            raise InvalidArgument("limit must be an integer") from None
        include_uninvited = request.args.get("include_uninvited", "false")
        if include_uninvited not in {"true", "false"}:
            raise InvalidArgument("include_uninvited must be true or false")
        return jsonify(
            dependencies.basic.games_page(
                authenticate(),
                request.args.get("cursor"),
                limit,
                include_uninvited=include_uninvited == "true",
            )
        )

    @app.get("/api/v1/events")
    def events():
        raw_limit = request.args.get("limit", "20")
        try:
            limit = int(raw_limit)
        except ValueError:
            raise InvalidArgument("limit must be an integer") from None
        return jsonify(
            dependencies.basic.events_page(
                authenticate(), request.args.get("cursor"), limit
            )
        )

    @app.get("/api/v1/notifications")
    def notifications():
        raw_limit = request.args.get("limit", "20")
        try:
            limit = int(raw_limit)
        except ValueError:
            raise InvalidArgument("limit must be an integer") from None
        raw_unread = request.args.get("unread_only", "false")
        if raw_unread not in {"true", "false"}:
            raise InvalidArgument("unread_only must be true or false")
        return jsonify(
            dependencies.basic.notifications_page(
                authenticate(),
                request.args.get("cursor"),
                limit,
                raw_unread == "true",
            )
        )

    @app.get("/api/v1/notifications/unread-count")
    def notification_unread_count():
        return jsonify(
            {
                "unread_count": dependencies.basic.notification_unread_count(
                    authenticate()
                )
            }
        )

    @app.put("/api/v1/notifications/read-all")
    def mark_all_notifications_read():
        principal = authenticate()
        json_body(set())
        return jsonify(dependencies.basic.mark_all_notifications_read(principal))

    @app.get("/api/v1/notifications/<notification_key>")
    def notification(notification_key):
        return jsonify(
            dependencies.basic.notification(
                authenticate(), notification_id(notification_key)
            )
        )

    @app.put("/api/v1/notifications/<notification_key>/read")
    def mark_notification_read(notification_key):
        principal = authenticate()
        json_body(set())
        return jsonify(
            dependencies.basic.mark_notification_read(
                principal, notification_id(notification_key)
            )
        )

    @app.post("/api/v1/officer/notifications/preview")
    def preview_notification():
        draft = json_body({"type", "title", "body", "audience", "destination"})
        return jsonify(dependencies.publishing.preview(authenticate(), draft))

    @app.post("/api/v1/officer/notifications/confirm")
    def confirm_notification():
        body = json_body({"draft", "preview_revision", "typed_confirmation"})
        key = request.headers.get("Idempotency-Key", "")
        result = dependencies.publishing.confirm(
            authenticate(),
            body.get("draft"),
            preview_revision=body.get("preview_revision"),
            typed_confirmation=body.get("typed_confirmation"),
            idempotency_key=key,
        )
        return jsonify(result), 200 if result["idempotent_replay"] else 201

    @app.put("/api/v1/devices/current")
    def register_device():
        body = json_body({"installation_id", "platform", "provider", "token"})
        result = dependencies.publishing.register_device(
            authenticate(),
            installation_id=body.get("installation_id"),
            platform=body.get("platform"),
            provider=body.get("provider"),
            token=body.get("token"),
        )
        return jsonify(result)

    @app.put("/api/v1/devices/current/push-permission")
    def report_push_permission():
        body = json_body({"installation_id", "platform", "status"})
        return jsonify(
            dependencies.publishing.report_push_permission(
                authenticate(),
                installation_id=body.get("installation_id"),
                platform=body.get("platform"),
                status=body.get("status"),
            )
        )

    @app.get("/api/v1/officer/notification-recipients")
    def notification_recipients():
        return jsonify(dependencies.publishing.recipient_directory(authenticate()))

    def membership():
        if dependencies.membership is None:
            raise MobileApiError("membership management is unavailable")
        return dependencies.membership

    @app.get("/api/v1/admin/access")
    def admin_access():
        principal = authenticate()
        if dependencies.membership is None:
            return jsonify({"admin": False})
        return jsonify(dependencies.membership.access(principal))

    @app.get("/api/v1/admin/membership")
    def admin_membership():
        return jsonify(membership().directory(authenticate()))

    @app.post("/api/v1/admin/people/<person_key>/qualifications")
    def admin_change_qualification(person_key):
        body = json_body(
            {
                "action",
                "qualification",
                "reason",
                "request_id",
                "valid_from",
                "valid_until",
            }
        )
        return jsonify(
            membership().change_qualification(authenticate(), person_key, body)
        )

    @app.put("/api/v1/admin/people/<person_key>/attendance-pause")
    def admin_change_attendance_pause(person_key):
        principal = authenticate()
        return jsonify(
            membership().change_attendance_pause(
                principal, person_key, json_body({"paused"})
            )
        )

    @app.post("/api/v1/admin/people/<person_key>/guest")
    def admin_change_guest(person_key):
        body = json_body(
            {
                "action",
                "expected_version",
                "reason",
                "request_id",
                "valid_from",
                "valid_until",
            }
        )
        return jsonify(membership().change_guest(authenticate(), person_key, body))

    @app.post("/api/v1/admin/identities/<identity_key>/approval")
    def admin_approve_identity(identity_key):
        body = json_body(
            {
                "kind",
                "member_id",
                "display_name",
                "formal_name",
                "qualifications",
                "reason",
                "request_id",
            }
        )
        return jsonify(
            membership().approve_identity(authenticate(), identity_key, body)
        )

    @app.get("/api/v1/admin/identities/<identity_key>/messages")
    def admin_review_messages(identity_key):
        return jsonify(membership().review_messages(authenticate(), identity_key))

    @app.post("/api/v1/admin/identities/<identity_key>/messages")
    def admin_reply_to_applicant(identity_key):
        body = json_body({"body", "request_id"})
        return jsonify(
            membership().reply_to_applicant(authenticate(), identity_key, body)
        )

    def events():
        if dependencies.events is None:
            raise MobileApiError("event management is unavailable")
        return dependencies.events

    event_fields = {"title", "event_type", "start_at", "end_at", "eligibility"}
    activity_fields = {"title", "activity_type", "start_at", "end_at", "request_id"}

    def manual_games():
        if dependencies.manual_games is None:
            raise MobileApiError("adding games is not configured")
        return dependencies.manual_games

    @app.get("/api/v1/officer/games/options")
    def officer_game_options():
        return jsonify(manual_games().options(authenticate()))

    @app.post("/api/v1/officer/games")
    def officer_create_game():
        body = json_body(
            {"kind", "opponent", "side", "start_at", "duration_minutes", "location"}
        )
        game, replayed = manual_games().create(
            authenticate(), body, request.headers.get("Idempotency-Key", "")
        )
        return (
            jsonify({"game": game, "idempotent_replay": replayed}),
            200 if replayed else 201,
        )

    @app.get("/api/v1/officer/events")
    def officer_events():
        return jsonify(events().list(authenticate()))

    @app.post("/api/v1/officer/events")
    def officer_create_event():
        body = json_body(event_fields)
        return jsonify(events().create(authenticate(), body)), 201

    @app.get("/api/v1/officer/events/<event_key>")
    def officer_event(event_key):
        return jsonify(events().get(authenticate(), event_key))

    @app.put("/api/v1/officer/events/<event_key>")
    def officer_update_event(event_key):
        body = json_body(event_fields | {"expected_version", "request_id"})
        return jsonify(events().update(authenticate(), event_key, body))

    @app.delete("/api/v1/officer/events/<event_key>")
    def officer_delete_draft_event(event_key):
        events().delete_draft(authenticate(), event_key)
        return "", 204

    @app.post("/api/v1/officer/events/<event_key>/publish")
    def officer_publish_event(event_key):
        body = json_body({"request_id"})
        return jsonify(events().publish(authenticate(), event_key, body))

    @app.post("/api/v1/officer/events/<event_key>/cancel")
    def officer_cancel_event(event_key):
        body = json_body({"request_id", "cancel_game_ids"})
        return jsonify(events().cancel(authenticate(), event_key, body))

    @app.post("/api/v1/officer/events/<event_key>/activities")
    def officer_add_activity(event_key):
        body = json_body(activity_fields)
        return jsonify(events().add_activity(authenticate(), event_key, body)), 201

    @app.post("/api/v1/officer/events/<event_key>/games")
    def officer_add_event_game(event_key):
        body = json_body({"game_id", "request_id"})
        return jsonify(events().add_game(authenticate(), event_key, body)), 201

    @app.put("/api/v1/officer/events/<event_key>/activities/<activity_key>")
    def officer_update_activity(event_key, activity_key):
        body = json_body(activity_fields)
        return jsonify(
            events().update_activity(authenticate(), event_key, activity_key, body)
        )

    @app.post("/api/v1/officer/events/<event_key>/activities/<activity_key>/action")
    def officer_change_activity(event_key, activity_key):
        body = json_body({"action", "request_id"})
        return jsonify(
            events().change_activity(authenticate(), event_key, activity_key, body)
        )

    @app.post("/api/v1/officer/events/<event_key>/notification/preview")
    def officer_preview_event_notification(event_key):
        return jsonify(events().preview_notification(authenticate(), event_key))

    @app.post("/api/v1/officer/events/<event_key>/notification")
    def officer_confirm_event_notification(event_key):
        body = json_body(
            {
                "notification_type",
                "preview_revision",
                "typed_confirmation",
                "request_id",
            }
        )
        return jsonify(events().confirm_notification(authenticate(), event_key, body))

    @app.get("/api/v1/officer/push-permissions")
    def push_permission_overview():
        return jsonify(dependencies.publishing.push_permission_overview(authenticate()))

    @app.delete("/api/v1/devices/current")
    def revoke_device():
        body = json_body({"installation_id"})
        return jsonify(
            dependencies.publishing.revoke_device(
                authenticate(), installation_id=body.get("installation_id")
            )
        )

    @app.get("/api/v1/games/<game_key>")
    def game(game_key):
        return jsonify(dependencies.basic.game(authenticate(), game_id(game_key)))

    @app.get("/api/v1/events/<event_key>")
    def event(event_key):
        return jsonify(dependencies.basic.event(authenticate(), event_id(event_key)))

    @app.put("/api/v1/events/<event_key>/attendance-reply")
    def put_event_attendance(event_key):
        principal = authenticate()
        body = json_body({"reply", "apply_to_activities"})
        status, response, replayed = dependencies.basic.event_attendance_reply(
            principal,
            event_id(event_key),
            body.get("reply"),
            body.get("apply_to_activities"),
            request.headers.get("Idempotency-Key", ""),
        )
        return jsonify({**response, "idempotent_replay": replayed}), status

    @app.put("/api/v1/events/<event_key>/activities/<activity_key>/attendance-reply")
    def put_activity_attendance(event_key, activity_key):
        principal = authenticate()
        body = json_body({"reply"})
        status, response, replayed = dependencies.basic.activity_attendance_reply(
            principal,
            event_id(event_key),
            activity_id(activity_key),
            body.get("reply"),
            request.headers.get("Idempotency-Key", ""),
        )
        return jsonify({**response, "idempotent_replay": replayed}), status

    @app.get("/api/v1/games/<game_key>/attendance")
    def attendance(game_key):
        principal = authenticate()
        return jsonify(dependencies.basic.attendance_view(principal, game_id(game_key)))

    @app.get("/api/v1/games/<game_key>/attendance-report")
    def attendance_report(game_key):
        principal = authenticate()

        def bounded_integer(name, default, allowed):
            raw = request.args.get(name, str(default))
            try:
                value = int(raw)
            except ValueError:
                raise InvalidArgument(f"{name} must be an integer") from None
            if value not in allowed:
                raise InvalidArgument(f"{name} is outside the supported range")
            return value

        history_limit = bounded_integer("history_limit", 12, {5, 8, 12, 20})
        minimum_rate = bounded_integer(
            "minimum_response_rate", 0, set(range(0, 101, 10))
        )
        return jsonify(
            dependencies.basic.attendance_report(
                principal,
                game_id(game_key),
                history_limit=history_limit,
                minimum_rate=minimum_rate,
            )
        )

    @app.put("/api/v1/games/<game_key>/attendance-reply")
    def put_attendance(game_key):
        principal, body = authenticate(), json_body({"reply"})
        parsed_game_id = game_id(game_key)
        key = request.headers.get("Idempotency-Key", "")
        if not 16 <= len(key) <= 200:
            raise InvalidArgument("Idempotency-Key required")
        game_data = dependencies.basic.game(principal, parsed_game_id)
        notification = AttendanceReplyNotification(
            f"{game_data['home_team']} vs {game_data['away_team']}",
            principal.display_name,
            str(body.get("reply")),
        )
        status, response, replayed = dependencies.basic.attendance_reply(
            principal, parsed_game_id, body.get("reply"), key, notification
        )
        result = dict(response)
        result["idempotent_replay"] = replayed
        return jsonify(result), status

    return app
