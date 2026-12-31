"""Mark games that officers added by hand.

Revision ID: 0019_manual_games
Revises: 0018_attendance_pauses

Additive only: one new table, one row per game created by an officer. Deploy
an ``update-game-schedule`` that reads this table before anybody can add a
game: the older one cancels every game the league site does not list.
"""

from typing import Sequence, Union

from alembic import op

revision: str = "0019_manual_games"
down_revision: Union[str, None] = "0018_attendance_pauses"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    op.execute(
        """
        CREATE TABLE ntubtob.manual_games (
          game_id bigint PRIMARY KEY
            REFERENCES ntubtob.games(id) ON DELETE RESTRICT,
          kind text NOT NULL,
          request_key char(64) NOT NULL,
          request_hash char(64) NOT NULL,
          created_by_person_id bigint NOT NULL
            REFERENCES ntubtob.people(id) ON DELETE RESTRICT,
          created_at timestamptz NOT NULL,
          adopted_at timestamptz,
          CONSTRAINT uq_manual_games_request_key UNIQUE (request_key),
          CONSTRAINT ck_manual_games_kind
            CHECK (kind IN ('friendly', 'league_extra')),
          CONSTRAINT ck_manual_games_adopted
            CHECK (adopted_at IS NULL OR kind = 'league_extra')
        );
        ALTER TABLE ntubtob.manual_games ENABLE ROW LEVEL SECURITY;
        """
    )


def downgrade() -> None:
    # The games stay, but the schedule sync would treat them as league games.
    op.execute("DROP TABLE ntubtob.manual_games;")
