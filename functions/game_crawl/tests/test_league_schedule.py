import json
import sys
import unittest
from datetime import date, datetime, timezone
from pathlib import Path
from unittest.mock import MagicMock, patch

FUNCTION_DIR = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(FUNCTION_DIR))

from league_schedule import (
    LeagueScheduleUnavailable,
    LeagueSnapshotUnavailable,
    fetch_schedule_rows,
    league_status,
    read_schedule_snapshot,
    schedule_data_url,
    team_games,
)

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


class LeagueStatusTest(unittest.TestCase):
    def test_known_codes_are_classified_and_new_codes_are_unknown(self):
        for code in (None, "", "finish", "pre", "makeup"):
            self.assertEqual(league_status(code), "scheduled", code)
        for code in ("postpone", "pastpone", "delay", "suspended"):
            self.assertEqual(league_status(code), "postponed", code)
        for code in ("cancel", "Finish", "rain"):
            self.assertEqual(league_status(code), "unknown", code)


class TeamGamesTest(unittest.TestCase):
    def test_scheduled_game_keeps_the_original_fields_plus_league_status(self):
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
                    "league_status": "scheduled",
                    "league_status_code": None,
                    "league_comment": None,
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

    def test_postponed_game_is_marked_with_its_comment(self):
        game = team_games([row(status="delay", comment="因雨延賽")], "臺大", TODAY)[0]
        self.assertEqual(game["league_status"], "postponed")
        self.assertEqual(game["league_status_code"], "delay")
        self.assertEqual(game["league_comment"], "因雨延賽")
        self.assertEqual(game["start_datetime"], "2026-12-25T11:00:00+08:00")

    def test_postponed_row_with_text_time_keeps_its_date(self):
        game = team_games(
            [row(status="postpone", time="因雨延賽", comment="因雨延賽")],
            "臺大",
            TODAY,
        )[0]
        self.assertEqual(game["start_datetime"], "2026-12-25T00:00:00+08:00")
        self.assertEqual(game["league_status"], "postponed")

    def test_unknown_code_is_returned_for_the_caller_to_hold(self):
        game = team_games([row(status="cancel")], "臺大", TODAY)[0]
        self.assertEqual(game["league_status"], "unknown")
        self.assertEqual(game["league_status_code"], "cancel")

    def test_scheduled_row_with_unexpected_time_fails_loudly(self):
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

    def test_a_non_json_page_is_reported_as_unavailable(self):
        response = MagicMock()
        response.json.side_effect = ValueError("Expecting value")
        requests = MagicMock()
        requests.get.return_value = response
        with patch.dict(sys.modules, {"requests": requests}):
            with self.assertRaises(LeagueScheduleUnavailable):
                fetch_schedule_rows("https://league.example/schedule.php")


NOW = datetime(2026, 12, 23, 12, 0, tzinfo=timezone.utc)


def snapshot_client(blob):
    client = MagicMock()
    client.bucket.return_value.get_blob.return_value = blob
    return client


def snapshot_blob(fetched_at="2026-12-23T01:30:00+00:00", body=None):
    blob = MagicMock()
    blob.generation = 7
    blob.metadata = None if fetched_at is None else {"fetched_at": fetched_at}
    blob.download_as_bytes.return_value = (
        json.dumps([row()]).encode() if body is None else body
    )
    return blob


class ReadScheduleSnapshotTest(unittest.TestCase):
    def test_fresh_snapshot_returns_rows_and_age(self):
        blob = snapshot_blob()
        client = snapshot_client(blob)
        rows, age_hours = read_schedule_snapshot(
            "fake-bucket", "league/get_allschedule.json", NOW, client
        )
        self.assertEqual(rows, [row()])
        self.assertAlmostEqual(age_hours, 10.5)
        client.bucket.assert_called_once_with("fake-bucket")
        client.bucket.return_value.get_blob.assert_called_once_with(
            "league/get_allschedule.json"
        )
        blob.download_as_bytes.assert_called_once_with(if_generation_match=7)

    def test_snapshot_up_to_thirty_hours_old_is_used(self):
        blob = snapshot_blob("2026-12-22T06:00:00+00:00")
        _, age_hours = read_schedule_snapshot("b", "o", NOW, snapshot_client(blob))
        self.assertEqual(age_hours, 30)

    def test_stale_snapshot_is_unavailable_without_downloading(self):
        blob = snapshot_blob("2026-12-22T05:59:00+00:00")
        with self.assertRaises(LeagueSnapshotUnavailable):
            read_schedule_snapshot("b", "o", NOW, snapshot_client(blob))
        blob.download_as_bytes.assert_not_called()

    def test_snapshot_from_the_future_is_unavailable(self):
        blob = snapshot_blob("2026-12-23T14:00:00+00:00")
        with self.assertRaises(LeagueSnapshotUnavailable):
            read_schedule_snapshot("b", "o", NOW, snapshot_client(blob))

    def test_missing_snapshot_is_unavailable(self):
        with self.assertRaises(LeagueSnapshotUnavailable):
            read_schedule_snapshot("b", "o", NOW, snapshot_client(None))

    def test_snapshot_without_a_valid_fetch_time_is_unavailable(self):
        for fetched_at in (None, "yesterday", "2026-12-23T10:00:00"):
            blob = snapshot_blob(fetched_at)
            with self.assertRaises(LeagueSnapshotUnavailable, msg=fetched_at):
                read_schedule_snapshot("b", "o", NOW, snapshot_client(blob))

    def test_snapshot_that_is_not_a_json_list_is_unavailable(self):
        for body in (b"<html>One moment</html>", b'{"rows": []}'):
            blob = snapshot_blob(body=body)
            with self.assertRaises(LeagueSnapshotUnavailable, msg=body):
                read_schedule_snapshot("b", "o", NOW, snapshot_client(blob))


if __name__ == "__main__":
    unittest.main()
