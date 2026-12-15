"""App membership management against a real PostgreSQL schema.

The service is wired exactly as the mobile API bootstrap wires it for
``legacy_allowlist`` authority, so these tests prove that an allowlisted
administrator can read the directory and that every write lands in the
existing audited tables.
"""

import os
import sys
import unittest
from datetime import datetime, timedelta
from pathlib import Path

SHARED_LIB_ROOT = Path(__file__).resolve().parents[2] / "shared_lib"
if str(SHARED_LIB_ROOT) not in sys.path:
    sys.path.insert(0, str(SHARED_LIB_ROOT))

from alembic import command
from alembic.config import Config
from shared_module.mobile_api import Conflict, MobilePrincipal, PermissionDenied
from shared_module.mobile_membership import (
    MembershipAdminService,
    MembershipMaintenanceUnavailable,
)
from shared_module.portal_data.identity_lifecycle import IdentityLifecycleRepository
from shared_module.portal_data.local_database import require_local_database_url
from shared_module.portal_data.repository import PostgresTeamPortalRepository
from shared_module.settings import local_timezone
from sqlalchemy import create_engine, text

from tools.setup_portal_data_legacy import main as setup_legacy_fixture

DATABASE_URL = os.environ.get("PORTAL_DATA_TEST_DATABASE_URL") or os.environ.get(
    "PORTAL_DATA_DATABASE_URL"
)
ADMIN_MEMBER_ID = 7101
TARGET_MEMBER_ID = 7102


def _day(offset: int) -> str:
    return (datetime.now(local_timezone).date() + timedelta(days=offset)).isoformat()


