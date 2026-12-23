import contextlib
import importlib.util
import io
import os
import sys
import types
import unittest
from pathlib import Path
from unittest.mock import patch

FUNCTION_DIR = Path(__file__).resolve().parents[1]


class Aborted(Exception):
    pass


def load_main():
    framework = types.ModuleType("functions_framework")
    framework.http = lambda function: function
    flask = types.ModuleType("flask")
    flask.jsonify = lambda payload: payload

    def abort(code):
        raise Aborted(code)

    flask.abort = abort
    sys.path.insert(0, str(FUNCTION_DIR))
    with patch.dict(sys.modules, {"functions_framework": framework, "flask": flask}):
        spec = importlib.util.spec_from_file_location(
            "game_crawl_main_under_test", FUNCTION_DIR / "main.py"
        )
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
    return module


class GetGamesTest(unittest.TestCase):
    def setUp(self):
        self.main = load_main()
        self.environment = patch.dict(
            os.environ,
            {
                "SCHEDULE_WEBSITE_URL": "https://league.example/schedule.php",
                "TEAM_NAME": "臺大",
            },
        )
        self.environment.start()
        self.addCleanup(self.environment.stop)

    def test_only_get_is_allowed(self):
        with self.assertRaises(Aborted):
            self.main.get_games(types.SimpleNamespace(method="POST"))

    def test_returns_games_as_a_list(self):
        rows = [object()]
        games = [{"year": 2027}]
        with (
            patch.object(self.main, "fetch_schedule_rows", return_value=rows) as fetch,
            patch.object(self.main, "team_games", return_value=games) as pick,
        ):
            response = self.main.get_games(types.SimpleNamespace(method="GET"))
        fetch.assert_called_once_with("https://league.example/schedule.php")
        pick.assert_called_once_with(rows, "臺大")
        self.assertEqual(response, {"status": "success", "games": games})

    def test_failure_hides_upstream_details(self):
        with patch.object(
            self.main,
            "fetch_schedule_rows",
            side_effect=RuntimeError("upstream body with details"),
        ):
            body, status = self.main.get_games(types.SimpleNamespace(method="GET"))
        self.assertEqual(status, 500)
        self.assertEqual(body["status"], "error")
        self.assertNotIn("upstream", body["message"])


class SnapshotFallbackTest(unittest.TestCase):
    rows = [{"id": "90001"}]

    def setUp(self):
        self.main = load_main()
        self.environment = patch.dict(
            os.environ,
            {
                "SCHEDULE_WEBSITE_URL": "https://league.example/schedule.php",
                "TEAM_NAME": "臺大",
                "LEAGUE_SNAPSHOT_BUCKET": "fake-bucket",
            },
        )
        self.environment.start()
        self.addCleanup(self.environment.stop)

    def get_games(self):
        output = io.StringIO()
        with (
            contextlib.redirect_stdout(output),
            patch.object(self.main, "team_games", return_value=[{"year": 2027}]),
        ):
            response = self.main.get_games(types.SimpleNamespace(method="GET"))
        return response, output.getvalue()

    def test_direct_success_does_not_read_the_snapshot(self):
        with (
            patch.object(self.main, "fetch_schedule_rows", return_value=self.rows),
            patch.object(self.main, "read_schedule_snapshot") as snapshot,
        ):
            response, log = self.get_games()
        snapshot.assert_not_called()
        self.assertEqual(response["status"], "success")
        self.assertIn("league_source=direct", log)

    def test_blocked_league_uses_a_fresh_snapshot(self):
        with (
            patch.object(
                self.main,
                "fetch_schedule_rows",
                side_effect=self.main_module_error("LeagueScheduleUnavailable"),
            ),
            patch.object(
                self.main, "read_schedule_snapshot", return_value=(self.rows, 5.25)
            ) as snapshot,
        ):
            response, log = self.get_games()
        snapshot.assert_called_once_with("fake-bucket", "league/get_allschedule.json")
        self.assertEqual(response, {"status": "success", "games": [{"year": 2027}]})
        self.assertIn("league_source=direct failed=LeagueScheduleUnavailable", log)
        self.assertIn("league_source=snapshot age_hours=5.2", log)
        self.assertNotIn("90001", log)

    def test_snapshot_object_can_be_configured(self):
        with (
            patch.dict(os.environ, {"LEAGUE_SNAPSHOT_OBJECT": "other/path.json"}),
            patch.object(self.main, "fetch_schedule_rows", side_effect=OSError),
            patch.object(
                self.main, "read_schedule_snapshot", return_value=(self.rows, 1.0)
            ) as snapshot,
        ):
            self.get_games()
        snapshot.assert_called_once_with("fake-bucket", "other/path.json")

    def test_stale_or_missing_snapshot_keeps_the_500(self):
        error = self.main_module_error("LeagueSnapshotUnavailable")
        with (
            patch.object(self.main, "fetch_schedule_rows", side_effect=OSError),
            patch.object(self.main, "read_schedule_snapshot", side_effect=error),
        ):
            (body, status), log = self.get_games()
        self.assertEqual(status, 500)
        self.assertEqual(body["status"], "error")
        self.assertIn(
            "Failed to read the league schedule: LeagueSnapshotUnavailable", log
        )

    def test_without_bucket_the_snapshot_is_never_read(self):
        os.environ.pop("LEAGUE_SNAPSHOT_BUCKET")
        with (
            patch.object(self.main, "fetch_schedule_rows", side_effect=OSError),
            patch.object(self.main, "read_schedule_snapshot") as snapshot,
        ):
            (body, status), log = self.get_games()
        snapshot.assert_not_called()
        self.assertEqual(status, 500)
        self.assertNotIn("snapshot", log)

    def main_module_error(self, name):
        return getattr(sys.modules["league_schedule"], name)("fake")


if __name__ == "__main__":
    unittest.main()
