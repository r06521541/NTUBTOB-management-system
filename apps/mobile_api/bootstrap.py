"""Fail-closed deployment bootstrap for the independent mobile API."""

import base64
import logging
import os

from app import Dependencies, create_app
from apple_verifier import AppleIdTokenVerifier
from cryptography.fernet import Fernet, InvalidToken
from google_verifier import GoogleIdTokenVerifier
from line_verifier import LineIdTokenVerifier
from revision_readiness import (
    apple_lifecycle_configuration_is_valid,
    database_revision_is_current,
)
from shared_module.account_deletion import AccountDeletionService
from shared_module.attendance_reply import AttendanceReplyService
from shared_module.identity_linking import IdentityLinkProofCodec, IdentityLinkService
from shared_module.mobile_api import (
    AppleLifecycleAuthService,
    AppleNotificationService,
    BasicApiService,
    HmacAccessTokenCodec,
    MobileApiError,
    MobileAuthService,
    PendingReviewService,
    ReviewCodeLoginService,
    review_login_code_is_valid,
)
from shared_module.mobile_events import EventManagementService
from shared_module.mobile_manual_games import ManualGameService
from shared_module.mobile_membership import (
    MembershipAdminService,
    parse_admin_member_ids,
)
from shared_module.mobile_notifications import (
    AttendancePauseService,
    NotificationPreferenceService,
    NotificationPublishingService,
)
from shared_module.mobile_push import PushTokenCipher
from shared_module.models.db import engine
from shared_module.portal_data.account_deletion import AccountDeletionRepository
from shared_module.portal_data.activation_push import ActivationPushRepository
from shared_module.portal_data.attendance_pause import AttendancePauseRepository
from shared_module.portal_data.identity_lifecycle import IdentityLifecycleRepository
from shared_module.portal_data.manual_games import ManualGameRepository
from shared_module.portal_data.mobile_repository import MobileRepository
from shared_module.portal_data.notification_preference import (
    NotificationPreferenceRepository,
)
from shared_module.portal_data.repository import PostgresTeamPortalRepository
from shared_module.portal_data.runtime import (
    admin_authority_mode,
    is_identity_maintenance_enabled,
    is_rollout_freeze_enabled,
)
from shared_module.provider_verifiers import (
    AppleAuthorizationCodeExchanger,
    AppleServerNotificationVerifier,
)

logger = logging.getLogger(__name__)


class RuntimeCipher:
    def __init__(self, key: str, name: str = "MOBILE_REFRESH_REPLAY_KEY"):
        if not key:
            raise RuntimeError(f"{name} is required")
        try:
            self._cipher = Fernet(key.encode("ascii"))
        except (TypeError, ValueError):
            raise RuntimeError(f"{name} is invalid") from None

    def seal(self, value: bytes) -> bytes:
        return self._cipher.encrypt(value)

    def open(self, value: bytes) -> bytes:
        try:
            return self._cipher.decrypt(value)
        except InvalidToken:
            raise MobileApiError("refresh replay payload is unavailable") from None


def required(name: str) -> str:
    value = os.environ.get(name, "")
    if not value:
        raise RuntimeError(f"{name} is required")
    return value


def google_audiences() -> tuple[str, ...]:
    values = tuple(
        value.strip()
        for value in required("MOBILE_API_GOOGLE_AUDIENCES").split(",")
        if value.strip()
    )
    if not values:
        raise RuntimeError("MOBILE_API_GOOGLE_AUDIENCES is invalid")
    return values


def revision_is_current() -> bool:
    return database_revision_is_current(engine, logger)


repository = MobileRepository(engine)
refresh_replay_key = required("MOBILE_REFRESH_REPLAY_KEY")
cipher = RuntimeCipher(refresh_replay_key)
token_key = base64.urlsafe_b64decode(required("MOBILE_ACCESS_SIGNING_KEY"))
auth = MobileAuthService(
    repository,
    LineIdTokenVerifier(),
    cipher,
    HmacAccessTokenCodec(token_key),
    audience=required("MOBILE_API_AUDIENCE"),
)
google_auth = MobileAuthService(
    repository,
    GoogleIdTokenVerifier(audiences=google_audiences()),
    cipher,
    HmacAccessTokenCodec(token_key),
    audience="google-provider-verified",
    verify_audience=False,
    require_nonce=False,
)
apple_audience = os.environ.get("MOBILE_API_APPLE_AUDIENCE", "")
apple_auth = None
apple_notifications = None
apple_values = {
    "audience": apple_audience,
    "client_secret": os.environ.get("MOBILE_API_APPLE_CLIENT_SECRET", ""),
    "credential_key": os.environ.get("MOBILE_API_APPLE_PROVIDER_CREDENTIAL_KEY", ""),
    "notification_audience": os.environ.get(
        "MOBILE_API_APPLE_NOTIFICATION_AUDIENCE", ""
    ),
}
if apple_lifecycle_configuration_is_valid(apple_values, refresh_replay_key):
    apple_verifier = AppleIdTokenVerifier()
    apple_provider_cipher = RuntimeCipher(
        apple_values["credential_key"], "MOBILE_API_APPLE_PROVIDER_CREDENTIAL_KEY"
    )
    apple_auth = AppleLifecycleAuthService(
        repository,
        apple_verifier,
        cipher,
        apple_provider_cipher,
        HmacAccessTokenCodec(token_key),
        AppleAuthorizationCodeExchanger(
            apple_verifier,
            client_id=apple_values["audience"],
            client_secret=apple_values["client_secret"],
        ),
        audience=apple_audience,
        # DEC-112: an unknown Apple user becomes a pending identity, never a member.
        allow_first_login=True,
    )
    apple_notifications = AppleNotificationService(
        repository,
        AppleServerNotificationVerifier(),
        audience=apple_values["notification_audience"],
    )
