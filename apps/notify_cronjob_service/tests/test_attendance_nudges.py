import sys
import unittest
from dataclasses import dataclass, field
from datetime import datetime, timedelta, timezone
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import attendance_nudges  # noqa: E402

TAIPEI = timezone(timedelta(hours=8))
NOW = datetime(2026, 12, 21, 20, tzinfo=TAIPEI)  # Monday evening


ALERT = "【人數警示】"


def is_current_team(name):
    return name == "Example Alumni"


@dataclass(frozen=True)
class Roster:
    game_id: int
    start_datetime: datetime
    replies: dict
    home_team: str = "Example Alumni"
    away_team: str = "Example Opponent"
    location: str = "Example Park"
    trackable: frozenset = frozenset()


@dataclass
class FakeRepository:
    rosters: list
    officers: tuple = (90, 91)
    published: list = field(default_factory=list)
    already_sent: set = field(default_factory=set)
    windows: list = field(default_factory=list)
    released: list = field(default_factory=list)

    def invited_game_rosters(self, start_from, start_before):
        self.windows.append((start_from, start_before))
        return [
            r for r in self.rosters if start_from <= r.start_datetime < start_before
        ]

    def release_lapsed_pauses(self, now):
        self.released.append((now, len(self.windows)))
        return 0

    def officer_recipient_ids(self):
        return self.officers

    def publish(self, **values):
        prefixes = values.get("dedupe_prefixes")
        key = (
            values["notification_type"],
            values["game_id"],
            prefixes or values["title"],
        )
        if key in self.already_sent:
            return None
        self.already_sent.add(key)
        self.published.append(values)
        return len(self.published)


def roster(game_id, days, replies, hour=11, trackable=None):
    start = datetime(2026, 12, 21, hour, tzinfo=TAIPEI) + timedelta(days=days)
    tracked = frozenset(replies) if trackable is None else frozenset(trackable)
    return Roster(game_id, start, replies, trackable=tracked)


def reminders(repository):
    """Member reply reminders; officer alerts share the type but not the title."""
    return [n for n in repository.published if not n["title"].startswith(ALERT)]


