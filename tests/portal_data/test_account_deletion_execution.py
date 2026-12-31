"""Administrator-run account deletion with fictional data and fake providers."""

import unittest
from datetime import datetime, timedelta, timezone
from unittest.mock import MagicMock, patch
from uuid import uuid4

from alembic import command
from alembic.config import Config
from sqlalchemy import text

from shared_lib.shared_module.portal_data.account_deletion import (
    AccountDeletionRepository,
)
from shared_lib.shared_module.portal_data.account_deletion_execution import (
    AccountDeletionError,
    AccountDeletionExecutor,
    AccountDeletionResult,
)
from tests.portal_data import test_phase_c_lifecycle as phase_c_fixture

NOW = datetime(2035, 1, 1, tzinfo=timezone.utc)


class AccountDeletionExecutorUnitTests(unittest.TestCase):
    def setUp(self):
        self.revoke = MagicMock()
        self.executor = AccountDeletionExecutor(
            MagicMock(), require_admin=MagicMock(), apple_revoke=self.revoke
        )
        self.result = AccountDeletionResult("r", 1, 1, 0, 0)

    def run_with(self, credentials):
        with (
            patch.object(
                self.executor, "_apple_credentials_snapshot", return_value=credentials
            ),
            patch.object(self.executor, "_delete", return_value=self.result) as delete,
        ):
            return self.executor.execute(70, "r"), delete

    def test_admin_check_is_required(self):
        with self.assertRaises(ValueError):
            AccountDeletionExecutor(MagicMock(), require_admin=None)

    def test_invalid_input_is_rejected_before_database(self):
        for actor, request_id in ((True, "r"), ("70", "r"), (70, None)):
            with self.subTest(actor=actor, request_id=request_id):
                with self.assertRaisesRegex(AccountDeletionError, "invalid_input"):
                    self.executor.execute(actor, request_id)

    def test_apple_tokens_are_revoked_before_the_transaction(self):
        credentials = {5: ("h" * 64, b"sealed-one"), 6: ("i" * 64, b"sealed-two")}
        result, delete = self.run_with(credentials)
        self.assertIs(result, self.result)
        self.assertEqual(
            [call.args[0] for call in self.revoke.call_args_list],
            [b"sealed-one", b"sealed-two"],
        )
        delete.assert_called_once_with(70, "r", credentials)

    def test_revocation_failure_changes_nothing(self):
        self.revoke.side_effect = RuntimeError("provider detail")
        with self.assertRaisesRegex(AccountDeletionError, "^apple_revocation_failed$"):
            self.run_with({5: ("h" * 64, b"sealed")})

    def test_apple_identity_requires_configured_revocation(self):
        self.executor.apple_revoke = None
        with self.assertRaisesRegex(
            AccountDeletionError, "apple_revocation_not_configured"
        ):
            self.run_with({5: ("h" * 64, b"sealed")})
        _, delete = self.run_with({})
        delete.assert_called_once()


