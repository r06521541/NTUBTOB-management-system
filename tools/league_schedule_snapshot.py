"""Save the league schedule JSON to GCS from the Owner's computer.

Temporary (2026-12-23): the league site answers Cloud Run with a bot-check
page, so ``game-crawl`` falls back to this snapshot. Delete this tool, the
scheduled task and the bucket once the league lets Cloud Run in again.

The request is a plain ``requests.get`` with a timeout, made once. A response
that is not schedule JSON (such as the "One moment, please..." page) stops the
run; this tool never tries to pass a bot check.

Dry run by default; ``--execute`` uploads with the Owner's ``gcloud`` login::

    python tools/league_schedule_snapshot.py --bucket BUCKET --execute
"""

from __future__ import annotations

import argparse
import shutil
import subprocess
import sys
import tempfile
from datetime import datetime, timezone
from pathlib import Path

REPOSITORY_ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(REPOSITORY_ROOT / "functions" / "game_crawl"))

from league_schedule import (  # noqa: E402
    DEFAULT_SNAPSHOT_OBJECT,
    REQUEST_TIMEOUT_SECONDS,
    SNAPSHOT_FETCHED_AT_KEY,
    schedule_data_url,
)

PROJECT = "ntubtob-schedule-405614"
REGION = "asia-east1"
FUNCTION_NAME = "game-crawl"
GCLOUD_TIMEOUT_SECONDS = 120


class SnapshotError(RuntimeError):
    pass


def gcloud(*arguments: str) -> str:
    executable = shutil.which("gcloud")
    if executable is None:
        raise SnapshotError("gcloud is not installed or not on PATH")
    result = subprocess.run(
        [executable, *arguments],
        capture_output=True,
        text=True,
        timeout=GCLOUD_TIMEOUT_SECONDS,
    )
    if result.returncode != 0:
        # gcloud's stderr has no secrets but may be long; the command is enough.
        raise SnapshotError(f"gcloud {arguments[0]} {arguments[1]} failed")
    return result.stdout.strip()


def schedule_page_url() -> str:
    url = gcloud(
        "functions",
        "describe",
        FUNCTION_NAME,
        "--region",
        REGION,
        "--project",
        PROJECT,
        "--format=value(serviceConfig.environmentVariables.SCHEDULE_WEBSITE_URL)",
    )
    if not url.startswith("https://"):
        raise SnapshotError("game-crawl has no SCHEDULE_WEBSITE_URL")
    return url


def fetch_schedule(data_url: str) -> tuple[bytes, int]:
    import requests

    response = requests.get(data_url, timeout=REQUEST_TIMEOUT_SECONDS)
    if response.status_code != 200:
        raise SnapshotError(f"league answered HTTP {response.status_code}")
    try:
        rows = response.json()
    except ValueError:
        raise SnapshotError(
            "league answered with something other than JSON "
            "(likely the bot-check page); not retrying"
        ) from None
    if not isinstance(rows, list) or not rows:
        raise SnapshotError("league schedule is not a non-empty list")
    if not all(isinstance(row, dict) for row in rows):
        raise SnapshotError("league schedule rows are not objects")
    return response.content, len(rows)


def upload(body: bytes, bucket: str, object_name: str, fetched_at: str) -> None:
    with tempfile.TemporaryDirectory() as directory:
        path = Path(directory) / "get_allschedule.json"
        path.write_bytes(body)
        gcloud(
            "storage",
            "cp",
            str(path),
            f"gs://{bucket}/{object_name}",
            "--content-type=application/json",
            f"--custom-metadata={SNAPSHOT_FETCHED_AT_KEY}={fetched_at}",
        )


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--bucket", required=True)
    parser.add_argument("--object", default=DEFAULT_SNAPSHOT_OBJECT)
    parser.add_argument(
        "--schedule-url",
        help="league schedule.php URL; default: read from game-crawl's settings",
    )
    parser.add_argument("--execute", action="store_true", help="upload to GCS")
    args = parser.parse_args(argv)

    try:
        data_url = schedule_data_url(args.schedule_url or schedule_page_url())
        body, row_count = fetch_schedule(data_url)
        fetched_at = datetime.now(timezone.utc).isoformat(timespec="seconds")
        target = f"gs://{args.bucket}/{args.object}"
        if not args.execute:
            print(f"dry-run rows={row_count} bytes={len(body)} target={target}")
            return 0
        upload(body, args.bucket, args.object, fetched_at)
    except Exception as error:
        print(f"snapshot failed: {error}", file=sys.stderr)
        return 1
    print(f"uploaded rows={row_count} bytes={len(body)} fetched_at={fetched_at}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