@unittest.skipUnless(DATABASE_URL, "PostgreSQL membership tests need a local test DB")
class MobileMembershipPostgresTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.engine = create_engine(require_local_database_url(DATABASE_URL))

    @classmethod
    def tearDownClass(cls):
        cls.engine.dispose()

    def setUp(self):
        with self.engine.begin() as connection:
            connection.execute(text("DROP SCHEMA IF EXISTS ntubtob CASCADE"))
        setup_legacy_fixture()
        config = Config("alembic.ini")
        config.set_main_option("sqlalchemy.url", DATABASE_URL)
        command.upgrade(config, "head")
        self.admin = self._person("虛構管理者", member_id=ADMIN_MEMBER_ID)
        self.writes_enabled = True
        admin_ids = frozenset({ADMIN_MEMBER_ID})
        # Same wiring as apps/mobile_api/bootstrap.py in legacy_allowlist mode.
        self.service = MembershipAdminService(
            IdentityLifecycleRepository(
                self.engine, admin_ids, authority_mode="legacy_allowlist"
            ),
            PostgresTeamPortalRepository(
                self.engine, admin_ids, allow_persisted_event_managers=True
            ),
            identity_writes_enabled=lambda: self.writes_enabled,
        )

    def _person(self, name, *, member_id=None, linked=True):
        with self.engine.begin() as connection:
            person_id = connection.scalar(
                text(
                    "INSERT INTO ntubtob.people (display_name, portal_access_level, "
                    "portal_status, version, created_at, updated_at) "
                    "VALUES (:name, 'basic', 'active', 1, now(), now()) RETURNING id"
                ),
                {"name": name},
            )
            if member_id is not None:
                connection.execute(
                    text(
                        "INSERT INTO ntubtob.members (id, name, person_id) "
                        "VALUES (:id, :name, :person_id)"
                    ),
                    {"id": member_id, "name": name, "person_id": person_id},
                )
            identity_id = None
            if linked:
                identity_id = connection.scalar(
                    text(
                        "INSERT INTO ntubtob.auth_identities (provider, "
                        "provider_subject, person_id, status, created_at, updated_at) "
                        "VALUES ('line', :subject, :person_id, 'linked', now(), now()) "
                        "RETURNING id"
                    ),
                    {"subject": f"fake-membership-{person_id}", "person_id": person_id},
                )
        return MobilePrincipal(
            f"session-{person_id}", person_id, identity_id, "basic", name, 1
        )

    def _person_entry(self, person_id):
        directory = self.service.directory(self.admin)
        return next(
            item
            for item in directory["people"]
            if item["person_id"] == f"person_{person_id}"
        )

    def _qualification(self, person_id, name):
        return next(
            item
            for item in self._person_entry(person_id)["qualifications"]
            if item["qualification"] == name
        )

    def _count(self, sql, **params):
        with self.engine.connect() as connection:
            return connection.scalar(text(sql), params)

    def test_only_the_allowlisted_admin_reads_the_directory(self):
        basic = self._person("虛構一般成員")

        self.assertEqual(self.service.access(self.admin), {"admin": True})
        self.assertEqual(self.service.access(basic), {"admin": False})
        with self.assertRaises(PermissionDenied):
            self.service.directory(basic)
        directory = self.service.directory(self.admin)
        self.assertIn(
            f"person_{basic.person_id}",
            {item["person_id"] for item in directory["people"]},
        )
        self.assertTrue(directory["identity_writes_enabled"])

    def test_guest_grant_extend_and_revoke_are_versioned_and_audited(self):
        guest = self._person("虛構客座", linked=False)
        key = f"person_{guest.person_id}"

        self.service.change_guest(
            self.admin,
            key,
            {
                "action": "grant",
                "expected_version": 0,
                "valid_from": _day(-1),
                "valid_until": _day(30),
                "reason": "虛構客座核發",
                "request_id": "app-guest-grant",
            },
        )
        granted = self._qualification(guest.person_id, "guest_player")
        self.assertEqual((granted["state"], granted["version"]), ("active", 1))

        with self.assertRaises(Conflict):
            self.service.change_guest(
                self.admin,
                key,
                {
                    "action": "extend",
                    "expected_version": 0,
                    "valid_until": _day(60),
                    "reason": "過期版本",
                    "request_id": "app-guest-stale",
                },
            )
        self.service.change_guest(
            self.admin,
            key,
            {
                "action": "extend",
                "expected_version": 1,
                "valid_until": _day(60),
                "reason": "虛構客座延長",
                "request_id": "app-guest-extend",
            },
        )
        extended = self._qualification(guest.person_id, "guest_player")
        self.assertEqual(extended["version"], 2)
        self.assertGreater(extended["valid_until"], granted["valid_until"])

        replay = self.service.change_guest(
            self.admin,
            key,
            {
                "action": "extend",
                "expected_version": 1,
                "valid_until": _day(60),
                "reason": "虛構客座延長",
                "request_id": "app-guest-extend",
            },
        )
        self.assertTrue(replay["replayed"])

        self.service.change_guest(
            self.admin,
            key,
            {
                "action": "revoke",
                "expected_version": 2,
                "reason": "虛構客座撤銷",
                "request_id": "app-guest-revoke",
            },
        )
        self.assertEqual(
            self._qualification(guest.person_id, "guest_player")["state"], "revoked"
        )
        self.assertEqual(
            self._count(
                "SELECT count(*) FROM ntubtob.guest_qualification_audits "
                "WHERE target_person_id=:person_id",
                person_id=guest.person_id,
            ),
            3,
        )

    def test_roster_member_cannot_become_a_guest(self):
        member = self._person("虛構名冊成員", member_id=TARGET_MEMBER_ID)

        with self.assertRaises(Conflict):
            self.service.change_guest(
                self.admin,
                f"person_{member.person_id}",
                {
                    "action": "grant",
                    "expected_version": 0,
                    "valid_from": _day(0),
                    "valid_until": _day(30),
                    "reason": "名冊成員不可當客座",
                    "request_id": "app-guest-member",
                },
            )

    def test_affiliate_grant_and_revoke_write_the_access_audit(self):
        target = self._person("虛構附屬人員")
        key = f"person_{target.person_id}"

        self.service.change_qualification(
            self.admin,
            key,
            {
                "qualification": "affiliate",
                "action": "grant",
                "reason": "虛構附屬核發",
                "request_id": "app-affiliate-grant",
            },
        )
        self.assertEqual(
            self._qualification(target.person_id, "affiliate")["state"], "active"
        )
        self.service.change_qualification(
            self.admin,
            key,
            {
                "qualification": "affiliate",
                "action": "revoke",
                "reason": "虛構附屬撤銷",
                "request_id": "app-affiliate-revoke",
            },
        )
        self.assertEqual(
            self._qualification(target.person_id, "affiliate")["state"], "revoked"
        )
        self.assertEqual(
            self._count(
                "SELECT count(*) FROM ntubtob.access_audit WHERE request_id IN "
                "('app-affiliate-grant', 'app-affiliate-revoke')"
            ),
            2,
        )

    def test_pending_identities_are_approved_as_member_or_non_member(self):
        target = self._person(
            "虛構待連結隊員", member_id=TARGET_MEMBER_ID, linked=False
        )
        repository = self.service.identity
        to_member = repository.ensure_pending_line_identity(
            "fake-pending-member", "虛構申請者甲", "pending-member"
        )
        to_staff = repository.ensure_pending_line_identity(
            "fake-pending-staff", "虛構申請者乙", "pending-staff"
        )
        directory = self.service.directory(self.admin)
        self.assertEqual(
            {item["identity_id"] for item in directory["pending_identities"]},
            {
                f"identity_{to_member.identity.id}",
                f"identity_{to_staff.identity.id}",
            },
        )
        self.assertIn(
            TARGET_MEMBER_ID,
            {item["member_id"] for item in directory["member_targets"]},
        )

        self.writes_enabled = False
        with self.assertRaises(MembershipMaintenanceUnavailable):
            self.service.approve_identity(
                self.admin,
                f"identity_{to_staff.identity.id}",
                {
                    "kind": "non_member",
                    "display_name": "虛構工作人員",
                    "reason": "維護關閉時不可核准",
                    "request_id": "app-approve-closed",
                },
            )
        self.writes_enabled = True

        self.service.approve_identity(
            self.admin,
            f"identity_{to_member.identity.id}",
            {
                "kind": "member",
                "member_id": TARGET_MEMBER_ID,
                "reason": "虛構隊員連結",
                "request_id": "app-approve-member",
            },
        )
        self.service.approve_identity(
            self.admin,
            f"identity_{to_staff.identity.id}",
            {
                "kind": "non_member",
                "display_name": "虛構工作人員",
                "qualifications": ["staff"],
                "reason": "虛構工作人員核准",
                "request_id": "app-approve-staff",
            },
        )

        self.assertEqual(self.service.directory(self.admin)["pending_identities"], [])
        self.assertEqual(
            self._count(
                "SELECT person_id FROM ntubtob.auth_identities WHERE id=:id",
                id=to_member.identity.id,
            ),
            target.person_id,
        )
        staff_person = self._count(
            "SELECT person_id FROM ntubtob.auth_identities WHERE id=:id",
            id=to_staff.identity.id,
        )
        self.assertEqual(self._qualification(staff_person, "staff")["state"], "active")


if __name__ == "__main__":
    unittest.main()