@unittest.skipUnless(
    phase_c_fixture.DATABASE_URL, "isolated local PostgreSQL URL not configured"
)
class AccountDeletionExecutorPostgresTests(unittest.TestCase):
    setUpClass = classmethod(
        phase_c_fixture.PhaseCLifecyclePostgresTests.setUpClass.__func__
    )
    tearDownClass = classmethod(
        phase_c_fixture.PhaseCLifecyclePostgresTests.tearDownClass.__func__
    )

    def setUp(self):
        phase_c_fixture.PhaseCLifecyclePostgresTests.setUp(self)
        command.upgrade(Config("alembic.ini"), "head")
        self.revoked = []
        self.executor = self.repository.account_deletion_executor(
            apple_revoke=self.revoked.append
        )
        self.target = self.seed_target()

    def scalar(self, sql, **values):
        with self.engine.connect() as connection:
            return connection.scalar(text(sql), values)

    def seed_target(self):
        session_id = str(uuid4())
        request_id = str(uuid4())
        with self.engine.begin() as connection:

            def run(sql, **values):
                result = connection.execute(text(sql), values)
                return result.scalar() if result.returns_rows else None

            person_id = run(
                "INSERT INTO ntubtob.people (display_name, portal_access_level,"
                " portal_status, version, created_at, updated_at)"
                " VALUES ('Fictional Leaver', 'basic', 'active', 1, now(), now())"
                " RETURNING id"
            )
            run(
                "INSERT INTO ntubtob.members (id, name, person_id)"
                " VALUES (7002, 'Fictional Leaver Member', :p)",
                p=person_id,
            )
            line_id, apple_id = (
                run(
                    "INSERT INTO ntubtob.auth_identities (provider, provider_subject,"
                    " person_id, status, created_at, updated_at) VALUES"
                    " (:provider, :subject, :p, 'linked', now(), now()) RETURNING id",
                    provider=provider,
                    subject=subject,
                    p=person_id,
                )
                for provider, subject in (
                    ("line", "fake-line-leaver"),
                    ("apple", "fake-apple-leaver"),
                )
            )
            run(
                "INSERT INTO ntubtob.line_users (nickname, line_user_id, member_id,"
                " has_replied, ignored) VALUES ('Fictional LINE name',"
                " 'fake-line-leaver', 7002, false, false)"
            )
            run(
                "INSERT INTO ntubtob.mobile_sessions (id, auth_identity_id, person_id,"
                " installation_id_hash, platform, status, access_epoch,"
                " refresh_family_expires_at, created_at, updated_at) VALUES"
                " (:s, :i, :p, :h, 'ios', 'active', 1, :exp, now(), now())",
                s=session_id,
                i=apple_id,
                p=person_id,
                h="f" * 64,
                exp=NOW + timedelta(days=30),
            )
            run(
                "INSERT INTO ntubtob.mobile_device_registrations (person_id,"
                " session_id, installation_id_hash, platform, provider, token_hash,"
                " status, created_at, updated_at) VALUES (:p, :s, :h, 'ios', 'fake',"
                " :t, 'active', now(), now())",
                p=person_id,
                s=session_id,
                h="f" * 64,
                t="a" * 64,
            )
            run(
                "INSERT INTO ntubtob.mobile_notification_preferences (person_id,"
                " app_first, decline_count, updated_at) VALUES (:p, true, 0, now())",
                p=person_id,
            )
            run(
                "INSERT INTO ntubtob.attendance_pauses (person_id,"
                " paused_by_person_id, paused_at) VALUES (:p, :p, now())",
                p=person_id,
            )
            run(
                "INSERT INTO ntubtob.apple_provider_credentials (auth_identity_id,"
                " encrypted_refresh_token, refresh_token_hash, status, created_at,"
                " updated_at) VALUES (:i, :tok, :h, 'active', now(), now())",
                i=apple_id,
                tok=b"fake-sealed-token",
                h="b" * 64,
            )
            thread_id = run(
                "INSERT INTO ntubtob.identity_review_threads (auth_identity_id,"
                " status, last_activity_at, created_at, updated_at) VALUES"
                " (:i, 'open', now(), now(), now()) RETURNING id",
                i=apple_id,
            )
            run(
                "INSERT INTO ntubtob.identity_review_messages (thread_id, sender_role,"
                " body, body_redacted, created_at) VALUES (:t, 'applicant',"
                " 'Fictional introduction', false, now())",
                t=thread_id,
            )
            run(
                "INSERT INTO ntubtob.account_deletion_requests (id, person_id, status,"
                " requested_at) VALUES (:r, :p, 'requested', now())",
                r=request_id,
                p=person_id,
            )
        return {
            "person_id": person_id,
            "request_id": request_id,
            "identity_ids": (line_id, apple_id),
        }

    def test_pending_list_names_person_and_linked_providers(self):
        (item,) = self.executor.list_pending()
        self.assertEqual(item.request_id, self.target["request_id"])
        self.assertEqual(item.display_name, "Fictional Leaver")
        self.assertEqual(item.providers, ("apple", "line"))

    def test_execute_deletes_account_and_keeps_team_person(self):
        receipts = AccountDeletionRepository(self.engine)
        request_id = self.target["request_id"]
        self.assertEqual(receipts.outcome(request_id), "requested")
        result = self.executor.execute(self.admin_person_id, self.target["request_id"])
        self.assertEqual(receipts.outcome(request_id), "completed")
        self.assertEqual(receipts.outcome(str(uuid4())), "unknown")
        self.assertEqual((result.identities, result.sessions), (2, 1))
        self.assertEqual(self.revoked, [b"fake-sealed-token"])
        person_id = self.target["person_id"]
        for table in (
            "account_deletion_requests",
            "mobile_sessions",
            "mobile_device_registrations",
            "mobile_notification_preferences",
            "attendance_pauses",
            "apple_provider_credentials",
            "identity_review_threads",
            "identity_review_messages",
        ):
            with self.subTest(table=table):
                self.assertEqual(
                    self.scalar(f"SELECT count(*) FROM ntubtob.{table}"), 0
                )
        self.assertEqual(
            self.scalar(
                "SELECT count(*) FROM ntubtob.auth_identities WHERE person_id = :p"
                " OR provider_subject LIKE 'fake-%leaver'",
                p=person_id,
            ),
            0,
        )
        self.assertEqual(
            self.scalar(
                "SELECT count(*) FROM ntubtob.auth_identities WHERE status ="
                " 'disabled' AND provider_subject LIKE 'deleted:%'"
            ),
            2,
        )
        self.assertEqual(
            self.scalar(
                "SELECT nickname || '|' || member_id FROM ntubtob.line_users"
                " WHERE line_user_id LIKE 'deleted:%' AND ignored"
            ),
            "已刪除帳號|7002",
        )
        self.assertEqual(
            self.scalar(
                "SELECT display_name FROM ntubtob.people WHERE id = :p", p=person_id
            ),
            "Fictional Leaver",
        )
        self.assertEqual(
            self.scalar(
                "SELECT count(*) FROM ntubtob.access_audit WHERE action ="
                " 'identity_disabled' AND target_person_id = :p"
                " AND actor_person_id = :a",
                p=person_id,
                a=self.admin_person_id,
            ),
            2,
        )
        self.assertIsNotNone(
            self.repository.resolve_line_principal("fake-admin-subject")
        )
        with self.assertRaisesRegex(AccountDeletionError, "request_not_found"):
            self.executor.execute(self.admin_person_id, self.target["request_id"])

    def test_non_admin_and_self_execution_change_nothing(self):
        for actor, code in (
            (self.target["person_id"], "self_deletion_not_allowed"),
            (999999, "active_admin_required"),
        ):
            with self.subTest(code=code):
                with self.assertRaisesRegex(AccountDeletionError, code):
                    self.executor.execute(actor, self.target["request_id"])
        self.assertEqual(
            self.scalar("SELECT count(*) FROM ntubtob.account_deletion_requests"), 1
        )
        self.assertEqual(
            self.scalar(
                "SELECT count(*) FROM ntubtob.auth_identities WHERE person_id = :p",
                p=self.target["person_id"],
            ),
            2,
        )

    def test_failed_revocation_and_changed_credentials_change_nothing(self):
        def fail(_token):
            raise RuntimeError("fake provider failure")

        failing = self.repository.account_deletion_executor(apple_revoke=fail)
        with self.assertRaisesRegex(AccountDeletionError, "apple_revocation_failed"):
            failing.execute(self.admin_person_id, self.target["request_id"])

        def rotate(_token):
            with self.engine.begin() as connection:
                connection.execute(
                    text(
                        "UPDATE ntubtob.apple_provider_credentials"
                        " SET refresh_token_hash = :h"
                    ),
                    {"h": "c" * 64},
                )

        rotating = self.repository.account_deletion_executor(apple_revoke=rotate)
        with self.assertRaisesRegex(AccountDeletionError, "apple_credentials_changed"):
            rotating.execute(self.admin_person_id, self.target["request_id"])
        self.assertEqual(
            self.scalar("SELECT count(*) FROM ntubtob.apple_provider_credentials"), 1
        )
        self.assertEqual(
            self.scalar("SELECT count(*) FROM ntubtob.account_deletion_requests"), 1
        )


if __name__ == "__main__":
    unittest.main()
