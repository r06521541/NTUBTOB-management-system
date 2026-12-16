"""Review artifacts for the production 0009 -> 0014 portal-data upgrade.

``render`` writes the upgrade SQL from the Alembic migrations; ``verify``
checks it and the two hand-written read-only checks against their checksums.
The Owner runs the three files in the Supabase SQL Editor: precheck, upgrade,
postcheck. Nothing here connects to a database.
"""

from __future__ import annotations

import argparse
import hashlib
import io
import os
import re
from pathlib import Path

from alembic import command
from alembic.config import Config
from alembic.script import ScriptDirectory

ROOT = Path(__file__).resolve().parents[1]
SQL_DIR = ROOT / "docs" / "operations" / "sql"
ARTIFACT = SQL_DIR / "portal-data-0009-to-0014.sql"
PRECHECK = SQL_DIR / "portal-data-0009-to-0014-precheck.sql"
POSTCHECK = SQL_DIR / "portal-data-0009-to-0014-postcheck.sql"
SOURCE_REVISION = "0009_event_management_writes"
TARGET_REVISION = "0014_mobile_push_fcm"
# Latest revision in the repository; later migrations ship in their own artifacts.
EXPECTED_HEAD = "0015_push_permission_reports"
LOCAL_URL = (
    "postgresql+psycopg2://portal_local:local-only-password@"
    "127.0.0.1:55432/ntubtob_portal_local"
)
HEADER = f"""-- GENERATED FILE: do not edit by hand.
-- Source: Alembic {SOURCE_REVISION} -> {TARGET_REVISION}.
-- Run only with the Owner's approval for this exact checksum.

"""
GUARD = f"""SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

DO $guard$
BEGIN
  IF (SELECT count(*) FROM ntubtob.alembic_version) <> 1
     OR NOT EXISTS (
       SELECT 1 FROM ntubtob.alembic_version
       WHERE version_num = '{SOURCE_REVISION}'
     ) THEN
    RAISE EXCEPTION 'expected exactly revision {SOURCE_REVISION}';
  END IF;
END
$guard$;"""


class HeadMigrationError(RuntimeError):
    pass


def render_sql() -> str:
    output = io.StringIO()
    config = Config(str(ROOT / "alembic.ini"), output_buffer=output)
    config.set_main_option("sqlalchemy.url", LOCAL_URL)
    previous = os.environ.get("PORTAL_DATA_DATABASE_URL")
    os.environ["PORTAL_DATA_DATABASE_URL"] = LOCAL_URL
    try:
        command.upgrade(config, f"{SOURCE_REVISION}:{TARGET_REVISION}", sql=True)
    finally:
        if previous is None:
            os.environ.pop("PORTAL_DATA_DATABASE_URL", None)
        else:
            os.environ["PORTAL_DATA_DATABASE_URL"] = previous
    rendered = "\n".join(
        line.rstrip() for line in output.getvalue().replace("\r\n", "\n").splitlines()
    ).strip()
    rendered = rendered.replace("BEGIN;", "BEGIN;\n\n" + GUARD, 1)
    return HEADER + rendered + "\n"


def checksum_for(text: str) -> str:
    return hashlib.sha256(text.encode("utf-8")).hexdigest()


def _sidecar(path: Path) -> Path:
    return path.with_suffix(".sql.sha256")


def _read_canonical(path: Path) -> str:
    raw = path.read_bytes()
    if raw.startswith(b"\xef\xbb\xbf") or b"\r" in raw:
        raise HeadMigrationError(f"{path.name}: not BOM-free LF text")
    try:
        return raw.decode("utf-8")
    except UnicodeDecodeError as exc:
        raise HeadMigrationError(f"{path.name}: not UTF-8") from exc


def _verify_checksum(path: Path, text: str) -> None:
    digest, separator, name = (
        _sidecar(path).read_text(encoding="ascii").strip().partition("  ")
    )
    if not separator or name != path.name:
        raise HeadMigrationError(f"{path.name}: invalid checksum sidecar")
    if checksum_for(text) != digest:
        raise HeadMigrationError(f"{path.name}: checksum mismatch")


FORBIDDEN = (
    r"\b(?:GRANT|REVOKE|CREATE\s+POLICY|FORCE\s+ROW\s+LEVEL\s+SECURITY)\b",
    r"\b(?:DROP\s+TABLE|DROP\s+COLUMN|TRUNCATE|DELETE\s+FROM)\b",
    r"postgres(?:ql)?://",
    r"supabase",
    r"password\s*=",
)


def verify_sql(sql: str) -> None:
    errors = []
    upper = sql.upper()
    if not sql.startswith(HEADER):
        errors.append("approval header missing")
    if upper.count("BEGIN;") != 1 or upper.count("COMMIT;") != 1:
        errors.append("one atomic transaction is required")
    if not upper.rstrip().endswith("COMMIT;"):
        errors.append("upgrade must end with COMMIT")
    if GUARD not in sql or sql.index(GUARD) > upper.index("CREATE TABLE"):
        errors.append("revision guard must run before any DDL")
    if f"VERSION_NUM='{TARGET_REVISION.upper()}'" not in upper:
        errors.append("target revision bookkeeping missing")
    for pattern in FORBIDDEN:
        if re.search(pattern, sql, flags=re.IGNORECASE):
            errors.append(f"forbidden content: {pattern}")
    if sql != render_sql():
        errors.append("artifact differs from deterministic migration output")
    if errors:
        raise HeadMigrationError("; ".join(errors))


def verify_check(sql: str) -> None:
    body = "\n".join(
        line for line in sql.splitlines() if not line.lstrip().startswith("--")
    ).strip()
    if not body.upper().startswith(("SELECT", "WITH")) or body.count(";") != 1:
        raise HeadMigrationError("checks must be one read-only SELECT statement")
    if re.search(
        r"\b(?:INSERT|UPDATE|DELETE|ALTER|CREATE|DROP|TRUNCATE|GRANT|REVOKE|"
        r"COPY|CALL|DO|SET|LOCK|BEGIN|COMMIT)\b",
        body,
        flags=re.IGNORECASE,
    ):
        raise HeadMigrationError("checks must not contain writes or session changes")


def write_artifact() -> None:
    sql = render_sql()
    verify_sql(sql)
    ARTIFACT.write_text(sql, encoding="utf-8", newline="\n")
    for path in (ARTIFACT, PRECHECK, POSTCHECK):
        text = _read_canonical(path)
        _sidecar(path).write_text(
            f"{checksum_for(text)}  {path.name}\n", encoding="ascii", newline="\n"
        )


def verify_artifacts() -> None:
    heads = ScriptDirectory.from_config(Config(str(ROOT / "alembic.ini"))).get_heads()
    if heads != [EXPECTED_HEAD]:
        raise HeadMigrationError(f"unexpected Alembic heads: {heads}")
    sql = _read_canonical(ARTIFACT)
    _verify_checksum(ARTIFACT, sql)
    verify_sql(sql)
    for path in (PRECHECK, POSTCHECK):
        text = _read_canonical(path)
        _verify_checksum(path, text)
        verify_check(text)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("action", choices=("render", "verify"))
    args = parser.parse_args()
    if args.action == "render":
        write_artifact()
        print(f"rendered {ARTIFACT.relative_to(ROOT)}")
    else:
        verify_artifacts()
        print("0009 -> 0014 migration artifacts verified")


if __name__ == "__main__":
    main()
