import base64
import io
import json
import tempfile
import unittest
from datetime import datetime, timedelta, timezone
from pathlib import Path
from types import SimpleNamespace

from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import ec

from tools import apple_sign_in_secret as tool

NOW = datetime(2026, 12, 19, 8, 0, tzinfo=timezone.utc)


def decode(segment):
    return json.loads(base64.urlsafe_b64decode(segment + "=" * (-len(segment) % 4)))


class FakeRunner:
    def __init__(self, exists=True, versions="", add_ok=True):
        self.calls = []
        self.exists = exists
        self.versions = versions
        self.add_ok = add_ok

    def __call__(self, command, **kwargs):
        self.calls.append((command, kwargs.get("input")))
        if command[2] == "describe":
            return SimpleNamespace(returncode=0 if self.exists else 1, stdout="")
        if command[3] == "list":
            return SimpleNamespace(returncode=0, stdout=self.versions)
        return SimpleNamespace(
            returncode=0 if self.add_ok else 1,
            stdout="projects/p/secrets/s/versions/3\n",
        )


class AppleSignInSecretTest(unittest.TestCase):
    def setUp(self):
        key = ec.generate_private_key(ec.SECP256R1())
        self.public_key = key.public_key()
        self.directory = tempfile.TemporaryDirectory()
        self.key_file = Path(self.directory.name) / "AuthKey_FICTKEY001.p8"
        self.key_file.write_bytes(
            key.private_bytes(
                serialization.Encoding.PEM,
                serialization.PrivateFormat.PKCS8,
                serialization.NoEncryption(),
            )
        )

    def tearDown(self):
        self.directory.cleanup()

    def client_args(self, *extra):
        return [
            "client-secret",
            "--key-file",
            str(self.key_file),
            "--key-id",
            "FICTKEY001",
            "--team-id",
            "FICTTEAM01",
            *extra,
        ]

    def test_dry_run_prints_claims_and_never_calls_gcloud(self):
        runner, out = FakeRunner(), io.StringIO()
        code = tool.main(self.client_args(), runner=runner, now=NOW, out=out)
        self.assertEqual(code, 0)
        self.assertEqual(runner.calls, [])
        expiry = (NOW + timedelta(days=tool.DEFAULT_DAYS)).date().isoformat()
        self.assertIn(f"expires={expiry}", out.getvalue())
        self.assertIn("dry run", out.getvalue())
        self.assertNotIn("eyJ", out.getvalue())

    def test_execute_sends_signed_token_only_on_stdin(self):
        runner, out = FakeRunner(), io.StringIO()
        code = tool.main(
            self.client_args("--execute", "--days", "180"),
            runner=runner,
            now=NOW,
            out=out,
        )
        self.assertEqual(code, 0)
        add_command, token = runner.calls[-1]
        self.assertIn("--data-file=-", add_command)
        self.assertNotIn(token, " ".join(add_command))
        self.assertNotIn(token, out.getvalue())
        header, claims = decode(token.split(".")[0]), decode(token.split(".")[1])
        self.assertEqual(header, {"alg": "ES256", "kid": "FICTKEY001", "typ": "JWT"})
        self.assertEqual(claims["iss"], "FICTTEAM01")
        self.assertEqual(claims["sub"], tool.BUNDLE_ID)
        self.assertEqual(claims["aud"], "https://appleid.apple.com")
        self.assertEqual(claims["exp"] - claims["iat"], 180 * 86400)
        self.assertIn("version 3", out.getvalue())

    def test_lifetime_is_bounded_by_apples_six_months(self):
        for days in ("0", "183"):
            with self.subTest(days=days):
                out = io.StringIO()
                code = tool.main(
                    self.client_args("--days", days),
                    runner=FakeRunner(),
                    now=NOW,
                    out=out,
                )
                self.assertEqual(code, 2)
                self.assertIn("--days", out.getvalue())

    def test_bad_identifiers_or_key_are_rejected_without_detail(self):
        out = io.StringIO()
        args = self.client_args()
        args[args.index("FICTTEAM01")] = "lower-case"
        self.assertEqual(tool.main(args, runner=FakeRunner(), now=NOW, out=out), 2)
        self.key_file.write_bytes(b"not a key")
        out = io.StringIO()
        self.assertEqual(
            tool.main(self.client_args(), runner=FakeRunner(), now=NOW, out=out), 2
        )
        self.assertIn("rejected", out.getvalue())

    def test_missing_secret_is_not_created(self):
        runner, out = FakeRunner(exists=False), io.StringIO()
        code = tool.main(self.client_args("--execute"), runner=runner, now=NOW, out=out)
        self.assertEqual(code, 2)
        self.assertEqual(len(runner.calls), 1)
        self.assertIn("gcloud secrets create", out.getvalue())

    def test_credential_key_is_never_replaced(self):
        runner, out = (
            FakeRunner(versions="projects/p/secrets/s/versions/1"),
            io.StringIO(),
        )
        code = tool.main(["credential-key", "--execute"], runner=runner, out=out)
        self.assertEqual(code, 2)
        self.assertTrue(all(call[0][3] != "add" for call in runner.calls[1:]))
        self.assertIn("refuses", out.getvalue())

    def test_first_credential_key_is_a_fernet_key_on_stdin(self):
        runner, out = FakeRunner(), io.StringIO()
        code = tool.main(["credential-key", "--execute"], runner=runner, out=out)
        self.assertEqual(code, 0)
        _, value = runner.calls[-1]
        self.assertEqual(len(base64.urlsafe_b64decode(value)), 32)
        self.assertNotIn(value, out.getvalue())


if __name__ == "__main__":
    unittest.main()
