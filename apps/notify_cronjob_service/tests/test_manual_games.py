import sys
import unittest
from datetime import datetime, timedelta, timezone
from pathlib import Path
from types import SimpleNamespace

PACKAGE_DIR = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(PACKAGE_DIR))

from manual_games import add_manual_games, without_replaced_games

TAIPEI = timezone(timedelta(hours=8))


def game(day, hour, away="Example Opponent A", game_id=None):
    return SimpleNamespace(
        id=game_id,
        start_datetime=datetime(2026, 12, day, hour, tzinfo=TAIPEI),
        home_team="Example Alumni",
        away_team=away,
    )


class WeeklyManualGamesTest(unittest.TestCase):
    def test_added_games_join_the_league_list_in_time_order(self):
        league = game(20, 13)
        stored = game(20, 13, game_id=1)
        friendly = game(20, 9, game_id=2)
        extra = game(21, 9, away="Example Opponent B", game_id=3)
        self.assertEqual(
            add_manual_games(
                [league],
                [stored, extra, friendly],
                {2: "friendly", 3: "league_extra"},
                TAIPEI,
            ),
            [friendly, league, extra],
        )

    def test_an_extra_the_league_lists_appears_once(self):
        league = game(20, 13)
        extra = game(20, 9, game_id=1)
        self.assertEqual(
            add_manual_games([league], [extra], {1: "league_extra"}, TAIPEI), [league]
        )

    def test_a_cancelled_game_added_again_does_not_hide_the_new_one(self):
        replaced, dropped = game(20, 9), game(21, 9)
        self.assertEqual(
            without_replaced_games([replaced, dropped], [game(20, 13)], TAIPEI),
            [dropped],
        )


if __name__ == "__main__":
    unittest.main()
