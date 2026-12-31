"""Review artifacts for production portal-data upgrades (0009 -> 0014 -> ... -> 0019).

``render`` writes each upgrade SQL from the Alembic migrations; ``verify``
checks them and the hand-written read-only checks against their checksums.
The Owner runs the three files in the Supabase SQL Editor: precheck, upgrade,
postcheck. Nothing here connects to a database.
"""

from __future__ import annotations

import argparse
import hashlib
import io
import os
import re
from dataclasses import dataclass
from pathlib import Path

from alembic import command
from alembic.config import Config
from alembic.script import ScriptDirectory

ROOT = Path(__file__).resolve().parents[1]
SQL_DIR = ROOT / "docs" / "operations" / "sql"
# Latest revision in the repository; later migrations ship in their own artifacts.
EXPECTED_HEAD = "0019_manual_games"
LOCAL_URL = (
    "postgresql+psycopg2://portal_local:local-only-password@"
    "127.0.0.1:55432/ntubtob_portal_local"
)


@dataclass(frozen=True)
class Plan:
    source: str
    target: str

    @property
    def stem(self) -> str:
        return f"portal-data-{self.source[:4]}-to-{self.target[:4]}"

    @property
    def artifact(self) -> Path:
        return SQL_DIR / f"{self.stem}.sql"

    @property
    def precheck(self) -> Path:
        return SQL_DIR / f"{self.stem}-precheck.sql"

    @property
    def postcheck(self) -> Path:
        return SQL_DIR / f"{self.stem}-postcheck.sql"

    @property
    def header(self) -> str:
        return f"""-- GENERATED FILE: do not edit by hand.
-- Source: Alembic {self.source} -> {self.target}.
-- Run only with the Owner's approval for this exact checksum.

"""

    @property
    def guard(self) -> str:
        return f"""SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

DO $guard$
BEGIN
  IF (SELECT count(*) FROM ntubtob.alembic_version) <> 1
     OR NOT EXISTS (
       SELECT 1 FROM ntubtob.alembic_version
       WHERE version_num = '{self.source}'
     ) THEN
    RAISE EXCEPTION 'expected exactly revision {self.source}';
  END IF;
END
$guard$;"""


HEAD_0014 = Plan("0009_event_management_writes", "0014_mobile_push_fcm")
HEAD_0015 = Plan("0014_mobile_push_fcm", "0015_push_permission_reports")
HEAD_0016 = Plan("0015_push_permission_reports", "0016_activation_push_tokens")
HEAD_0017 = Plan("0016_activation_push_tokens", "0017_notification_preferences")
HEAD_0018 = Plan("0017_notification_preferences", "0018_attendance_pauses")
HEAD_0019 = Plan("0018_attendance_pauses", "0019_manual_games")
PLANS = {
    plan.target[:4]: plan
    for plan in (HEAD_0014, HEAD_0015, HEAD_0016, HEAD_0017, HEAD_0018, HEAD_0019)
}
# The 0009 -> 0014 names stay importable for existing callers.
ARTIFACT, PRECHECK, POSTCHECK = (
    HEAD_0014.artifact,
    HEAD_0014.precheck,
    HEAD_0014.postcheck,
)


class HeadMigrationError(RuntimeError):
    pass


def render_sql(plan: Plan = HEAD_0014) -> str:
    output = io.StringIO()
    config = Config(str(ROOT / "alembic.ini"), output_buffer=output)
    config.set_main_option("sqlalchemy.url", LOCAL_URL)
    previous = os.environ.get("PORTAL_DATA_DATABASE_URL")
    os.environ["PORTAL_DATA_DATABASE_URL"] = LOCAL_URL
    try:
        command.upgrade(config, f"{plan.source}:{plan.target}", sql=True)
    finally:
        if previous is None:
            os.environ.pop("PORTAL_DATA_DATABASE_URL", None)
        else:
            os.environ["PORTAL_DATA_DATABASE_URL"] = previous
    rendered = "\n".join(
        line.rstrip() for line in output.getvalue().replace("\r\n", "\n").splitlines()
    ).strip()
    rendered = rendered.replace("BEGIN;", "BEGIN;\n\n" + plan.guard, 1)
    return plan.header + rendered + "\n"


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


def verify_sql(sql: str, plan: Plan = HEAD_0014) -> None:
    errors = []
    upper = sql.upper()
    if not sql.startswith(plan.header):
        errors.append("approval header missing")
    if upper.count("BEGIN;") != 1 or upper.count("COMMIT;") != 1:
        errors.append("one atomic transaction is required")
    if not upper.rstrip().endswith("COMMIT;"):
        errors.append("upgrade must end with COMMIT")
    if plan.guard not in sql or sql.index(plan.guard) > upper.index("CREATE TABLE"):
        errors.append("revision guard must run before any DDL")
    if f"VERSION_NUM='{plan.target.upper()}'" not in upper:
        errors.append("target revision bookkeeping missing")
    for pattern in FORBIDDEN:
        if re.search(pattern, sql, flags=re.IGNORECASE):
            errors.append(f"forbidden content: {pattern}")
    if sql != render_sql(plan):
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


def write_artifact(plan: Plan) -> None:
    sql = render_sql(plan)
    verify_sql(sql, plan)
    plan.artifact.write_text(sql, encoding="utf-8", newline="\n")
    for path in (plan.artifact, plan.precheck, plan.postcheck):
        text = _read_canonical(path)
        _sidecar(path).write_text(
            f"{checksum_for(text)}  {path.name}\n", encoding="ascii", newline="\n"
        )


def verify_artifacts() -> None:
    heads = ScriptDirectory.from_config(Config(str(ROOT / "alembic.ini"))).get_heads()
    if heads != [EXPECTED_HEAD]:
        raise HeadMigrationError(f"unexpected Alembic heads: {heads}")
    for plan in PLANS.values():
        sql = _read_canonical(plan.artifact)
        _verify_checksum(plan.artifact, sql)
        verify_sql(sql, plan)
        for path in (plan.precheck, plan.postcheck):
            text = _read_canonical(path)
            _verify_checksum(path, text)
            verify_check(text)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("action", choices=("render", "verify"))
    parser.add_argument("target", nargs="?", choices=tuple(PLANS), default="0019")
    args = parser.parse_args()
    if args.action == "render":
        plan = PLANS[args.target]
        write_artifact(plan)
        print(f"rendered {plan.artifact.relative_to(ROOT)}")
    else:
        verify_artifacts()
        print("portal-data migration artifacts verified")


if __name__ == "__main__":
    main()
