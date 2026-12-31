# update-game-schedule
## Description
This Google Cloud Function is used to update the game schedule in the internal database by fetching game information from an crawler API and performing necessary updates. The function is designed to run as a cron job.


## Base URL
The base URL for the API request is:

`https://asia-east1-ntubtob-schedule-405614.cloudfunctions.net/update-game-schedule`

## Endpoint
`POST /`

Fetches game information from an external crawler API, compares it with the internal database, and updates the internal database accordingly.

### Parameters
This endpoint does not require any parameters in the request body.

### Response
This endpoint does not return any data.

### Example
Cron job triggers a POST request:

    POST /

### Functionality
1. Take the window from the start of today (Asia/Taipei) to 30 days from now.
2. Retrieve the game schedule from the crawler API for the team and window.
3. Retrieve the active (not cancelled) games from the internal database for the same window.
4. Pair crawled and stored games by local date (`schedule_sync.plan_schedule_sync`):
   - If a day has exactly one stored game and one crawled game, they are the same game,
     even when the time, opponent or location changed.
   - Otherwise games pair by identical fields, then by the same two teams when that is unambiguous.
5. Update a changed game in place, so attendance replies stay on the same game. Officers get a
   Discord management message; if the game was already announced, a LINE broadcast asks members
   to confirm the new time and location. The row is written before the broadcast, so a failed
   broadcast raises a Discord alarm instead of being repeated.
6. Add unpaired crawled games and cancel unpaired stored games. Games that already started are
   never added or cancelled.
   A crawled game that matches a cancelled game (same day and teams, or the only game of a day
   with no active game) is not re-added; officers get a Discord message and can restore it from
   the Web Portal game page. Officers use the same page to cancel a game the league announced
   off-site.
7. Games the crawler marks `postponed` cancel their stored game with a
   postponement notice (LINE, for announced games) carrying the league comment,
   and mark the cancellation as announced so the generic "no longer on the
   league site" notice is not sent too. Games with an `unknown` league status
   leave the stored game untouched and raise a Discord alarm.
8. Games officers added by hand (`ntubtob.manual_games`) are taken out of the comparison first:
   - `friendly` games never take part.
   - A `league_extra` is kept while the site does not list it. Once the site lists a game on the
     same day between the same teams that no ordinary game accounts for, it is *adopted*: replies
     stay and it is a league game from then on. If the numbers do not match, nothing changes that
     day and officers are asked. The same opponent on another day is added, and officers are told
     it may be a duplicate.
   - If the list cannot be read the run stops with an alarm; without it every added game would be
     cancelled. An older database (before 0019) simply has none.
   **Never roll back to a version from before this step while added games exist.**
9. Notify success or failure.

## Errors
This function uses the following error notifications:

- `爬蟲撈不到比賽`: The crawler API failed to fetch the game schedule.
- `搜不到資料表中的比賽`: Failed to retrieve the current game schedule from the internal database.
- `賽程更新失敗 -- 爬蟲撈不到比賽`: Notification sent when the crawler fails to fetch games.
- `賽程更新失敗 -- 搜不到資料表中的比賽`: Notification sent when there is an issue retrieving games from the internal database.
- `賽程更新 -- 已成功將賽程更新到games資料表`: Notification sent when the schedule update is successful.


## Environment Variables
The function relies on several environment variables which need to be set:

* `game_crawl_api`: The URL of the game crawler API.
* `team_name`: The name of the team for which the schedule is generated.
* `CHANNEL_ACCESS_TOKEN`: LINE Messaging API token for change broadcasts, exposed from Secret Manager.
* `notify_token_id`: The token ID used to authenticate with the LINE Notify API for sending game schedules.
* `notify_api`: The URL of the LINE Notify API.
* `notify_alarm_token_id`: The token ID used to authenticate with the LINE Notify API for sending error notifications.
* `DSN_DATABASE`: The name of the database.
* `DSN_HOSTNAME`: The hostname of the database.
* `DSN_PORT`: The port number on which the database is running.
* `DSN_UID`: The user ID for accessing the database.
* `DSN_PASSWORD`: The password of the above user for accessing the database. It is configured to be exposed from Secret Manager.

### Note
Ensure that the required environment variables are properly configured in your deployment environment for the function to work correctly.

## Usage
This endpoint is intended to be invoked by a scheduled task, such as a Google Cloud Scheduler, to automate the notification process without manual intervention.