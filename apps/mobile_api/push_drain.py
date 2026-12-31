"""Scheduled Cloud Run Job: send pending FCM pushes once, then exit.

Run as ``python push_drain.py`` from the mobile API image. Each run drains at
most one bounded batch; the scheduler interval is the retry backoff. Logs carry
only counts and fixed categories, never tokens, keys or response bodies.
"""

from __future__ import annotations

import logging
import os
import sys
from typing import Callable, Mapping, Optional

from sqlalchemy import text

REQUIRED_REVISION = "0014_mobile_push_fcm"
# Later additive revisions keep the push tables unchanged.
ACCEPTED_REVISIONS = frozenset(
    {
        REQUIRED_REVISION,
        "0015_push_permission_reports",
        "0016_activation_push_tokens",
        "0017_notification_preferences",
        "0018_attendance_pauses",
    }
)
FCM_SCOPE = "https://www.googleapis.com/auth/firebase.messaging"
DEFAULT_LIMIT = 20
MAX_LIMIT = 100

logger = logging.getLogger("mobile_push_drain")


class DrainConfigurationError(RuntimeError):
    """Fixed, non-sensitive configuration failure."""


def drain_limit(environ: Mapping[str, str]) -> int:
    raw = environ.get("MOBILE_PUSH_DRAIN_LIMIT", "")
    if not raw:
        return DEFAULT_LIMIT
    if not raw.isdigit() or not 1 <= int(raw) <= MAX_LIMIT:
        raise DrainConfigurationError("MOBILE_PUSH_DRAIN_LIMIT is invalid")
    return int(raw)


def database_revision(engine) -> Optional[str]:
    with engine.connect() as connection:
        revisions = connection.scalars(
            text("SELECT version_num FROM ntubtob.alembic_version")
        ).all()
    return revisions[0] if len(revisions) == 1 else None


def authorized_session():
    from google.auth import default
    from google.auth.transport.requests import AuthorizedSession

    credentials, _ = default(scopes=[FCM_SCOPE])
    return AuthorizedSession(credentials)


def build_dispatcher(
    repository,
    environ: Mapping[str, str],
    *,
    session_factory: Callable[[], object] = authorized_session,
    activations=None,
):
    from shared_module.mobile_push import FcmSender, PushDispatcher, PushTokenCipher

    key = environ.get("MOBILE_PUSH_TOKEN_KEY", "")
    project = environ.get("MOBILE_PUSH_FCM_PROJECT", "")
    if not key or not project:
        raise DrainConfigurationError("push drain is not configured")
    cipher = PushTokenCipher(key)
    return PushDispatcher(
        repository,
        FcmSender(project, session_factory()),
        cipher,
        activations=activations,
    )


def run(engine, repository, environ: Mapping[str, str], **kwargs) -> dict:
    from shared_module.mobile_push import PushConfigurationError

    try:
        limit = drain_limit(environ)
        dispatcher = build_dispatcher(repository, environ, **kwargs)
    except (DrainConfigurationError, PushConfigurationError) as error:
        logger.error("mobile_push_drain_configuration_invalid reason=%s", error)
        return {"status": "configuration_invalid"}
    if database_revision(engine) not in ACCEPTED_REVISIONS:
        logger.error("mobile_push_drain_revision_mismatch")
        return {"status": "revision_mismatch"}
    summary = dispatcher.drain(limit=limit)
    logger.info(
        "mobile_push_drain_completed deliveries=%d sent=%d failed=%d revoked=%d",
        summary["deliveries"],
        summary["sent"],
        summary["failed"],
        summary["revoked"],
    )
    if "activations" in summary:
        logger.info("mobile_push_drain_activations sent=%d", summary["activations"])
    if "replies" in summary:
        logger.info("mobile_push_drain_review_replies sent=%d", summary["replies"])
    return {"status": "completed", **summary}


def main() -> int:
    logging.basicConfig(level=logging.INFO, format="%(levelname)s %(message)s")
    from shared_module.models.db import engine
    from shared_module.portal_data.activation_push import ActivationPushRepository
    from shared_module.portal_data.mobile_repository import MobileRepository

    try:
        result = run(
            engine,
            MobileRepository(engine),
            os.environ,
            activations=ActivationPushRepository(engine),
        )
    except Exception as error:
        # Driver errors may embed connection details; log only the type name.
        logger.error("mobile_push_drain_failed error=%s", type(error).__name__)
        return 1
    return 0 if result["status"] == "completed" else 1


if __name__ == "__main__":
    sys.exit(main())
