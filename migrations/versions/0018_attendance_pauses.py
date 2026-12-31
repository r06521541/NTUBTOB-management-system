"""Let people pause game attendance reminders.

Revision ID: 0018_attendance_pauses
Revises: 0017_notification_preferences

Additive only: one new table, one row per person who is paused now. Services
that do not know the table keep working, and services that do treat an older
database as "nobody is paused". Deploy services that accept this revision
before running the upgrade.
"""

from typing import Sequence, Union

from alembic import op

revision: str = "0018_attendance_pauses"
down_revision: Union[str, None] = "0017_notification_preferences"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    op.execute(
        """
        CREATE TABLE ntubtob.attendance_pauses (
          person_id bigint PRIMARY KEY
            REFERENCES ntubtob.people(id) ON DELETE RESTRICT,
          paused_by_person_id bigint NOT NULL
            REFERENCES ntubtob.people(id) ON DELETE RESTRICT,
          paused_at timestamptz NOT NULL
        );
        ALTER TABLE ntubtob.attendance_pauses ENABLE ROW LEVEL SECURITY;
        """
    )


def downgrade() -> None:
    # Loses the pauses; everybody is simply reminded again.
    op.execute("DROP TABLE ntubtob.attendance_pauses;")
