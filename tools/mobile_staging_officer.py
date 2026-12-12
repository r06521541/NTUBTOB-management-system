"""Grant or restore the staging tester's Officer role on the 0014 staging DB.

``mobile_staging_data`` classifies the pristine 0008 fixture and refuses the
upgraded, in-use staging database. This operator only needs the head schema
(exact 0014 table set), the fictional tester Person, the tester's linked LINE
identity and the append-only TASK-126 role audit chain. It changes nothing
else: no sessions, no device registrations, no attendance.

Without ``--grant`` or ``--restore`` it is a read-only inspection that also
reports how many active push registrations the tester has.
"""

from __future__ import annotations

import argparse
import json
import os
import sys
from pathlib import Path
from typing import Sequence

from sqlalchemy import create_engine, text
from sqlalchemy.exc import SQLAlchemyError

try:
    from .mobile_staging_contract import (
        StagingContractError,
        load_approval,
        validate_database_identity,
    )
    from .mobile_staging_data import (
        OFFICER_IDENTITY_ID,
        OFFICER_PERSON_ID,
        _classify_role_lifecycle,
        _fixture_audits,
        _officer_subject,
        _write_officer_transition,
    )
    from .mobile_staging_head_upgrade import (
        TARGET_REVISION,
        TARGET_TABLES,
        _revision,
        _tables,
    )
except ImportError:  # pragma: no cover
    from mobile_staging_contract import (
        StagingContractError,
        load_approval,
        validate_database_identity,
    )
    from mobile_staging_data import (
        OFFICER_IDENTITY_ID,
        OFFICER_PERSON_ID,
        _classify_role_lifecycle,
        _fixture_audits,
        _officer_subject,
        _write_officer_transition,
    )
    from mobile_staging_head_upgrade import (
        TARGET_REVISION,
        TARGET_TABLES,
        _revision,
        _tables,
    )

TESTER_DISPLAY_NAME = "虛構 Staging 測試員"


def _role_state(connection, private_subject: str) -> str:
    """Classify the tester's role. Raises on anything unexpected."""
    if not connection.scalar(text("SELECT to_regnamespace('ntubtob') IS NOT NULL")):
        raise StagingContractError("Staging schema is missing; do not retry")
    if _revision(connection) != TARGET_REVISION or _tables(connection) != TARGET_TABLES:
        raise StagingContractError("Staging schema is not exact 0014; do not retry")
    tester = (
        connection.execute(
            text(
                "SELECT id, display_name, portal_access_level, portal_status, version "
                "FROM ntubtob.people WHERE id=:id"
            ),
            {"id": OFFICER_PERSON_ID},
        )
        .mappings()
        .one_or_none()
    )
    if tester is None or (tester["display_name"], tester["portal_status"]) != (
        TESTER_DISPLAY_NAME,
        "active",
    ):
        raise StagingContractError("Staging tester Person is drifted")
    identity = (
        connection.execute(
            text(
                "SELECT provider, provider_subject, person_id, status "
                "FROM ntubtob.auth_identities WHERE id=:id"
            ),
            {"id": OFFICER_IDENTITY_ID},
        )
        .mappings()
        .one_or_none()
    )
    if identity != {
        "provider": "line",
        "provider_subject": private_subject,
        "person_id": OFFICER_PERSON_ID,
        "status": "linked",
    }:
        raise StagingContractError("Staging tester identity is drifted")
    return _classify_role_lifecycle(tester, _fixture_audits(connection))


def _active_push_devices(connection) -> int:
    return connection.scalar(
        text(
            "SELECT count(*) FROM ntubtob.mobile_device_registrations "
            "WHERE person_id=:id AND status='active' AND provider='fcm'"
        ),
        {"id": OFFICER_PERSON_ID},
    )


def _identity(approval: dict, database_url: str):
    return validate_database_identity(
        database_url,
        approval["database_identity_sha256"],
        approval["production_database_identity_sha256"],
        approval["database_provider"],
        approval["database_resource_id"],
    )


def inspect(approval: dict, database_url: str, private_subject: str) -> dict:
    private_subject = _officer_subject(private_subject)
    identity = _identity(approval, database_url)
    engine = create_engine(database_url)
    try:
        with engine.connect() as connection:
            transaction = connection.begin()
            try:
                connection.execute(text("SET TRANSACTION READ ONLY"))
                state = _role_state(connection, private_subject)
                devices = _active_push_devices(connection)
            finally:
                transaction.rollback()
    except SQLAlchemyError:
        raise StagingContractError("Staging Officer inspection failed safely") from None
    finally:
        engine.dispose()
    return {
        "database_identity_sha256": identity.fingerprint,
        "state": state,
        "active_push_devices": devices,
    }


def transition(
    approval: dict, database_url: str, private_subject: str, kind: str
) -> dict:
    if kind not in {"grant", "restore"}:
        raise StagingContractError("Officer transition is invalid")
    if approval["approval_phase"] != "candidate":
        raise StagingContractError("Officer transition requires candidate approval")
    before = inspect(approval, database_url, private_subject)
    terminal = "granted" if kind == "grant" else "restored"
    allowed = {"baseline", "restored"} if kind == "grant" else {"granted"}
    if before["state"] == terminal:
        return {**before, "changed": False}
    if before["state"] not in allowed:
        raise StagingContractError("Officer transition state is not exact")
    private_subject = _officer_subject(private_subject)
    engine = create_engine(database_url)
    try:
        with engine.begin() as connection:
            connection.execute(
                text("SELECT id FROM ntubtob.people WHERE id=:id FOR UPDATE"),
                {"id": OFFICER_PERSON_ID},
            )
            if _role_state(connection, private_subject) not in allowed:
                raise StagingContractError("Officer state changed before mutation")
            version = connection.scalar(
                text("SELECT version FROM ntubtob.people WHERE id=:id"),
                {"id": OFFICER_PERSON_ID},
            )
            _write_officer_transition(connection, kind, version)
            if _role_state(connection, private_subject) != terminal:
                raise StagingContractError("Officer transition postcheck failed")
    except StagingContractError:
        raise
    except (SQLAlchemyError, UnicodeError):
        raise StagingContractError(
            "Staging Officer transition failed safely; inspect before retry"
        ) from None
    finally:
        engine.dispose()
    return {**inspect(approval, database_url, private_subject), "changed": True}


def main(argv: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--approval", required=True, type=Path)
    action = parser.add_mutually_exclusive_group()
    action.add_argument("--grant", action="store_true")
    action.add_argument("--restore", action="store_true")
    args = parser.parse_args(argv)
    try:
        approval = load_approval(args.approval)
        database_url = os.environ.get("MOBILE_STAGING_DATABASE_URL", "")
        subject = os.environ.get("MOBILE_STAGING_PROVIDER_SUBJECT", "")
        if args.grant or args.restore:
            kind = "grant" if args.grant else "restore"
            result = transition(approval, database_url, subject, kind)
        else:
            result = inspect(approval, database_url, subject)
    except StagingContractError as error:
        print(f"ERROR: {error}", file=sys.stderr)
        return 2
    print(json.dumps(result, ensure_ascii=False, sort_keys=True))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
