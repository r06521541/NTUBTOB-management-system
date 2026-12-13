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
- Games whose league `status` is `postpone`, `pastpone`, `delay` or
  `suspended` are left out. Before the move these were returned as normal
  games. Cancelled games are removed from the league data without a status.
- Failures return 500 with a generic message; the upstream body is not echoed.

## Configuration

`envs/game_crawl/.env.yaml` (see `.env_example.yaml`): `SCHEDULE_WEBSITE_URL`
(the league `schedule.php` URL; the data URL is resolved next to it) and
`TEAM_NAME` (matched as a substring of the league team name). No secrets.

## Deploy

`make deploy-game-crawl` needs Owner approval. Before deploying, compare the
response of the new revision with the old one for the current season.

## Tests

`python -m unittest discover -s functions/game_crawl/tests -v`
