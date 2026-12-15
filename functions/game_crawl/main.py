import os

import functions_framework
from flask import abort, jsonify
from league_schedule import fetch_schedule_rows, team_games


@functions_framework.http
def get_games(request):
    if request.method != "GET":
        return abort(405)

    try:
        rows = fetch_schedule_rows(os.environ["SCHEDULE_WEBSITE_URL"])
        games = team_games(rows, os.environ["TEAM_NAME"])
    except Exception as error:
        # Keep the response free of the upstream body; the class is enough to triage.
        print(f"Failed to read the league schedule: {type(error).__name__}")
        return (
            jsonify({"status": "error", "message": "Failed to read league schedule"}),
            500,
        )
    return jsonify({"status": "success", "games": games})
