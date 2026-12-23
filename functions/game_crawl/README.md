# game-crawl

Private HTTP Cloud Function (Gen2, `get_games`) that returns this team's league
games. `update-game-schedule` and `notify-cronjob-service` call it through
`shared_module.games_crawler_client.CrawlerClient` with an identity token.

Moved here from the standalone `NTUBTOB-games-crawler` repository. The deployed
revision before the move (`game-crawl-00011-qar`, 2024-04-25) drove a headless
Chrome over the league's `schedule.php`; this version reads the JSON the page
itself loads (`get_allschedule.php`) with `requests`, so it needs no browser.

## Behaviour

- `GET /` → `{"status": "success", "games": [...]}`; other methods → 405.
- Each game keeps the original crawler fields: `year` (league season year),
  `season` (1 上半季, 2 下半季, 3 季後賽), `start_datetime` (ISO 8601, +08:00),
  `duration` (minutes), `location` (without 「棒球場」), `home_team` and
  `away_team` (without 「校友」). The league's `guest` (先攻) is `away_team`.
- Only seasons within one year of today are returned, sorted by start time.
- Each game also has `league_status`, decided by the league status code (an
  allowlist, not the free-text comment):
  - `scheduled`: no code, `finish`, `pre` (score not final) or `makeup`;
  - `postponed`: `postpone`, `pastpone` (sic), `delay` or `suspended`;
  - `unknown`: any other code, so callers stop and ask a person.

  plus `league_status_code` (raw) and `league_comment` (e.g. 因雨延賽).
  Before the move postponed games were returned as normal games. Cancelled
  games are removed from the league data without a status.
- Consumers must strip the three `league_*` keys before `Game.from_dict`.
  `update-game-schedule` and `notify-cronjob-service` from this repository do;
  deploy them before this function.
- Failures return 500 with a generic message; the upstream body is not echoed.

## Temporary snapshot fallback (2026-12-23)

The league site answers Cloud Run with a "One moment, please..." bot-check
page, while normal requests from the Owner's home network still get the JSON.
Until the league lets Cloud Run in:

- The Owner's computer runs `tools/league_schedule_snapshot.py` at 09:30 and
  15:30 (Asia/Taipei). It reads `SCHEDULE_WEBSITE_URL` from this function's
  settings, makes one plain `requests.get`, and on a JSON list uploads it to
  `gs://$LEAGUE_SNAPSHOT_BUCKET/league/get_allschedule.json` with a
  `fetched_at` metadata field. Anything else (the bot-check page included)
  stops the run; it never tries to pass the check.
- When reading the league fails and `LEAGUE_SNAPSHOT_BUCKET` is set, this
  function reads that object instead. A snapshot more than 30 hours old (by
  `fetched_at`) counts as missing and the request fails with 500 as before.
  The response shape is the same. Logs say `league_source=direct`,
  `league_source=direct failed=<Error>` and `league_source=snapshot
  age_hours=<n>`, never the content.
- Without `LEAGUE_SNAPSHOT_BUCKET` the function behaves as before.

Snapshot tool (dry run first; `--execute` uploads with the Owner's `gcloud`
login):

```powershell
python tools/league_schedule_snapshot.py --bucket <bucket>
python tools/league_schedule_snapshot.py --bucket <bucket> --execute
```

Scheduled task on the Owner's Windows computer (runs only while the Owner is
signed in, because it uses their `gcloud` login; catches up after a missed
run). Use the main checkout, kept on an up-to-date `main`, and a Python that
has `requests`:

```powershell
$repo = "$HOME\Repos\NTUBTOB-management-system"
$python = (Get-Command python).Source
$log = "$env:LOCALAPPDATA\league-schedule-snapshot.log"
$action = New-ScheduledTaskAction -Execute "cmd.exe" -WorkingDirectory $repo -Argument "/c `"`"$python`" tools\league_schedule_snapshot.py --bucket <bucket> --execute >> `"$log`" 2>&1`""
$triggers = @((New-ScheduledTaskTrigger -Daily -At 09:30), (New-ScheduledTaskTrigger -Daily -At 15:30))
$settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -ExecutionTimeLimit (New-TimeSpan -Minutes 10)
Register-ScheduledTask -TaskName "NTUBTOB league schedule snapshot" -Action $action -Trigger $triggers -Settings $settings
```

The times are the computer's local time (Taiwan). Run once now with
`Start-ScheduledTask -TaskName "NTUBTOB league schedule snapshot"` and read the
log.

Removal once the league lets Cloud Run in: remove `LEAGUE_SNAPSHOT_BUCKET`
(and `LEAGUE_SNAPSHOT_OBJECT`) from `envs/game_crawl/.env.yaml` and redeploy
(or keep the code; it is idle while direct reads work);
`Unregister-ScheduledTask -TaskName "NTUBTOB league schedule snapshot"`; with
Owner approval delete the bucket and its IAM binding; then delete the tool,
this section and the fallback code.

## Configuration

`envs/game_crawl/.env.yaml` (see `.env_example.yaml`): `SCHEDULE_WEBSITE_URL`
(the league `schedule.php` URL; the data URL is resolved next to it) and
`TEAM_NAME` (matched as a substring of the league team name). No secrets.
Optional and temporary: `LEAGUE_SNAPSHOT_BUCKET` (enables the snapshot
fallback) and `LEAGUE_SNAPSHOT_OBJECT` (default `league/get_allschedule.json`).
The function's service account needs `roles/storage.objectViewer` on that
bucket only.

## Deploy

`make deploy-game-crawl` needs Owner approval. Deploy `update-game-schedule`
and `notify-cronjob-service` first: the older versions of those services
cannot read the extra `league_*` keys. Before switching, compare the new
response with the old one for the current season.

## Tests

`python -m unittest discover -s functions/game_crawl/tests -v`
