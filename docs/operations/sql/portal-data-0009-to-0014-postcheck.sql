-- Read-only postcheck after the 0009 -> 0014 upgrade.
-- Every row with an expected value must match; rows with an empty expected
-- value must equal the same rows in the precheck.
SELECT 'revision_is_0014' AS metric,
       (SELECT count(*) FROM ntubtob.alembic_version
        WHERE version_num = '0014_mobile_push_fcm') AS actual,
       1::bigint AS expected
UNION ALL
SELECT 'revision_row_count', (SELECT count(*) FROM ntubtob.alembic_version), 1
UNION ALL
SELECT 'new_table_count', count(*), 8
FROM pg_tables
WHERE schemaname = 'ntubtob'
  AND tablename IN (
    'apple_provider_code_exchanges', 'apple_provider_credentials',
    'apple_provider_notifications', 'event_notification_publish_audits',
    'guest_qualification_audits', 'portal_authority_state',
    'account_deletion_requests', 'mobile_push_attempts'
  )
UNION ALL
SELECT 'new_table_rls_enabled', count(*), 8
FROM pg_class c
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'ntubtob'
  AND c.relrowsecurity
  AND NOT c.relforcerowsecurity
  AND c.relname IN (
    'apple_provider_code_exchanges', 'apple_provider_credentials',
    'apple_provider_notifications', 'event_notification_publish_audits',
    'guest_qualification_audits', 'portal_authority_state',
    'account_deletion_requests', 'mobile_push_attempts'
  )
UNION ALL
SELECT 'new_table_policy_count', count(*), 0
FROM pg_policies
WHERE schemaname = 'ntubtob'
  AND tablename IN (
    'apple_provider_code_exchanges', 'apple_provider_credentials',
    'apple_provider_notifications', 'event_notification_publish_audits',
    'guest_qualification_audits', 'portal_authority_state',
    'account_deletion_requests', 'mobile_push_attempts'
  )
UNION ALL
SELECT 'new_column_count', count(*), 4
FROM information_schema.columns
WHERE table_schema = 'ntubtob'
  AND ((table_name = 'person_qualifications' AND column_name = 'version')
    OR (table_name = 'mobile_notifications' AND column_name = 'destination_event_id')
    OR (table_name = 'mobile_notification_recipients'
        AND column_name = 'participation_category')
    OR (table_name = 'mobile_device_registrations'
        AND column_name = 'token_ciphertext'))
UNION ALL
SELECT 'authority_state_legacy_allowlist',
       (SELECT count(*) FROM ntubtob.portal_authority_state
        WHERE singleton_id = 1 AND mode = 'legacy_allowlist' AND epoch = 1), 1
UNION ALL
SELECT 'authority_state_rows',
       (SELECT count(*) FROM ntubtob.portal_authority_state), 1
UNION ALL
SELECT 'rows_new_empty_tables',
       (SELECT count(*) FROM ntubtob.apple_provider_code_exchanges)
       + (SELECT count(*) FROM ntubtob.apple_provider_credentials)
       + (SELECT count(*) FROM ntubtob.apple_provider_notifications)
       + (SELECT count(*) FROM ntubtob.event_notification_publish_audits)
       + (SELECT count(*) FROM ntubtob.guest_qualification_audits)
       + (SELECT count(*) FROM ntubtob.account_deletion_requests)
       + (SELECT count(*) FROM ntubtob.mobile_push_attempts), 0
UNION ALL
SELECT 'rows_people', (SELECT count(*) FROM ntubtob.people), NULL
UNION ALL
SELECT 'rows_person_qualifications',
       (SELECT count(*) FROM ntubtob.person_qualifications), NULL
UNION ALL
SELECT 'rows_mobile_notifications',
       (SELECT count(*) FROM ntubtob.mobile_notifications), NULL
UNION ALL
SELECT 'rows_mobile_notification_recipients',
       (SELECT count(*) FROM ntubtob.mobile_notification_recipients), NULL
UNION ALL
SELECT 'rows_mobile_device_registrations',
       (SELECT count(*) FROM ntubtob.mobile_device_registrations), NULL
UNION ALL
SELECT 'rows_games', (SELECT count(*) FROM ntubtob.games), NULL
UNION ALL
SELECT 'rows_game_attendance_replies',
       (SELECT count(*) FROM ntubtob.game_attendance_replies), NULL;
