import os
import unittest
from unittest.mock import MagicMock, patch

from sqlalchemy import create_engine, text
from sqlalchemy.orm import Session

from shared_lib.shared_module import push_trigger

JOB = "projects/fixture-project/locations/asia-east1/jobs/fixture-drain"


class StartPushDrainTest(unittest.TestCase):
    def start(self, job, http):
        with (
            patch.dict(os.environ, {push_trigger.DRAIN_JOB_ENV: job}),
            patch.object(push_trigger, "_authorized_session", return_value=http),
        ):
            return push_trigger.start_push_drain()

    def test_starts_the_configured_job_with_a_timeout(self):
        http = MagicMock()
        http.post.return_value.status_code = 200
        self.assertTrue(self.start(JOB, http))
        http.post.assert_called_once_with(
            f"https://run.googleapis.com/v2/{JOB}:run",
            json={},
            timeout=push_trigger.TRIGGER_TIMEOUT_SECONDS,
        )

    def test_unset_does_nothing_and_a_malformed_name_is_refused(self):
        http = MagicMock()
        self.assertFalse(self.start("", http))
        for bad in ("fixture-drain", JOB + "/../x", JOB + "\n", "https://example.test"):
            with self.assertLogs(push_trigger.logger, "ERROR"):
                self.assertFalse(self.start(bad, http))
        http.post.assert_not_called()

    def test_failures_are_logged_without_details_and_never_raised(self):
        http = MagicMock()
        http.post.side_effect = RuntimeError("secret detail")
        with self.assertLogs(push_trigger.logger, "ERROR") as logs:
            self.assertFalse(self.start(JOB, http))
        self.assertNotIn("secret detail", "\n".join(logs.output))
        http = MagicMock()
        http.post.return_value.status_code = 403
        http.post.return_value.text = "secret detail"
        with self.assertLogs(push_trigger.logger, "ERROR") as logs:
            self.assertFalse(self.start(JOB, http))
        self.assertNotIn("secret detail", "\n".join(logs.output))


class DrainAfterCommitTest(unittest.TestCase):
    def setUp(self):
        self.engine = create_engine("sqlite://")
        self.addCleanup(self.engine.dispose)
        patcher = patch.object(push_trigger, "start_push_drain")
        self.start = patcher.start()
        self.addCleanup(patcher.stop)

    def test_starts_once_and_only_after_the_commit(self):
        with Session(self.engine) as session, session.begin():
            session.execute(text("SELECT 1"))
            push_trigger.drain_after_commit(session)
            push_trigger.drain_after_commit(session)
            self.start.assert_not_called()
        self.start.assert_called_once_with()

    def test_rollback_starts_nothing(self):
        with self.assertRaises(ValueError):
            with Session(self.engine) as session, session.begin():
                session.execute(text("SELECT 1"))
                push_trigger.drain_after_commit(session)
                raise ValueError
        self.start.assert_not_called()


if __name__ == "__main__":
    unittest.main()
