import json
import tempfile
import unittest
from pathlib import Path
from subprocess import CompletedProcess

from tools import mobile_staging_push_job as push_job
from tools.mobile_staging_contract import (
    StagingContractError,
    load_approval,
    validate_secret_refs,
)
from tools.tests.test_mobile_staging_operator import approval

PUSH_REF = "mobile-staging-push-token-key:1"


def push_approval(**changes) -> dict:
    value = approval()
    value["runtime_secret_refs"] = {
        **value["runtime_secret_refs"],
        "MOBILE_PUSH_TOKEN_KEY": PUSH_REF,
    }
    value.update(changes)
    return value


class Recorder:
    def __init__(self, scheduler_listing=""):
        self.calls = []
        self.scheduler_listing = scheduler_listing

    def __call__(self, arguments, cwd):
        self.calls.append(list(arguments))
        stdout = self.scheduler_listing if "list" in arguments else ""
        return CompletedProcess(arguments, 0, stdout=stdout, stderr="")


class OptionalPushSecretTests(unittest.TestCase):
    def test_push_secret_is_optional_but_nothing_else_is(self):
        refs = approval()["runtime_secret_refs"]
        self.assertEqual(validate_secret_refs(refs), refs)
        with_push = {**refs, "MOBILE_PUSH_TOKEN_KEY": PUSH_REF}
        self.assertEqual(validate_secret_refs(with_push), with_push)
        with self.assertRaisesRegex(StagingContractError, "not exact"):
            validate_secret_refs({**refs, "UNKNOWN_SECRET": PUSH_REF})
        missing = dict(refs)
        missing.pop("MOBILE_ACCESS_SIGNING_KEY")
        with self.assertRaisesRegex(StagingContractError, "not exact"):
            validate_secret_refs({**missing, "MOBILE_PUSH_TOKEN_KEY": PUSH_REF})

    def test_approval_with_push_secret_loads(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "approval.json"
            path.write_text(json.dumps(push_approval()), encoding="utf-8")
            self.assertEqual(
                load_approval(path)["runtime_secret_refs"]["MOBILE_PUSH_TOKEN_KEY"],
                PUSH_REF,
            )


class PushJobTests(unittest.TestCase):
    def test_job_runs_the_drain_from_the_approved_digest_with_refs_only(self):
        value = push_approval()
        command = push_job.job_command(value)
        self.assertIn(f"{value['image_uri']}@{value['image_digest']}", command)
        self.assertEqual(command[command.index("--args") + 1], "push_drain.py")
        self.assertEqual(
            command[command.index("--set-secrets") + 1],
            "PORTAL_DATA_DATABASE_URL=mobile-staging-database-url:1,"
            f"MOBILE_PUSH_TOKEN_KEY={PUSH_REF}",
        )
        self.assertEqual(
            command[command.index("--set-env-vars") + 1],
            "MOBILE_PUSH_FCM_PROJECT=ntubtob-mobile-staging",
        )
        self.assertEqual(command[command.index("--max-retries") + 1], "0")
        for argument in command:
            self.assertFalse(set(argument) & set("|^&<>%"), argument)

    def test_scheduler_runs_only_this_job_as_the_runtime_identity(self):
        value = push_approval()
        command = push_job.scheduler_command(value, "create")
        uri = command[command.index("--uri") + 1]
        self.assertEqual(
            uri,
            "https://run.googleapis.com/v2/projects/ntubtob-mobile-staging/"
            "locations/asia-east1/jobs/mobile-push-drain-staging:run",
        )
        self.assertEqual(
            command[command.index("--oauth-service-account-email") + 1],
            value["service_account"],
        )
        invoker = push_job.invoker_command(value)
        self.assertIn(push_job.JOB, invoker)
        self.assertEqual(invoker[invoker.index("--role") + 1], "roles/run.invoker")

    def test_requires_candidate_staging_approval_with_push_secret(self):
        for value in (
            approval(),
            push_approval(approval_phase="build"),
            push_approval(project="ntubtob-schedule-405614"),
        ):
            with self.assertRaises(StagingContractError):
                push_job.plan(value)
            recorder = Recorder()
            with self.assertRaises(StagingContractError):
                push_job.execute(value, recorder, Path.cwd())
            self.assertEqual(recorder.calls, [])

    def test_execute_creates_then_updates_the_schedule(self):
        recorder = Recorder()
        result = push_job.execute(push_approval(), recorder, Path.cwd())
        self.assertEqual(result["scheduler_action"], "create")
        self.assertEqual(recorder.calls[0][:4], ["gcloud", "run", "jobs", "deploy"])
        self.assertIn("add-iam-policy-binding", recorder.calls[1])
        self.assertEqual(recorder.calls[-1][3], "create")

        listing = (
            "projects/ntubtob-mobile-staging/locations/asia-east1/jobs/"
            f"{push_job.SCHEDULER_JOB}\n"
        )
        recorder = Recorder(listing)
        result = push_job.execute(push_approval(), recorder, Path.cwd())
        self.assertEqual(result["scheduler_action"], "update")
        self.assertEqual(recorder.calls[-1][3], "update")


if __name__ == "__main__":
    unittest.main()