class AttendanceNudgesTest(unittest.TestCase):
    def run_nudges(self, repository, minimum=10):
        return attendance_nudges.run(
            repository, NOW, TAIPEI, is_current_team, minimum_players=minimum
        )

    def test_unanswered_players_get_one_reminder_for_games_within_three_days(self):
        repository = FakeRepository(
            [roster(1, 3, {10: None, 11: 1, 12: None}), roster(2, 4, {10: None})]
        )
        summary = self.run_nudges(repository, minimum=1)
        self.assertEqual(summary.reply_reminders, 1)
        (reminder,) = reminders(repository)
        self.assertEqual(reminder["notification_type"], "attendance_reminder")
        self.assertEqual(reminder["recipient_ids"], (10, 12))
        self.assertEqual(reminder["title"], "12/24（四）的比賽等待你的回覆")
        self.assertIn("11:00 vs Example Opponent @Example Park", reminder["body"])
        self.assertEqual(
            repository.windows[0][1], datetime(2026, 12, 27, tzinfo=TAIPEI)
        )

    def test_rerun_sends_nothing_new(self):
        repository = FakeRepository([roster(1, 2, {10: None, 11: 2})])
        first = self.run_nudges(repository)
        second = self.run_nudges(repository)
        self.assertEqual((first.reply_reminders, first.shorthanded_alerts), (1, 1))
        self.assertEqual((second.reply_reminders, second.shorthanded_alerts), (0, 0))

    def test_everyone_replied_means_no_reminder(self):
        repository = FakeRepository([roster(1, 3, {10: 1, 11: 2})])
        self.assertEqual(self.run_nudges(repository, minimum=1).reply_reminders, 0)

    def test_officers_are_alerted_when_short_within_five_days(self):
        replies = {10: 1, 11: 3, 12: 4, 13: 2, 14: None, 15: 5}
        repository = FakeRepository([roster(1, 5, replies), roster(2, 6, replies)])
        summary = self.run_nudges(repository, minimum=4)
        self.assertEqual(summary.shorthanded_alerts, 1)
        (alert,) = [n for n in repository.published if n["title"].startswith(ALERT)]
        self.assertEqual(alert["recipient_ids"], (90, 91))
        self.assertEqual(alert["game_id"], 1)
        self.assertEqual(
            alert["title"],
            "【人數警示】12/26（六）11:00 vs Example Opponent 目前能到 3 人",
        )
        self.assertEqual(alert["body"], "距開賽 5 天，還有 1 人待追蹤。")

    def test_short_game_alerts_once_at_five_three_and_one_day(self):
        game = roster(1, 5, {10: 1, 11: None})
        repository = FakeRepository([game])
        sent = []
        for day in range(6):
            now = NOW + timedelta(days=day)
            sent.append(
                attendance_nudges.run(
                    repository, now, TAIPEI, is_current_team, minimum_players=5
                ).shorthanded_alerts
            )
        self.assertEqual(sent, [1, 0, 1, 0, 1, 0])
        stages = [
            n["body"].split("，")[0]
            for n in repository.published
            if n["title"].startswith(ALERT)
        ]
        self.assertEqual(stages, ["距開賽 5 天", "距開賽 3 天", "距開賽 1 天"])

    def test_changed_count_within_a_stage_does_not_alert_again(self):
        game = roster(1, 5, {10: 1, 11: None, 12: None})
        repository = FakeRepository([game])
        self.run_nudges(repository, minimum=5)
        repository.rosters = [roster(1, 5, {10: 1, 11: 1, 12: None})]
        summary = attendance_nudges.run(
            repository, NOW + timedelta(days=1), TAIPEI, is_current_team, 5
        )
        self.assertEqual(summary.shorthanded_alerts, 0)

    def test_missed_stage_is_not_sent_late(self):
        repository = FakeRepository([roster(1, 2, {10: 1})])
        self.run_nudges(repository, minimum=5)
        titles = [n["title"] for n in repository.published]
        self.assertEqual(len(titles), 1)
        self.assertTrue(repository.published[0]["body"].startswith("距開賽 3 天，"))

    def test_enough_players_means_no_alert(self):
        repository = FakeRepository([roster(1, 1, {10: 1, 11: 1})])
        self.assertEqual(self.run_nudges(repository, minimum=2).shorthanded_alerts, 0)

    def test_away_game_names_the_home_team_as_opponent(self):
        game = Roster(
            1,
            datetime(2026, 12, 22, 9, tzinfo=TAIPEI),
            {10: None},
            home_team="Example Host",
            away_team="Example Alumni",
            location=None,
            trackable=frozenset({10}),
        )
        repository = FakeRepository([game])
        self.run_nudges(repository, minimum=1)
        self.assertEqual(
            reminders(repository)[0]["body"],
            "09:00 vs Example Host，能不能來都麻煩點進來回覆一下，幫幹部一個忙🙏",
        )

    def test_officer_alerts_are_written_before_member_reminders(self):
        repository = FakeRepository(
            [roster(1, 1, {10: None}), roster(2, 3, {11: None})]
        )
        self.run_nudges(repository, minimum=5)
        titles = [n["title"] for n in repository.published]
        self.assertEqual(len(titles), 4)
        self.assertTrue(all(t.startswith(ALERT) for t in titles[:2]))
        self.assertFalse(any(t.startswith(ALERT) for t in titles[2:]))

    def test_only_trackable_players_are_reminded_and_counted(self):
        repository = FakeRepository(
            [roster(1, 1, {10: 1, 11: None, 12: None}, trackable={10, 11})]
        )
        summary = self.run_nudges(repository, minimum=5)
        self.assertEqual(summary.reply_reminders, 1)
        (reminder,) = reminders(repository)
        self.assertEqual(reminder["recipient_ids"], (11,))
        (alert,) = [n for n in repository.published if n["title"].startswith(ALERT)]
        self.assertEqual(alert["body"], "距開賽 1 天，還有 1 人待追蹤。")

    def test_lapsed_pauses_are_released_before_rosters_are_read(self):
        repository = FakeRepository([])
        attendance_nudges.run(repository, NOW, TAIPEI, lambda name: True)
        self.assertEqual(repository.released, [(NOW, 0)])

    def test_no_trackable_unanswered_player_means_no_reminder(self):
        repository = FakeRepository([roster(1, 3, {10: None}, trackable=set())])
        self.assertEqual(self.run_nudges(repository, minimum=1).reply_reminders, 0)

    def test_games_that_already_started_are_left_out(self):
        repository = FakeRepository([roster(1, 0, {10: None}, hour=13)])
        self.assertEqual(self.run_nudges(repository).reply_reminders, 0)


class MinimumPlayersSettingTest(unittest.TestCase):
    def test_invalid_values_fall_back_to_ten(self):
        import envs

        self.assertEqual(envs.attendance_nudges_minimum_players({}), 10)
        self.assertEqual(
            envs.attendance_nudges_minimum_players(
                {"ATTENDANCE_ALERT_MIN_PLAYERS": "9"}
            ),
            9,
        )
        for raw in ("0", "abc", "99"):
            self.assertEqual(
                envs.attendance_nudges_minimum_players(
                    {"ATTENDANCE_ALERT_MIN_PLAYERS": raw}
                ),
                10,
            )


if __name__ == "__main__":
    unittest.main()
