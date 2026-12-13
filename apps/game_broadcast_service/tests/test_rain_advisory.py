import sys
import unittest
from dataclasses import dataclass, field
from datetime import datetime, timedelta, timezone
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import rain_advisory  # noqa: E402

TAIPEI = timezone(timedelta(hours=8))
NOW = datetime(2026, 12, 25, 7, tzinfo=TAIPEI)


@dataclass(frozen=True)
class Roster:
    game_id: int
    start_datetime: datetime
    replies: dict
    location: str = "Example Park"


@dataclass
class FakeRepository:
    rosters: list
    published: list = field(default_factory=list)
    sent_titles: set = field(default_factory=set)

    def invited_game_rosters(self, start_from, start_before):
        self.window = (start_from, start_before)
        return self.rosters

    def publish(self, **values):
        key = (values["game_id"], values["title"])
        if key in self.sent_titles:
            return None
        self.sent_titles.add(key)
        self.published.append(values)
        return len(self.published)


def at(hour):
    return datetime(2026, 12, 25, hour, tzinfo=TAIPEI)


class RainAdvisoryRunTest(unittest.TestCase):
    def setUp(self):
        self.broadcasts = []
        self.asked = []

    def run_advisory(self, repository, probability):
        def rain_probability(location, begin, end):
            self.asked.append((location, begin, end))
            return probability

        return rain_advisory.run(
            repository, rain_probability, self.broadcasts.append, NOW, TAIPEI
        )

    def test_rainy_game_day_notifies_app_and_line_once(self):
        repository = FakeRepository(
            [Roster(1, at(11), {10: 1, 11: None}), Roster(2, at(14), {11: 2, 12: 1})]
        )
        self.assertEqual(self.run_advisory(repository, 70), "sent")
        self.assertEqual(self.asked, [("Example Park", at(11), at(17))])
        notice = repository.published[0]
        self.assertEqual(notice["notification_type"], "game_reminder")
        self.assertEqual(notice["game_id"], 1)
        self.assertEqual(notice["recipient_ids"], [10, 11, 12])
        self.assertEqual(notice["title"], "今天Example Park可能下雨☔")
        self.assertIn("降雨機率最高 70%", notice["body"])
        self.assertEqual(self.broadcasts, [f"{notice['title']}\n{notice['body']}"])
        self.assertEqual(repository.window[1], datetime(2026, 12, 26, tzinfo=TAIPEI))

        self.assertEqual(self.run_advisory(repository, 80), "already_sent")
        self.assertEqual(len(self.broadcasts), 1)

    def test_dry_or_unknown_forecast_sends_nothing(self):
        repository = FakeRepository([Roster(1, at(11), {10: 1})])
        self.assertEqual(self.run_advisory(repository, 49), "dry")
        self.assertEqual(self.run_advisory(repository, None), "weather_unavailable")
        self.assertEqual((repository.published, self.broadcasts), ([], []))

    def test_no_games_today(self):
        self.assertEqual(self.run_advisory(FakeRepository([]), 90), "no_games")
        self.assertEqual(self.asked, [])


class MaxRainProbabilityTest(unittest.TestCase):
    @staticmethod
    def entry(start_hour, value):
        start = at(start_hour)
        return {
            "StartTime": start.strftime("%Y-%m-%dT%H:%M:%S+08:00"),
            "EndTime": (start + timedelta(hours=3)).strftime("%Y-%m-%dT%H:%M:%S+08:00"),
            "ElementValue": [{"ProbabilityOfPrecipitation": str(value)}],
        }

    def data(self):
        return {
            "WeatherElement": [
                {"ElementName": "溫度", "Time": []},
                {
                    "ElementName": "3小時降雨機率",
                    "Time": [
                        self.entry(6, 90),
                        self.entry(9, 20),
                        self.entry(12, 60),
                        self.entry(15, 95),
                    ],
                },
            ]
        }

    def test_only_periods_overlapping_the_games_count(self):
        self.assertEqual(
            rain_advisory.max_rain_probability(self.data(), at(11), at(14)), 60
        )
        self.assertEqual(
            rain_advisory.max_rain_probability(self.data(), at(9), at(12)), 20
        )

    def test_no_overlapping_period_returns_none(self):
        self.assertIsNone(
            rain_advisory.max_rain_probability(self.data(), at(19), at(22))
        )


if __name__ == "__main__":
    unittest.main()
