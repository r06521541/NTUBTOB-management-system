"""Controlled forward upgrade (0008, 0013 or 0014 -> 0015) for the mobile staging DB.

The general Alembic CLI stays localhost-only. This operator reuses the staging
approval artifact and database identity gate from ``mobile_staging_data`` and
runs the forward migrations through one injected connection inside one
PostgreSQL transaction. Without ``--execute`` it only performs a read-only
precheck. From 0008 the data must be the completed fixture; from 0013 or 0014
the table set must be exact and every existing row count must stay unchanged.
Downgrade and fixture changes are out of scope.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import sys
from pathlib import Path
from typing import Sequence

from alembic import command
from alembic.util.exc import CommandError
from sqlalchemy import create_engine, text
from sqlalchemy.exc import SQLAlchemyError

try:
    from .mobile_staging_contract import (
        REVISION,
        StagingContractError,
        load_approval,
        validate_database_identity,
    )
    from .mobile_staging_data import EXPECTED_TABLES, _alembic_config, _database_state
except ImportError:  # pragma: no cover
    from mobile_staging_contract import (
        REVISION,
        StagingContractError,
        load_approval,
        validate_database_identity,
    )
    from mobile_staging_data import EXPECTED_TABLES, _alembic_config, _database_state

STEP_REVISION = "0013_account_deletion_requests"
PUSH_STEP_REVISION = "0014_mobile_push_fcm"
TARGET_REVISION = "0015_push_permission_reports"
HEAD_TABLES = frozenset(
    {
        "account_deletion_requests",
        "apple_provider_code_exchanges",
        "apple_provider_credentials",
        "apple_provider_notifications",
        "event_notification_publish_audits",
        "guest_qualification_audits",
        "portal_authority_state",
    }
)
STEP_TABLES = frozenset(EXPECTED_TABLES) | HEAD_TABLES
PUSH_TABLES = frozenset({"mobile_push_attempts"})
PUSH_STEP_TABLES = STEP_TABLES | PUSH_TABLES
PERMISSION_TABLES = frozenset({"mobile_push_permission_reports"})
TARGET_TABLES = PUSH_STEP_TABLES | PERMISSION_TABLES
# Used staging databases that may upgrade, with their exact table sets.
STEP_STATES = {STEP_REVISION: STEP_TABLES, PUSH_STEP_REVISION: PUSH_STEP_TABLES}
# 0012 seeds exactly one singleton row; every other new table starts empty.
SEEDED_HEAD_ROWS = {"portal_authority_state": 1}
_TABLE_NAME = re.compile(r"[a-z_][a-z0-9_]*")


def _validate_identity(approval: dict, database_url: str):
    return validate_database_identity(
        database_url,
        approval["database_identity_sha256"],
        approval["production_database_identity_sha256"],
        approval["database_provider"],
        approval["database_resource_id"],
    )


def _tables(connection) -> frozenset:
    return frozenset(
        connection.scalars(
            text(
                "SELECT table_name FROM information_schema.tables "
                "WHERE table_schema='ntubtob'"
            )
        )
    )


def _row_counts(connection, tables) -> dict:
    counts = {}
    for table in sorted(tables):
        if table == "alembic_version":
            continue
        if not _TABLE_NAME.fullmatch(table):
            raise StagingContractError("Remote staging table name is unexpected")
        counts[table] = connection.scalar(
            text(f'SELECT count(*) FROM ntubtob."{table}"')
        )
    return counts


def _revision(connection) -> str:
    revisions = tuple(
        connection.scalars(text("SELECT version_num FROM ntubtob.alembic_version"))
    )
    if len(revisions) != 1:
        raise StagingContractError("Remote staging revision is drifted; do not retry")
    return revisions[0]


def _state(connection) -> dict:
    """Classify the database without writing. Raises on anything unexpected."""
    if not connection.scalar(text("SELECT to_regnamespace('ntubtob') IS NOT NULL")):
        raise StagingContractError("Remote staging schema is missing; do not upgrade")
    revision = _revision(connection)
    if revision == TARGET_REVISION:
        if _tables(connection) != TARGET_TABLES:
            raise StagingContractError(
                "Remote staging 0015 schema is partial or drifted; do not retry"
            )
        return {"outcome": "completed", "revision": revision}
    if revision in STEP_STATES:
        if _tables(connection) != STEP_STATES[revision]:
            raise StagingContractError(
                f"Remote staging {revision[:4]} schema is partial or drifted; "
                "do not upgrade"
            )
        return {"outcome": "upgrade_pending", "revision": revision}
    if revision != REVISION:
        raise StagingContractError(
            "Remote staging head upgrade requires exact revision 0008, 0013 or 0014"
        )
    before = _database_state(connection)
    if before["database_state"] != "ready" or before["fixture_state"] != "seeded":
        raise StagingContractError(
            "Remote staging 0008 data is not the completed fixture; do not upgrade"
        )
    return {
        "outcome": "upgrade_pending",
        "revision": revision,
        "fixture_state": before["fixture_state"],
    }


def inventory(approval: dict, database_url: str) -> dict:
    identity = _validate_identity(approval, database_url)
    engine = create_engine(database_url)
    try:
        with engine.connect() as connection:
            transaction = connection.begin()
            try:
                connection.execute(text("SET TRANSACTION READ ONLY"))
                state = _state(connection)
            finally:
                transaction.rollback()
    except SQLAlchemyError:
        raise StagingContractError("Remote staging inventory failed safely") from None
    finally:
        engine.dispose()
    return {"database_identity_sha256": identity.fingerprint, **state}


def _upgrade(connection, root: Path) -> None:
    state = _state(connection)
    if state["outcome"] != "upgrade_pending":
        raise StagingContractError("Remote staging head upgrade precheck drifted")
    start_tables = STEP_STATES.get(state["revision"])
    before_counts = _row_counts(connection, start_tables or EXPECTED_TABLES)
    command.upgrade(_alembic_config(root, connection), TARGET_REVISION)
    if _revision(connection) != TARGET_REVISION:
        raise StagingContractError("Remote staging head upgrade postcheck failed")
    if _tables(connection) != TARGET_TABLES:
        raise StagingContractError("Remote staging head upgrade table set drifted")
    after_counts = _row_counts(connection, TARGET_TABLES)
    expected = dict(before_counts)
    added = TARGET_TABLES - (start_tables or frozenset(EXPECTED_TABLES))
    expected.update(
        {table: SEEDED_HEAD_ROWS.get(table, 0) for table in added - {"alembic_version"}}
    )
    if after_counts != expected:
        raise StagingContractError("Remote staging head upgrade changed existing rows")


def execute(approval: dict, database_url: str, root: Path) -> dict:
    if approval["approval_phase"] != "candidate":
        raise StagingContractError("Remote data mutation requires candidate approval")
    before = inventory(approval, database_url)
    if before["outcome"] == "completed":
        raise StagingContractError("Remote staging head upgrade already completed")
    engine = create_engine(database_url)
    try:
        with engine.begin() as connection:
            _upgrade(connection, root)
    except StagingContractError:
        raise
    except (CommandError, SQLAlchemyError, UnicodeError):
        raise StagingContractError(
            "Remote staging head upgrade failed safely; inspect before retry"
        ) from None
    finally:
        engine.dispose()
    after = inventory(approval, database_url)
    if after["outcome"] != "completed":
        raise StagingContractError("Remote staging head upgrade postcheck failed")
    return after


def main(argv: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--approval", required=True, type=Path)
    parser.add_argument("--execute", action="store_true")
    args = parser.parse_args(argv)
    try:
        approval = load_approval(args.approval)
        database_url = os.environ.get("MOBILE_STAGING_DATABASE_URL", "")
        root = Path(__file__).resolve().parents[1]
        if args.execute:
            result = execute(approval, database_url, root)
        else:
            result = inventory(approval, database_url)
    except StagingContractError as error:
        print(f"error: {error}", file=sys.stderr)
        return 2
    print(json.dumps(result, ensure_ascii=False, sort_keys=True))
    return 0


if __name__ == "__main__":  # pragma: no cover
    raise SystemExit(main())
