-- Read-only postcheck after the 0016 -> 0017 upgrade.
-- Every row with an expected value must match; rows with an empty expected
-- value must equal the precheck counts.
SELECT 'revision_is_0017' AS metric,
       (SELECT count(*) FROM ntubtob.alembic_version
        WHERE version_num = '0017_notification_preferences') AS actual,
       1::bigint AS expected
UNION ALL
SELECT 'revision_row_count', (SELECT count(*) FROM ntubtob.alembic_version), 1
UNION ALL
SELECT 'new_table_count', count(*), 1
FROM pg_tables
WHERE schemaname = 'ntubtob' AND tablename = 'mobile_notification_preferences'
UNION ALL
SELECT 'new_table_rls_enabled', count(*), 1
FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'ntubtob' AND c.relname = 'mobile_notification_preferences'
  AND c.relrowsecurity AND NOT c.relforcerowsecurity
UNION ALL
SELECT 'new_table_policy_count', count(*), 0
FROM pg_policies
WHERE schemaname = 'ntubtob' AND tablename = 'mobile_notification_preferences'
UNION ALL
SELECT 'rows_new_table',
       (SELECT count(*) FROM ntubtob.mobile_notification_preferences), 0
UNION ALL
SELECT 'rows_people', (SELECT count(*) FROM ntubtob.people), NULL
UNION ALL
SELECT 'rows_auth_identities', (SELECT count(*) FROM ntubtob.auth_identities), NULL
UNION ALL
SELECT 'rows_mobile_device_registrations',
       (SELECT count(*) FROM ntubtob.mobile_device_registrations), NULL
UNION ALL
SELECT 'rows_mobile_notifications',
       (SELECT count(*) FROM ntubtob.mobile_notifications), NULL
UNION ALL
SELECT 'rows_mobile_push_permission_reports',
       (SELECT count(*) FROM ntubtob.mobile_push_permission_reports), NULL
UNION ALL
SELECT 'rows_games', (SELECT count(*) FROM ntubtob.games), NULL
UNION ALL
SELECT 'rows_game_attendance_replies',
       (SELECT count(*) FROM ntubtob.game_attendance_replies), NULL;
