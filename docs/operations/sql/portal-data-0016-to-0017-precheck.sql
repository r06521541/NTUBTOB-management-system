-- Read-only precheck before the 0016 -> 0017 upgrade.
-- Every row with an expected value must match; rows with an empty expected
-- value are row counts to compare with the postcheck.
SELECT 'revision_is_0016' AS metric,
       (SELECT count(*) FROM ntubtob.alembic_version
        WHERE version_num = '0016_activation_push_tokens') AS actual,
       1::bigint AS expected
UNION ALL
SELECT 'revision_row_count', (SELECT count(*) FROM ntubtob.alembic_version), 1
UNION ALL
SELECT 'new_table_count', count(*), 0
FROM pg_tables
WHERE schemaname = 'ntubtob' AND tablename = 'mobile_notification_preferences'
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
