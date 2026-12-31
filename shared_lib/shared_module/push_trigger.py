"""Start the push drain job as soon as a push is waiting.

Repositories call ``drain_after_commit`` in the transaction that makes a push
due. Once it commits, the Cloud Run Job named by ``MOBILE_PUSH_DRAIN_JOB``
(``projects/<project>/locations/<region>/jobs/<job>``) is started. Without that
setting nothing happens. A failed start is only logged: the rows stay in the
outbox and the job's own schedule delivers them later.
"""

from __future__ import annotations

import logging
import os
import re

from sqlalchemy import event

DRAIN_JOB_ENV = "MOBILE_PUSH_DRAIN_JOB"
TRIGGER_TIMEOUT_SECONDS = 5
_JOB_NAME = re.compile(
    r"projects/[a-z0-9-]+/locations/[a-z0-9-]+/jobs/[a-z0-9-]+", re.ASCII
)
_SCOPE = "https://www.googleapis.com/auth/cloud-platform"
_REGISTERED = "push_drain_after_commit"

logger = logging.getLogger(__name__)


def _authorized_session():
    from google.auth import default
    from google.auth.transport.requests import AuthorizedSession

    credentials, _ = default(scopes=[_SCOPE])
    return AuthorizedSession(credentials)


def start_push_drain() -> bool:
    """Start one drain run; never raises, never logs a response body."""
    job = os.environ.get(DRAIN_JOB_ENV, "")
    if not job:
        return False
    if not _JOB_NAME.fullmatch(job):
        logger.error("push_drain_trigger_configuration_invalid")
        return False
    try:
        response = _authorized_session().post(
            f"https://run.googleapis.com/v2/{job}:run",
            json={},
            timeout=TRIGGER_TIMEOUT_SECONDS,
        )
    except Exception as error:
        logger.error("push_drain_trigger_failed error=%s", type(error).__name__)
        return False
    if not 200 <= response.status_code < 300:
        logger.error("push_drain_trigger_failed status=%d", response.status_code)
        return False
    return True


def drain_after_commit(session) -> None:
    """Start the drain once when this session's transaction commits."""
    if session.info.get(_REGISTERED):
        return
    session.info[_REGISTERED] = True

    def committed(_session):
        start_push_drain()

    event.listen(session, "after_commit", committed, once=True)
