# Game Broadcast Service

Private Cloud Run service for scheduled game invitations, cancellations, and
reminders.

## Health check

`GET /healthz` returns a process-level JSON health response. It does not query
the database or call LINE, Discord, weather, or other external services. The
endpoint therefore confirms only that Flask is serving routes; it does not
prove that business dependencies are available.

The Cloud Run service remains private. Calling this endpoint after deployment
requires an identity token for an authorized identity. Do not use the existing
notification trigger routes as smoke tests.

## Rain advisory

`POST /rain-advisory/trigger` is meant for a game-day morning Cloud Scheduler job
(not created yet; creating it needs Owner approval). When the forecast rain
probability at the first game's ballpark reaches 50% during today's invited
games, team players get one App notification and the LINE official account
broadcasts the same text. The App notification is stored once per game day and
LINE is only sent when that store created it, so a rerun sends nothing twice.
If LINE fails after the App notification was stored, a Discord alarm is raised
and LINE is not retried.
