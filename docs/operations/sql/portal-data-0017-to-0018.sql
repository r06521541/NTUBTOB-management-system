-- GENERATED FILE: do not edit by hand.
-- Source: Alembic 0017_notification_preferences -> 0018_attendance_pauses.
-- Run only with the Owner's approval for this exact checksum.

BEGIN;

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

DO $guard$
BEGIN
  IF (SELECT count(*) FROM ntubtob.alembic_version) <> 1
     OR NOT EXISTS (
       SELECT 1 FROM ntubtob.alembic_version
       WHERE version_num = '0017_notification_preferences'
     ) THEN
    RAISE EXCEPTION 'expected exactly revision 0017_notification_preferences';
  END IF;
END
$guard$;

-- Running upgrade 0017_notification_preferences -> 0018_attendance_pauses

CREATE TABLE ntubtob.attendance_pauses (
          person_id bigint PRIMARY KEY
            REFERENCES ntubtob.people(id) ON DELETE RESTRICT,
          paused_by_person_id bigint NOT NULL
            REFERENCES ntubtob.people(id) ON DELETE RESTRICT,
          paused_at timestamptz NOT NULL
        );
        ALTER TABLE ntubtob.attendance_pauses ENABLE ROW LEVEL SECURITY;;

UPDATE ntubtob.alembic_version SET version_num='0018_attendance_pauses' WHERE ntubtob.alembic_version.version_num = '0017_notification_preferences';

COMMIT;
