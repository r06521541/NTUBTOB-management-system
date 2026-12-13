import sys
import unittest
from datetime import date
from pathlib import Path
from unittest.mock import MagicMock, patch

FUNCTION_DIR = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(FUNCTION_DIR))

from league_schedule import fetch_schedule_rows, schedule_data_url, team_games

TODAY = date(2026, 12, 13)


def row(**overrides):
    # Shape follows the league's get_allschedule.php rows (team names fictional).
    values = {
        "id": "90001",
        "year": "2027",
        "half": "1",
        "status": None,
        "comment": None,
        "guest": "範例校友",
        "home": "臺大校友",
        "date": "2026-12-25",
        "time": "11001330",
        "place": "新生棒球場",
    }
    values.update(overrides)
    return values


class TeamGamesTest(unittest.TestCase):
    def test_scheduled_game_becomes_the_existing_crawler_dictionary(self):
        self.assertEqual(
            team_games([row()], "臺大", TODAY),
            [
                {
                    "year": 2027,
                    "season": 1,
                    "start_datetime": "2026-12-25T11:00:00+08:00",
                    "duration": 150,
                    "location": "新生",
                    "home_team": "臺大",
                    "away_team": "範例",
                }
            ],
        )

    def test_guest_is_away_and_names_drop_spaces_and_suffixes(self):
        game = team_games(
            [row(guest="臺大校友", home="範例 校友", place="觀山D")], "臺大", TODAY
        )[0]
        self.assertEqual((game["away_team"], game["home_team"]), ("臺大", "範例"))
        self.assertEqual(game["location"], "觀山D")

    def test_other_teams_are_left_out(self):
        self.assertEqual(
            team_games([row(guest="範例校友", home="示範校友")], "臺大", TODAY), []
        )

    def test_postponed_delayed_and_suspended_games_are_left_out(self):
        rows = [
            row(id=str(index), status=status, comment="延賽")
            for index, status in enumerate(
                ("postpone", "pastpone", "delay", "suspended")
            )
        ]
        self.assertEqual(team_games(rows, "臺大", TODAY), [])

    def test_played_and_pending_score_games_are_kept(self):
        rows = [
            row(id="1", status="finish", date="2026-12-05", time="13301600"),
            row(id="2", status="pre", date="2026-12-06", time="09001130"),
            row(id="3", status="makeup", date="2026-12-07", time="09001130"),
        ]
        self.assertEqual(len(team_games(rows, "臺大", TODAY)), 3)

    def test_postponed_row_with_text_time_does_not_break_the_crawl(self):
        rows = [row(status="postpone", time="因雨延賽"), row(id="2")]
        self.assertEqual(len(team_games(rows, "臺大", TODAY)), 1)

    def test_active_row_with_unexpected_time_fails_loudly(self):
        with self.assertRaises(ValueError):
            team_games([row(time="待定")], "臺大", TODAY)

    def test_only_seasons_within_one_year_are_returned(self):
        rows = [
            row(id="1", year="2024", date="2024-03-02"),
            row(id="2", year="2025", date="2025-03-02"),
            row(id="3", year="2028", date="2027-09-04"),
        ]
        self.assertEqual(
            [game["year"] for game in team_games(rows, "臺大", TODAY)], [2025]
        )

    def test_games_are_sorted_by_start_time(self):
        rows = [
            row(id="1", date="2026-12-25", time="13301600"),
            row(id="2", date="2026-12-25", time="11001330"),
            row(id="3", date="2026-12-20", time="09001130"),
        ]
        starts = [game["start_datetime"] for game in team_games(rows, "臺大", TODAY)]
        self.assertEqual(starts, sorted(starts))


class FetchScheduleRowsTest(unittest.TestCase):
    def test_data_url_sits_beside_the_schedule_page(self):
        self.assertEqual(
            schedule_data_url("https://league.example/schedule.php"),
            "https://league.example/get_allschedule.php",
        )

    def test_fetch_uses_a_timeout_and_requires_a_list(self):
        response = MagicMock()
        response.json.return_value = [row()]
        requests = MagicMock()
        requests.get.return_value = response
        with patch.dict(sys.modules, {"requests": requests}):
            rows = fetch_schedule_rows("https://league.example/schedule.php")
            self.assertEqual(rows, [row()])
            requests.get.assert_called_once_with(
                "https://league.example/get_allschedule.php", timeout=20
            )
            response.raise_for_status.assert_called_once_with()

            response.json.return_value = {"error": "maintenance"}
            with self.assertRaises(ValueError):
                fetch_schedule_rows("https://league.example/schedule.php")


if __name__ == "__main__":
    unittest.main()
