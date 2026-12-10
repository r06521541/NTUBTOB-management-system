"""Administrator-run account deletion routes with fake repositories only."""

import os
import unittest
from datetime import datetime, timezone
from importlib import import_module
from types import SimpleNamespace
from unittest.mock import MagicMock, patch

import test_admin_security as admin_fixture
from cryptography.fernet import Fernet

from shared_lib.shared_module.portal_data.account_deletion_execution import (
    AccountDeletionError,
    PendingAccountDeletion,
)

REQUEST_ID = "00000000-0000-4000-8000-000000000001"


class AccountDeletionAdminRoutesTests(unittest.TestCase):
    setUpClass = classmethod(admin_fixture.MemberMatchingRouteTest.setUpClass.__func__)
    tearDownClass = classmethod(
        admin_fixture.MemberMatchingRouteTest.tearDownClass.__func__
    )
    _module = staticmethod(admin_fixture.MemberMatchingRouteTest._module)
    login = admin_fixture.MemberMatchingRouteTest.login
    get_csrf_token = admin_fixture.MemberMatchingRouteTest.get_csrf_token

    def setUp(self):
        admin_fixture.MemberMatchingRouteTest.setUp(self)
        self.token = self.get_csrf_token()
        with self.client.session_transaction() as values:
            values.update(person_id=70, auth_identity_id=71)
        self.executor = MagicMock()
        self.executor.list_pending.return_value = (
            PendingAccountDeletion(
                REQUEST_ID,
                80,
                "Fictional Applicant",
                datetime(2035, 1, 2, 3, 4, tzinfo=timezone.utc),
                ("apple", "line"),
            ),
        )
        self.repository = MagicMock()
        self.repository.resolve_line_principal.return_value = SimpleNamespace(
            person=SimpleNamespace(id=70, member_id=7),
            identity=SimpleNamespace(id=71),
        )
        self.repository.account_deletion_executor.return_value = self.executor
        for patcher in (
            patch.dict(
                os.environ,
                {
                    "WEB_PORTAL_ADMIN_MEMBER_IDS": "7",
                    "WEB_PORTAL_IDENTITY_MAINTENANCE_ENABLED": "true",
                    "PORTAL_DATA_PHASE_C_ENABLED": "true",
                },
            ),
            patch.object(
                self.app_module, "phase_c_repository", return_value=self.repository
            ),
            patch.object(
                self.app_module, "apple_revoke_from_environment", return_value=None
            ),
        ):
            patcher.start()
            self.addCleanup(patcher.stop)

    def post(self, **values):
        return self.client.post(
            "/manage/account-deletions/execute",
            data={
                "csrf_token": self.token,
                "request_id": REQUEST_ID,
                "confirm": "yes",
                **values,
            },
        )

    def test_pending_list_shows_request_and_confirmation_form(self):
        response = self.client.get("/manage/account-deletions")
        self.assertEqual(response.status_code, 200)
        body = response.get_data(as_text=True)
        self.assertIn("Fictional Applicant", body)
        # 03:04 UTC is shown in Taipei time.
        self.assertIn("2035-01-02 11:04", body)
        self.assertNotIn("UTC", body)
        self.assertIn("apple、line", body)
        self.assertIn(f'value="{REQUEST_ID}"', body)
        self.assertIn('name="confirm" value="yes" required', body)
        self.assertIn("30 天內完成", body)

    def test_execute_runs_executor_for_session_admin_and_redirects(self):
        response = self.post()
        self.assertEqual(response.status_code, 302)
        self.assertIn("done=1", response.headers["Location"])
        self.repository.account_deletion_executor.assert_called_with(apple_revoke=None)
        self.executor.execute.assert_called_once_with(70, REQUEST_ID)

    def test_missing_confirmation_or_request_id_is_rejected(self):
        for values in ({"confirm": ""}, {"request_id": ""}):
            with self.subTest(values=values):
                self.assertEqual(self.post(**values).status_code, 400)
        self.executor.execute.assert_not_called()

    def test_known_error_codes_are_shown_without_internal_details(self):
        self.executor.execute.side_effect = AccountDeletionError(
            "apple_revocation_failed"
        )
        response = self.post()
        self.assertIn("error=apple_revocation_failed", response.headers["Location"])
        page = self.client.get(response.headers["Location"]).get_data(as_text=True)
        self.assertIn("Apple 撤銷授權失敗，未做任何變更", page)
        self.executor.execute.side_effect = RuntimeError("driver detail secret")
        response = self.post()
        self.assertIn("error=failed", response.headers["Location"])
        page = self.client.get(response.headers["Location"]).get_data(as_text=True)
        self.assertNotIn("driver detail", page)

    def test_admin_csrf_maintenance_and_freeze_are_not_bypassed(self):
        for environment, values, expected in (
            ({"WEB_PORTAL_ADMIN_MEMBER_IDS": "8"}, {}, 403),
            ({}, {"csrf_token": "invalid"}, 400),
            ({"WEB_PORTAL_IDENTITY_MAINTENANCE_ENABLED": "false"}, {}, 503),
            ({"PORTAL_DATA_ROLLOUT_FREEZE_ENABLED": "true"}, {}, 503),
        ):
            with (
                self.subTest(environment=environment),
                patch.dict(os.environ, environment),
            ):
                self.assertEqual(self.post(**values).status_code, expected)
        self.executor.execute.assert_not_called()

    def test_non_admin_cannot_view_list(self):
        with patch.dict(os.environ, {"WEB_PORTAL_ADMIN_MEMBER_IDS": "8"}):
            self.assertEqual(
                self.client.get("/manage/account-deletions").status_code, 403
            )


class AppleRevokeCompositionTests(unittest.TestCase):
    def setUp(self):
        self.key = Fernet.generate_key().decode("ascii")
        self.revoker = MagicMock()
        self.revoker.revoke.return_value = "succeeded"
        self.environment = {
            "MOBILE_API_APPLE_AUDIENCE": "fake.client.id",
            "MOBILE_API_APPLE_CLIENT_SECRET": "fake-client-secret",
            "MOBILE_API_APPLE_PROVIDER_CREDENTIAL_KEY": self.key,
        }

    def build(self, environment=None):
        # Imported lazily: test_admin_security puts the app on sys.path.
        module = import_module("account_deletion_admin")
        return module.apple_revoke_from_environment(
            self.environment if environment is None else environment,
            revoker_factory=lambda: self.revoker,
        )

    def test_unconfigured_environment_returns_none(self):
        for name in self.environment:
            with self.subTest(missing=name):
                values = dict(self.environment)
                values[name] = ""
                self.assertIsNone(self.build(values))

    def test_decrypts_and_revokes_with_configured_client(self):
        sealed = Fernet(self.key.encode("ascii")).encrypt(b"fake-refresh-token")
        self.build()(sealed)
        self.revoker.revoke.assert_called_once_with(
            client_id="fake.client.id",
            client_secret="fake-client-secret",
            token="fake-refresh-token",
        )

    def test_unconfirmed_revocation_raises(self):
        self.revoker.revoke.return_value = "manual_action_needed"
        sealed = Fernet(self.key.encode("ascii")).encrypt(b"fake-refresh-token")
        with self.assertRaises(RuntimeError):
            self.build()(sealed)


if __name__ == "__main__":
    unittest.main()
