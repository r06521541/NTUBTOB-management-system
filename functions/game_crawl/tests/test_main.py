import importlib.util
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


if __name__ == "__main__":
    unittest.main()
