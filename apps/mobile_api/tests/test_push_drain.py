import unittest
from pathlib import Path
from unittest.mock import MagicMock

from cryptography.fernet import Fernet
from sqlalchemy.exc import OperationalError

from apps.mobile_api import push_drain

KEY = Fernet.generate_key().decode("ascii")
CONFIG = {"MOBILE_PUSH_TOKEN_KEY": KEY, "MOBILE_PUSH_FCM_PROJECT": "fixture-project"}


def engine_at(revisions):
    engine = MagicMock()
    connection = engine.connect.return_value.__enter__.return_value
    connection.scalars.return_value.all.return_value = list(revisions)
    return engine


class Repository:
    def __init__(self):
        self.drained = 0

    def pending_push_deliveries(self, *, limit):
        self.drained += 1
        self.limit = limit
        return []


class PushDrainTest(unittest.TestCase):
    def run_drain(self, environ, revisions=("0014_mobile_push_fcm",)):
        repository = Repository()
        result = push_drain.run(
            engine_at(revisions),
            repository,
            environ,
            session_factory=lambda: MagicMock(),
        )
        return result, repository

    def test_completed_run_drains_one_bounded_batch(self):
        result, repository = self.run_drain(CONFIG)
        self.assertEqual(
            result,
            {
                "status": "completed",
                "deliveries": 0,
                "sent": 0,
                "failed": 0,
                "revoked": 0,
            },
        )
        self.assertEqual(repository.drained, 1)
        self.assertEqual(repository.limit, push_drain.DEFAULT_LIMIT)

    def test_limit_is_bounded(self):
        result, repository = self.run_drain({**CONFIG, "MOBILE_PUSH_DRAIN_LIMIT": "5"})
        self.assertEqual(result["status"], "completed")
        self.assertEqual(repository.limit, 5)
        for bad in ("0", "101", "-1", "abc"):
            result, repository = self.run_drain(
                {**CONFIG, "MOBILE_PUSH_DRAIN_LIMIT": bad}
            )
            self.assertEqual(result, {"status": "configuration_invalid"})
            self.assertEqual(repository.drained, 0)

    def test_missing_or_invalid_configuration_sends_nothing(self):
        for environ in (
            {},
            {"MOBILE_PUSH_TOKEN_KEY": KEY},
            {"MOBILE_PUSH_FCM_PROJECT": "fixture-project"},
            {**CONFIG, "MOBILE_PUSH_TOKEN_KEY": "not-a-fernet-key"},
        ):
            with self.assertLogs("mobile_push_drain", "ERROR") as logs:
                result, repository = self.run_drain(environ)
            self.assertEqual(result, {"status": "configuration_invalid"})
            self.assertEqual(repository.drained, 0)
            self.assertNotIn(KEY, "\n".join(logs.output))

    def test_permission_report_revision_still_drains(self):
        for revision in (
            "0015_push_permission_reports",
            "0016_activation_push_tokens",
            "0017_notification_preferences",
            "0018_attendance_pauses",
            "0019_manual_games",
        ):
            result, _repository = self.run_drain(CONFIG, (revision,))
            self.assertEqual(result["status"], "completed")

    def test_activation_tokens_drain_with_the_same_sender(self):
        class Activations:
            def due(self, now, limit):
                self.limit = limit
                return []

            def replies_due(self, now, limit):
                return []

        activations = Activations()
        result = push_drain.run(
            engine_at(("0016_activation_push_tokens",)),
            Repository(),
            CONFIG,
            session_factory=lambda: MagicMock(),
            activations=activations,
        )
        self.assertEqual(result["activations"], 0)
        self.assertEqual(result["replies"], 0)
        self.assertEqual(activations.limit, push_drain.DEFAULT_LIMIT)
        main = Path(push_drain.__file__).read_text(encoding="utf-8")
        self.assertIn("activations=ActivationPushRepository(engine)", main)

    def test_wrong_database_revision_sends_nothing(self):
        for revisions in (("0013_account_deletion_requests",), (), ("a", "b")):
            with self.assertLogs("mobile_push_drain", "ERROR"):
                result, repository = self.run_drain(CONFIG, revisions)
            self.assertEqual(result, {"status": "revision_mismatch"})
            self.assertEqual(repository.drained, 0)

    def run_with_lock_error(self, pgcode):
        engine, repository = engine_at(("0014_mobile_push_fcm",)), Repository()
        connection = engine.connect.return_value.__enter__.return_value
        refused = Exception("lock")
        refused.pgcode = pgcode

        def execute(statement, *_args):
            if "pg_advisory_xact_lock" in str(statement):
                raise OperationalError("lock", {}, refused)

        connection.execute.side_effect = execute
        # A MagicMock context manager would otherwise swallow the error.
        engine.connect.return_value.__exit__.return_value = False
        connection.begin.return_value.__exit__.return_value = False
        return repository, lambda: push_drain.run(
            engine, repository, CONFIG, session_factory=lambda: MagicMock()
        )

    def test_a_run_that_cannot_get_the_lock_sends_nothing(self):
        repository, run = self.run_with_lock_error(push_drain.LOCK_NOT_AVAILABLE)
        with self.assertLogs("mobile_push_drain", "ERROR"):
            self.assertEqual(run(), {"status": "busy"})
        self.assertEqual(repository.drained, 0)
        repository, run = self.run_with_lock_error("08006")
        with self.assertRaises(OperationalError):
            run()
        self.assertEqual(repository.drained, 0)

    def test_entry_point_has_no_import_time_side_effects(self):
        source = Path(push_drain.__file__).read_text(encoding="utf-8")
        head = source.split("def main()")[0]
        self.assertNotIn("from shared_module.models.db import engine", head)


class BootstrapPushWiringTest(unittest.TestCase):
    def test_bootstrap_enables_fcm_only_with_a_token_key(self):
        bootstrap = (Path(push_drain.__file__).parent / "bootstrap.py").read_text(
            encoding="utf-8"
        )
        self.assertIn('os.environ.get("MOBILE_PUSH_TOKEN_KEY", "")', bootstrap)
        self.assertIn(
            "PushTokenCipher(push_token_key) if push_token_key else None", bootstrap
        )
        self.assertIn(
            "repository, push_cipher=push_cipher, preferences=preferences",
            bootstrap,
        )


if __name__ == "__main__":
    unittest.main()
