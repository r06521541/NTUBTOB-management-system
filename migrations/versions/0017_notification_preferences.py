"""Remember who prefers game invitations in the App.

Revision ID: 0017_notification_preferences
Revises: 0016_activation_push_tokens

Additive only: one new table, one row per person who has answered. Nothing
reads it to decide LINE delivery yet. Services that do not know the table keep
working; the mobile API answers the preference as unavailable until the
database reaches this revision. Deploy services that accept this revision
before running the upgrade.
"""

from typing import Sequence, Union

from alembic import op

revision: str = "0017_notification_preferences"
down_revision: Union[str, None] = "0016_activation_push_tokens"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    op.execute(
        """
        CREATE TABLE ntubtob.mobile_notification_preferences (
          person_id bigint PRIMARY KEY
            REFERENCES ntubtob.people(id) ON DELETE RESTRICT,
          app_first boolean NOT NULL DEFAULT false,
          decline_count integer NOT NULL DEFAULT 0,
          last_asked_at timestamptz,
          updated_at timestamptz NOT NULL,
          CONSTRAINT ck_mobile_notification_preference_declines
            CHECK (decline_count >= 0)
        );
        ALTER TABLE ntubtob.mobile_notification_preferences ENABLE ROW LEVEL SECURITY;
        """
    )


def downgrade() -> None:
    # Loses recorded choices; everybody simply stays on LINE announcements.
    op.execute("DROP TABLE ntubtob.mobile_notification_preferences;")
