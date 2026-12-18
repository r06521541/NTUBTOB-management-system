"""Rotate the Sign in with Apple runtime Secrets without echoing them.

Owner-run helper. The .p8 key stays on the Owner's machine; the signed client
secret (an ES256 JWT that Apple accepts for at most six months) and the Fernet
provider-credential key go straight to Secret Manager over stdin. Nothing secret
is printed, logged or written to disk.

Dry run (default) validates the key and prints only non-secret claims and the
expiry date. ``--execute`` adds one new version to an existing Secret.
"""

import argparse
import base64
import os
import subprocess
import sys
from datetime import datetime, timezone
from pathlib import Path

from tools import ios_testflight_inputs as inputs

PROJECT_ID = "ntubtob-schedule-405614"
BUNDLE_ID = "tw.org.ntubtob.portal"
CLIENT_SECRET_NAME = "mobile-api-apple-client-secret"
CREDENTIAL_KEY_NAME = "mobile-api-apple-provider-credential-key"
DEFAULT_DAYS = 170
MAX_DAYS = inputs.APPLE_LOGIN_MAX_TTL_SECONDS // 86400


class SecretToolError(Exception):
    """Safe, secret-free failure message."""


def build_client_secret(pem, *, key_id, team_id, bundle_id, days, now):
    if type(days) is not int or not 1 <= days <= MAX_DAYS:
        raise SecretToolError(f"--days must be between 1 and {MAX_DAYS}")
    try:
        material = inputs.load_apple_login_key(
            pem, key_id=key_id, team=team_id, bundle=bundle_id
        )
        return inputs.apple_login_jwt(material, now=now, ttl_seconds=days * 86400)
    except inputs.InputError as error:
        raise SecretToolError(f"Apple key or identifiers rejected: {error}") from None


def new_credential_key():
    return base64.urlsafe_b64encode(os.urandom(32)).decode("ascii")


def add_secret_version(
    name, value, *, project, runner=subprocess.run, require_empty=False
):
    """Add one version to an existing Secret; the value only travels on stdin."""
    gcloud = "gcloud.cmd" if os.name == "nt" else "gcloud"
    exists = runner(
        [
            gcloud,
            "secrets",
            "describe",
            name,
            "--project",
            project,
            "--format=value(name)",
        ],
        capture_output=True,
        text=True,
    )
    if exists.returncode != 0:
        raise SecretToolError(
            f"Secret {name} does not exist; create it first (Owner approval): "
            f"gcloud secrets create {name} --project {project} "
            "--replication-policy=automatic"
        )
    if require_empty:
        versions = runner(
            [
                gcloud,
                "secrets",
                "versions",
                "list",
                name,
                "--project",
                project,
                "--limit=1",
                "--format=value(name)",
            ],
            capture_output=True,
            text=True,
        )
        if versions.returncode != 0 or versions.stdout.strip():
            raise SecretToolError(
                f"{name} already has a version. Replacing this key would make every "
                "stored Apple credential unreadable, so the tool refuses."
            )
    result = runner(
        [
            gcloud,
            "secrets",
            "versions",
            "add",
            name,
            "--project",
            project,
            "--data-file=-",
            "--format=value(name)",
        ],
        input=value,
        capture_output=True,
        text=True,
    )
    if result.returncode != 0:
        raise SecretToolError(f"Adding a version to {name} failed; nothing printed")
    return result.stdout.strip().rsplit("/", 1)[-1]


def parse_args(argv):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    sub = parser.add_subparsers(dest="command", required=True)
    client = sub.add_parser("client-secret", help="sign and store the client secret")
    client.add_argument("--key-file", required=True, type=Path)
    client.add_argument("--key-id", required=True)
    client.add_argument("--team-id", required=True)
    client.add_argument("--bundle-id", default=BUNDLE_ID)
    client.add_argument("--days", type=int, default=DEFAULT_DAYS)
    client.add_argument("--secret", default=CLIENT_SECRET_NAME)
    client.add_argument("--project", default=PROJECT_ID)
    client.add_argument("--execute", action="store_true")
    credential = sub.add_parser(
        "credential-key", help="generate and store the provider credential key"
    )
    credential.add_argument("--secret", default=CREDENTIAL_KEY_NAME)
    credential.add_argument("--project", default=PROJECT_ID)
    credential.add_argument("--execute", action="store_true")
    return parser.parse_args(argv)


def main(argv=None, *, runner=subprocess.run, now=None, out=sys.stdout):
    args = parse_args(argv)
    now = now or datetime.now(timezone.utc).replace(microsecond=0)
    try:
        if args.command == "client-secret":
            try:
                pem = args.key_file.read_bytes()
            except OSError:
                raise SecretToolError("Cannot read --key-file") from None
            token = build_client_secret(
                pem,
                key_id=args.key_id,
                team_id=args.team_id,
                bundle_id=args.bundle_id,
                days=args.days,
                now=now,
            )
            print(
                f"client secret: kid={args.key_id} iss={args.team_id} "
                f"sub={args.bundle_id} expires={token.expires_at.date().isoformat()}",
                file=out,
            )
            value = token.value
        else:
            value = new_credential_key()
            print("provider credential key: new random Fernet key", file=out)
        if not args.execute:
            print(f"dry run: would add a version to {args.secret}", file=out)
            return 0
        version = add_secret_version(
            args.secret,
            value,
            project=args.project,
            runner=runner,
            require_empty=args.command == "credential-key",
        )
        print(f"added {args.secret} version {version}", file=out)
        return 0
    except SecretToolError as error:
        print(f"error: {error}", file=out)
        return 2


if __name__ == "__main__":
    sys.exit(main())
