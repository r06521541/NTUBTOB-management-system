-- GENERATED FILE: do not edit by hand.
-- Source: Alembic 0016_activation_push_tokens -> 0017_notification_preferences.
-- Run only with the Owner's approval for this exact checksum.

BEGIN;

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

DO $guard$
BEGIN
  IF (SELECT count(*) FROM ntubtob.alembic_version) <> 1
     OR NOT EXISTS (
       SELECT 1 FROM ntubtob.alembic_version
       WHERE version_num = '0016_activation_push_tokens'
     ) THEN
    RAISE EXCEPTION 'expected exactly revision 0016_activation_push_tokens';
  END IF;
END
$guard$;

-- Running upgrade 0016_activation_push_tokens -> 0017_notification_preferences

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
        ALTER TABLE ntubtob.mobile_notification_preferences ENABLE ROW LEVEL SECURITY;;

UPDATE ntubtob.alembic_version SET version_num='0017_notification_preferences' WHERE ntubtob.alembic_version.version_num = '0016_activation_push_tokens';

COMMIT;
