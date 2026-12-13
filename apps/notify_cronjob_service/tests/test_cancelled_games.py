import sys
import unittest
from datetime import datetime, timedelta, timezone
from pathlib import Path
from types import SimpleNamespace

PACKAGE_DIR = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(PACKAGE_DIR))

from cancelled_games import announceable_game_fields, drop_cancelled_games

TAIPEI = timezone(timedelta(hours=8))


def game(day, hour, away="Example Opponent A", home="Example Alumni"):
    return SimpleNamespace(
        start_datetime=datetime(2026, 12, day, hour, tzinfo=TAIPEI),
        home_team=home,
        away_team=away,
    )


class DropCancelledGamesTest(unittest.TestCase):
    def test_drops_crawled_game_matching_a_cancelled_game_on_the_same_day(self):
        listed = game(20, 9)
        kept = game(21, 9)
        cancelled = [game(20, 13)]
        self.assertEqual(
            drop_cancelled_games([listed, kept], cancelled, TAIPEI), [kept]
        )

    def test_keeps_other_opponents_and_home_away_swaps_still_match(self):
        other = game(20, 13, away="Example Opponent B")
        swapped = game(20, 9, home="Example Opponent A", away="Example Alumni")
        self.assertEqual(
            drop_cancelled_games([other, swapped], [game(20, 9)], TAIPEI), [other]
        )

    def test_days_use_taipei_time(self):
        # 23:30 UTC on 12/19 is 07:30 Taipei on 12/20.
        listed = SimpleNamespace(
            start_datetime=datetime(2026, 12, 19, 23, 30, tzinfo=timezone.utc),
            home_team="Example Alumni",
            away_team="Example Opponent A",
        )
        self.assertEqual(drop_cancelled_games([listed], [game(20, 9)], TAIPEI), [])


class AnnounceableGameFieldsTest(unittest.TestCase):
    def test_postponed_games_and_status_keys_are_removed(self):
        base = {"year": 2027, "home_team": "Example Alumni"}
        records = [
            dict(base),
            dict(base, league_status="scheduled", league_status_code=None),
            dict(base, league_status="postponed", league_comment="因雨延賽"),
            dict(base, league_status="unknown", league_status_code="cancel"),
        ]
        self.assertEqual(announceable_game_fields(records), [base, base, base])


if __name__ == "__main__":
    unittest.main()