# Optional App Review sign-in: set MOBILE_API_REVIEW_LOGIN_CODE (a Secret) only
# while a build is in App Review. Empty or invalid keeps the route absent.
review_login_code = os.environ.get("MOBILE_API_REVIEW_LOGIN_CODE", "")
review_code_login = (
    ReviewCodeLoginService(
        repository, cipher, auth.token_codec, review_login_code, clock=auth.clock
    )
    if review_login_code_is_valid(review_login_code)
    else None
)
identity_link = IdentityLinkService(
    repository,
    IdentityLinkProofCodec(token_key),
    clock=auth.clock,
    recovery_auth=auth,
)


def unavailable_notifier(_notification):
    raise RuntimeError("notification port is not configured")


def alert_officers_on_discord():
    from shared_module.notify.discord_notify import DiscordNotifyHelper
    from shared_module.portal_data.identity_lifecycle import APPLICANT_MESSAGE_DISCORD

    DiscordNotifyHelper().notify_management_message(APPLICANT_MESSAGE_DISCORD)


def tell_officers_on_discord(message):
    from shared_module.notify.discord_notify import DiscordNotifyHelper

    DiscordNotifyHelper().notify_management_message(message)


# Optional: FCM device registration needs the 0014 schema, so set this key only
# after the database is upgraded. Without it only fake devices are accepted.
push_token_key = os.environ.get("MOBILE_PUSH_TOKEN_KEY", "")
push_cipher = PushTokenCipher(push_token_key) if push_token_key else None
data = IdentityLifecycleRepository(engine)
preferences = NotificationPreferenceRepository(engine)

# Administrator membership management. Same authority source as the Web
# Portal (WEB_PORTAL_ADMIN_AUTHORITY_MODE + WEB_PORTAL_ADMIN_MEMBER_IDS); when
# the mode is unset nobody is an administrator in the App.
admin_mode = admin_authority_mode()
membership = None
events = None
manual_games = None
if admin_mode is not None:
    admin_member_ids = (
        parse_admin_member_ids(os.environ.get("WEB_PORTAL_ADMIN_MEMBER_IDS"))
        if admin_mode == "legacy_allowlist"
        else frozenset()
    )
    team_portal = PostgresTeamPortalRepository(
        engine, admin_member_ids, allow_persisted_event_managers=True
    )
    # Officers manage events through the same repository and allowlist the
    # Web Portal uses.
    events = EventManagementService(
        team_portal, notify_officers=tell_officers_on_discord
    )
    manual_games = ManualGameService(
        ManualGameRepository(engine, team_portal._require_event_manager)
    )
    membership = MembershipAdminService(
        IdentityLifecycleRepository(
            engine, admin_member_ids, authority_mode=admin_mode
        ),
        team_portal,
        identity_writes_enabled=lambda: is_identity_maintenance_enabled()
        and not is_rollout_freeze_enabled(),
    )
attendance = AttendanceReplyService(data, unavailable_notifier)
app = create_app(
    Dependencies(
        auth,
        BasicApiService(data, attendance, repository),
        NotificationPublishingService(
            repository, push_cipher=push_cipher, preferences=preferences
        ),
        revision_is_current,
        PendingReviewService(
            data,
            auth.token_codec,
            on_applicant_message=alert_officers_on_discord,
            activation=ActivationPushRepository(engine),
            push_cipher=push_cipher,
        ),
        google_auth,
        identity_link,
        apple_auth,
        repository.apple_lifecycle_ready,
        apple_notifications,
        AccountDeletionService(AccountDeletionRepository(engine)),
        membership,
        events,
        review_code_login,
        NotificationPreferenceService(preferences),
        AttendancePauseService(AttendancePauseRepository(engine)),
        manual_games,
    )
)
