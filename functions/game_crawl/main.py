import os

import functions_framework
from flask import abort, jsonify
from league_schedule import (
    DEFAULT_SNAPSHOT_OBJECT,
    fetch_schedule_rows,
    read_schedule_snapshot,
    team_games,
)


def schedule_rows() -> list:
    """Read the league directly; fall back to the GCS snapshot when configured.

    Without ``LEAGUE_SNAPSHOT_BUCKET`` a direct failure is raised unchanged.
    Logs name the source and the snapshot age, never the content.
    """
    try:
        rows = fetch_schedule_rows(os.environ["SCHEDULE_WEBSITE_URL"])
    except Exception as error:
        bucket = os.environ.get("LEAGUE_SNAPSHOT_BUCKET")
        if not bucket:
            raise
        print(f"league_source=direct failed={type(error).__name__}")
        rows, age_hours = read_schedule_snapshot(
            bucket,
            os.environ.get("LEAGUE_SNAPSHOT_OBJECT") or DEFAULT_SNAPSHOT_OBJECT,
        )
        print(f"league_source=snapshot age_hours={age_hours:.1f}")
        return rows
    print("league_source=direct")
    return rows


@functions_framework.http
def get_games(request):
    if request.method != "GET":
        return abort(405)

    try:
        rows = schedule_rows()
        games = team_games(rows, os.environ["TEAM_NAME"])
    except Exception as error:
        # Keep the response free of the upstream body; the class is enough to triage.
        print(f"Failed to read the league schedule: {type(error).__name__}")
        return (
            jsonify({"status": "error", "message": "Failed to read league schedule"}),
            500,
        )
    return jsonify({"status": "success", "games": games})
