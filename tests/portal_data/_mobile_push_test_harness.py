"""Test-only reversal of 0014 push tables in the isolated database."""

from sqlalchemy import inspect, text

from shared_lib.shared_module.portal_data.local_database import (
    LOCAL_DATABASE_NAME,
    LOCAL_HOSTS,
)

PUSH_REVISION = "0014_mobile_push_fcm"
PREVIOUS_REVISION = "0013_account_deletion_requests"
PERMISSION_REVISION = "0015_push_permission_reports"
ACTIVATION_REVISION = "0016_activation_push_tokens"
PREFERENCE_REVISION = "0017_notification_preferences"
PAUSE_REVISION = "0018_attendance_pauses"
MANUAL_GAMES_REVISION = "0019_manual_games"


def remove_retained_permission_reports_from_isolated_test_database(engine) -> None:
    """Reverse 0015 so 0014-pinned suites can run on the shared test DB."""

    if (
        engine.url.drivername not in {"postgresql", "postgresql+psycopg2"}
        or (engine.url.host or "").lower() not in LOCAL_HOSTS
        or engine.url.database != LOCAL_DATABASE_NAME
    ):
        raise RuntimeError("Permission cleanup requires the isolated test database")
    if not inspect(engine).has_table("alembic_version", schema="ntubtob"):
        return
    with engine.connect() as connection:
        revisions = tuple(
            connection.scalars(
                text("SELECT version_num FROM ntubtob.alembic_version")
            ).all()
        )
    if revisions == (MANUAL_GAMES_REVISION,):
        # Reverse 0019 first; it only adds the manual game table.
        with engine.begin() as connection:
            connection.execute(text("DROP TABLE ntubtob.manual_games"))
            connection.execute(
                text(
                    "UPDATE ntubtob.alembic_version SET version_num = :previous "
                    "WHERE version_num = :current"
                ),
                {"previous": PAUSE_REVISION, "current": MANUAL_GAMES_REVISION},
            )
        revisions = (PAUSE_REVISION,)
    if revisions == (PAUSE_REVISION,):
        # Then 0018; it only adds the pause table.
        with engine.begin() as connection:
            connection.execute(text("DROP TABLE ntubtob.attendance_pauses"))
            connection.execute(
                text(
                    "UPDATE ntubtob.alembic_version SET version_num = :previous "
                    "WHERE version_num = :current"
                ),
                {"previous": PREFERENCE_REVISION, "current": PAUSE_REVISION},
            )
        revisions = (PREFERENCE_REVISION,)
    if revisions == (PREFERENCE_REVISION,):
        # Then 0017; it only adds the preference table.
        with engine.begin() as connection:
            connection.execute(
                text("DROP TABLE ntubtob.mobile_notification_preferences")
            )
            connection.execute(
                text(
                    "UPDATE ntubtob.alembic_version SET version_num = :previous "
                    "WHERE version_num = :current"
                ),
                {"previous": ACTIVATION_REVISION, "current": PREFERENCE_REVISION},
            )
        revisions = (ACTIVATION_REVISION,)
    if revisions == (ACTIVATION_REVISION,):
        # Then 0016; it only adds the activation token table.
        with engine.begin() as connection:
            connection.execute(text("DROP TABLE ntubtob.mobile_activation_push_tokens"))
            connection.execute(
                text(
                    "UPDATE ntubtob.alembic_version SET version_num = :previous "
                    "WHERE version_num = :current"
                ),
                {"previous": PERMISSION_REVISION, "current": ACTIVATION_REVISION},
            )
        revisions = (PERMISSION_REVISION,)
    if revisions != (PERMISSION_REVISION,):
        return
    with engine.begin() as connection:
        connection.execute(text("DROP TABLE ntubtob.mobile_push_permission_reports"))
        connection.execute(
            text(
                "UPDATE ntubtob.alembic_version SET version_num = :previous "
                "WHERE version_num = :current"
            ),
            {"previous": PUSH_REVISION, "current": PERMISSION_REVISION},
        )


def remove_retained_push_foundation_from_isolated_test_database(engine) -> None:
    """Reverse 0014 so older-revision suites can run on the shared test DB."""

    if (
        engine.url.drivername not in {"postgresql", "postgresql+psycopg2"}
        or (engine.url.host or "").lower() not in LOCAL_HOSTS
        or engine.url.database != LOCAL_DATABASE_NAME
    ):
        raise RuntimeError("Push cleanup requires the isolated test database")
    if not inspect(engine).has_table("alembic_version", schema="ntubtob"):
        return
    remove_retained_permission_reports_from_isolated_test_database(engine)
    with engine.connect() as connection:
        revisions = tuple(
            connection.scalars(
                text("SELECT version_num FROM ntubtob.alembic_version")
            ).all()
        )
    if revisions != (PUSH_REVISION,):
        return
    with engine.begin() as connection:
        connection.execute(
            text(
                """
                DROP TABLE ntubtob.mobile_push_attempts;
                DELETE FROM ntubtob.mobile_device_registrations
                  WHERE provider = 'fcm';
                ALTER TABLE ntubtob.mobile_device_registrations
                  DROP CONSTRAINT ck_mobile_device_token_ciphertext;
                ALTER TABLE ntubtob.mobile_device_registrations
                  DROP CONSTRAINT ck_mobile_device_provider;
                ALTER TABLE ntubtob.mobile_device_registrations
                  ADD CONSTRAINT ck_mobile_device_provider CHECK (provider = 'fake');
                ALTER TABLE ntubtob.mobile_device_registrations
                  DROP COLUMN token_ciphertext;
                """
            )
        )
        connection.execute(
            text(
                "UPDATE ntubtob.alembic_version SET version_num = :previous "
                "WHERE version_num = :current"
            ),
            {"previous": PREVIOUS_REVISION, "current": PUSH_REVISION},
        )
