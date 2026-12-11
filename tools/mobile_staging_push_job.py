"""Create or update the staging push drain Cloud Run Job and its schedule.

Uses the promoted image from a candidate approval. Without ``--execute`` it
prints the exact gcloud commands (Secret references only, never values). With
``--execute`` it runs them once, in order: job deploy, invoker binding for the
scheduler identity on that one job, then scheduler create-or-update.
Staging project only; FCM sends need the runtime service account to hold the
Firebase Cloud Messaging role, which is granted separately.
"""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path
from typing import Sequence

try:
    from .mobile_staging_contract import (
        PRODUCTION_PROJECT,
        REGION,
        StagingContractError,
        load_approval,
    )
    from .mobile_staging_operator import Runner, run_command
except ImportError:  # pragma: no cover
    from mobile_staging_contract import (
        PRODUCTION_PROJECT,
        REGION,
        StagingContractError,
        load_approval,
    )
    from mobile_staging_operator import Runner, run_command

JOB = "mobile-push-drain-staging"
SCHEDULER_JOB = "mobile-push-drain-staging-every-minute"
SCHEDULE = "* * * * *"
JOB_SECRETS = ("PORTAL_DATA_DATABASE_URL", "MOBILE_PUSH_TOKEN_KEY")


def _require_ready(approval: dict) -> None:
    if approval["approval_phase"] != "candidate":
        raise StagingContractError("Push job requires a candidate approval")
    if approval["project"] == PRODUCTION_PROJECT:
        raise StagingContractError("Push job is staging only")
    missing = [
        name for name in JOB_SECRETS if name not in approval["runtime_secret_refs"]
    ]
    if missing:
        raise StagingContractError("Push job Secret references are missing")


def job_command(approval: dict) -> list[str]:
    refs = approval["runtime_secret_refs"]
    return [
        "gcloud",
        "run",
        "jobs",
        "deploy",
        JOB,
        "--project",
        approval["project"],
        "--region",
        REGION,
        "--image",
        f"{approval['image_uri']}@{approval['image_digest']}",
        "--service-account",
        approval["service_account"],
        "--command",
        "python",
        "--args",
        "push_drain.py",
        "--set-secrets",
        ",".join(f"{name}={refs[name]}" for name in JOB_SECRETS),
        "--set-env-vars",
        f"MOBILE_PUSH_FCM_PROJECT={approval['project']}",
        "--tasks",
        "1",
        "--max-retries",
        "0",
        "--task-timeout",
        "120s",
        "--quiet",
    ]


def invoker_command(approval: dict) -> list[str]:
    return [
        "gcloud",
        "run",
        "jobs",
        "add-iam-policy-binding",
        JOB,
        "--project",
        approval["project"],
        "--region",
        REGION,
        "--member",
        f"serviceAccount:{approval['service_account']}",
        "--role",
        "roles/run.invoker",
        "--quiet",
    ]


def scheduler_command(approval: dict, action: str) -> list[str]:
    project = approval["project"]
    return [
        "gcloud",
        "scheduler",
        "jobs",
        action,
        "http",
        SCHEDULER_JOB,
        "--project",
        project,
        "--location",
        REGION,
        "--schedule",
        SCHEDULE,
        "--time-zone",
        "Asia/Taipei",
        "--http-method",
        "POST",
        "--uri",
        f"https://run.googleapis.com/v2/projects/{project}/locations/{REGION}"
        f"/jobs/{JOB}:run",
        "--oauth-service-account-email",
        approval["service_account"],
        "--quiet",
    ]


def scheduler_exists(approval: dict, runner: Runner, cwd: Path) -> bool:
    listing = runner(
        [
            "gcloud",
            "scheduler",
            "jobs",
            "list",
            "--project",
            approval["project"],
            "--location",
            REGION,
            "--format",
            "value(name)",
        ],
        cwd,
    ).stdout
    return any(line.rsplit("/", 1)[-1] == SCHEDULER_JOB for line in listing.split())


def plan(approval: dict) -> list[list[str]]:
    _require_ready(approval)
    return [
        job_command(approval),
        invoker_command(approval),
        scheduler_command(approval, "create|update"),
    ]


def execute(approval: dict, runner: Runner, cwd: Path) -> dict:
    _require_ready(approval)
    runner(job_command(approval), cwd)
    runner(invoker_command(approval), cwd)
    action = "update" if scheduler_exists(approval, runner, cwd) else "create"
    runner(scheduler_command(approval, action), cwd)
    return {"job": JOB, "scheduler": SCHEDULER_JOB, "scheduler_action": action}


def main(argv: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--approval", required=True, type=Path)
    parser.add_argument("--execute", action="store_true")
    args = parser.parse_args(argv)
    try:
        approval = load_approval(args.approval)
        if args.execute:
            result = execute(approval, run_command, Path.cwd())
        else:
            result = {"plan": [" ".join(command) for command in plan(approval)]}
    except StagingContractError as error:
        print(f"error: {error}", file=sys.stderr)
        return 2
    print(json.dumps(result, ensure_ascii=False, indent=2))
    return 0


if __name__ == "__main__":  # pragma: no cover
    raise SystemExit(main())
