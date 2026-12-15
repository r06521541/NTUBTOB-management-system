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

## Configuration

`envs/game_crawl/.env.yaml` (see `.env_example.yaml`): `SCHEDULE_WEBSITE_URL`
(the league `schedule.php` URL; the data URL is resolved next to it) and
`TEAM_NAME` (matched as a substring of the league team name). No secrets.

## Deploy

`make deploy-game-crawl` needs Owner approval. Deploy `update-game-schedule`
and `notify-cronjob-service` first: the older versions of those services
cannot read the extra `league_*` keys. Before switching, compare the new
response with the old one for the current season.

## Tests

`python -m unittest discover -s functions/game_crawl/tests -v`
