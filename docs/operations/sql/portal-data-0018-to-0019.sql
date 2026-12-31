-- GENERATED FILE: do not edit by hand.
-- Source: Alembic 0018_attendance_pauses -> 0019_manual_games.
-- Run only with the Owner's approval for this exact checksum.

BEGIN;

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

DO $guard$
BEGIN
  IF (SELECT count(*) FROM ntubtob.alembic_version) <> 1
     OR NOT EXISTS (
       SELECT 1 FROM ntubtob.alembic_version
       WHERE version_num = '0018_attendance_pauses'
     ) THEN
    RAISE EXCEPTION 'expected exactly revision 0018_attendance_pauses';
  END IF;
END
$guard$;

-- Running upgrade 0018_attendance_pauses -> 0019_manual_games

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
        ALTER TABLE ntubtob.manual_games ENABLE ROW LEVEL SECURITY;;

UPDATE ntubtob.alembic_version SET version_num='0019_manual_games' WHERE ntubtob.alembic_version.version_num = '0018_attendance_pauses';

COMMIT;
