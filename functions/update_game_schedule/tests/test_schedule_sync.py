import sys
import unittest
from dataclasses import dataclass, replace
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Optional

FUNCTION_DIR = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(FUNCTION_DIR))

from schedule_sync import (
    SyncPlan,
    apply_plan,
    describe_change,
    plan_schedule_sync,
    split_league_status,
)

TAIPEI = timezone(timedelta(hours=8))
TEAM = "Example Alumni"


@dataclass
class FakeGame:
    start_datetime: datetime
    away_team: str = "Example Opponent A"
    home_team: str = TEAM
    location: str = "Example Field 1"
    duration: int = 150
    year: int = 2026
    season: int = 2
    id: Optional[int] = None
    invitation_time: Optional[datetime] = None
    league_status_code: Optional[str] = None
    league_comment: Optional[str] = None


def at(day, hour, minute=0):
    return datetime(2026, 12, day, hour, minute, tzinfo=TAIPEI)


class PlanScheduleSyncTest(unittest.TestCase):
    def setUp(self):
        self.now = at(13, 8)

    def plan(self, stored, crawled, now=None):
        return plan_schedule_sync(stored, crawled, now or self.now, TAIPEI)

    def test_unchanged_games_produce_no_actions(self):
        stored = [FakeGame(at(20, 9), id=1)]
        plan = self.plan(stored, [FakeGame(at(20, 9))])
        self.assertEqual((plan.to_add, plan.to_cancel, plan.to_update), ([], [], []))

    def test_time_change_updates_the_stored_game(self):
        stored = FakeGame(at(20, 9), id=1)
        crawled = FakeGame(at(20, 13))
        plan = self.plan([stored], [crawled])
        self.assertEqual(plan.to_update, [(stored, crawled)])
        self.assertEqual((plan.to_add, plan.to_cancel), ([], []))
        self.assertEqual(describe_change(stored, crawled), ["時間"])

    def test_only_game_of_the_day_matches_even_with_new_opponent_and_field(self):
        stored = FakeGame(at(20, 9), id=1)
        crawled = FakeGame(
            at(20, 11), away_team="Example Opponent B", location="Example Field 2"
        )
        plan = self.plan([stored], [crawled])
        self.assertEqual(plan.to_update, [(stored, crawled)])
        self.assertEqual(describe_change(stored, crawled), ["時間", "場地", "客隊"])

    def test_home_and_away_swap_on_the_only_game_is_an_update(self):
        stored = FakeGame(at(20, 9), id=1)
        crawled = replace(stored, home_team=stored.away_team, away_team=TEAM, id=None)
        plan = self.plan([stored], [crawled])
        self.assertEqual(plan.to_update, [(stored, crawled)])

    def test_moving_to_another_day_is_a_reschedule(self):
        stored = FakeGame(at(20, 9), id=1)
        crawled = FakeGame(at(21, 9))
        plan = self.plan([stored], [crawled])
        self.assertEqual(plan.rescheduled, [(stored, crawled)])
        self.assertEqual((plan.to_cancel, plan.to_add, plan.to_update), ([], [], []))

    def test_move_to_another_day_needs_the_same_teams(self):
        stored = FakeGame(at(20, 9), id=1)
        crawled = FakeGame(at(21, 9), away_team="Example Opponent B")
        plan = self.plan([stored], [crawled])
        self.assertEqual(plan.rescheduled, [])
        self.assertEqual((plan.to_cancel, plan.to_add), ([stored], [crawled]))

    def test_ambiguous_move_to_another_day_stays_cancel_and_add(self):
        stored = FakeGame(at(20, 9), id=1)
        crawled = [FakeGame(at(21, 9)), FakeGame(at(22, 9))]
        plan = self.plan([stored], crawled)
        self.assertEqual(plan.rescheduled, [])
        self.assertEqual((plan.to_cancel, plan.to_add), ([stored], crawled))

    def test_move_beyond_the_window_stays_cancel_and_add(self):
        stored = FakeGame(at(14, 9), id=1)
        crawled = FakeGame(datetime(2027, 1, 14, 9, tzinfo=TAIPEI))
        plan = self.plan([stored], [crawled])
        self.assertEqual(plan.rescheduled, [])
        self.assertEqual((plan.to_cancel, plan.to_add), ([stored], [crawled]))

    def test_doubleheader_pairs_by_opponent(self):
        first = FakeGame(at(20, 9), id=1)
        second = FakeGame(at(20, 13), away_team="Example Opponent B", id=2)
        moved_second = replace(second, start_datetime=at(20, 15), id=None)
        plan = self.plan([first, second], [replace(first, id=None), moved_second])
        self.assertEqual(plan.to_update, [(second, moved_second)])
        self.assertEqual((plan.to_add, plan.to_cancel), ([], []))

    def test_doubleheader_against_same_opponent_keeps_exact_match_and_updates_other(
        self,
    ):
        first = FakeGame(at(20, 9), id=1)
        second = FakeGame(at(20, 13), id=2)
        moved_second = replace(second, start_datetime=at(20, 15), id=None)
        plan = self.plan([first, second], [replace(first, id=None), moved_second])
        self.assertEqual(plan.to_update, [(second, moved_second)])
        self.assertEqual((plan.to_add, plan.to_cancel), ([], []))

    def test_same_opponent_doubleheader_both_moved_pairs_in_time_order(self):
        first = FakeGame(at(20, 9), id=1)
        second = FakeGame(at(20, 13), id=2)
        crawled = [FakeGame(at(20, 14)), FakeGame(at(20, 10))]
        plan = self.plan([first, second], crawled)
        self.assertEqual(
            sorted(plan.to_update, key=lambda pair: pair[0].id),
            [(first, crawled[1]), (second, crawled[0])],
        )
        self.assertEqual((plan.to_cancel, plan.to_add), ([], []))

    def test_doubleheader_losing_its_second_game_is_a_reduced_day(self):
        first = FakeGame(at(20, 9), id=1)
        second = FakeGame(at(20, 13), away_team="Example Opponent B", id=2)
        plan = self.plan([first, second], [replace(first, id=None)])
        self.assertEqual(plan.to_cancel, [])
        (reduced,) = plan.reduced_days
        self.assertEqual(reduced.cancelled, [second])
        self.assertEqual([stored for stored, _ in reduced.remaining], [first])

    def test_same_opponent_doubleheader_losing_one_keeps_the_closest(self):
        first = FakeGame(at(20, 9), id=1)
        second = FakeGame(at(20, 13), id=2)
        moved = FakeGame(at(20, 14))
        plan = self.plan([first, second], [moved])
        self.assertEqual(plan.to_update, [(second, moved)])
        (reduced,) = plan.reduced_days
        self.assertEqual(reduced.cancelled, [first])

    def test_only_remaining_game_pairs_even_with_a_new_opponent(self):
        first = FakeGame(at(20, 9), id=1)
        second = FakeGame(at(20, 13), away_team="Example Opponent B", id=2)
        crawled = FakeGame(at(20, 13), away_team="Example Opponent C")
        plan = self.plan([first, second], [crawled])
        self.assertEqual(plan.to_update, [(second, crawled)])
        self.assertEqual(plan.reduced_days[0].cancelled, [first])
        self.assertEqual(plan.to_add, [])

    def test_whole_day_removed_is_a_plain_cancellation(self):
        first = FakeGame(at(20, 9), id=1)
        second = FakeGame(at(20, 13), id=2)
        plan = self.plan([first, second], [])
        self.assertEqual(plan.to_cancel, [first, second])
        self.assertEqual(plan.reduced_days, [])

    def test_second_game_added_to_a_day_is_added_not_matched(self):
        stored = FakeGame(at(20, 9), id=1)
        extra = FakeGame(at(20, 13), away_team="Example Opponent B")
        plan = self.plan([stored], [replace(stored, id=None), extra])
        self.assertEqual(plan.to_add, [extra])
        self.assertEqual((plan.to_cancel, plan.to_update), ([], []))

    def test_game_moved_later_after_original_start_is_updated_not_duplicated(self):
        stored = FakeGame(at(13, 9), id=1)
        crawled = FakeGame(at(13, 14))
        plan = self.plan([stored], [crawled], now=at(13, 10))
        self.assertEqual(plan.to_update, [(stored, crawled)])
        self.assertEqual((plan.to_add, plan.to_cancel), ([], []))

    def test_started_games_are_not_cancelled_added_or_changed(self):
        now = at(13, 12)
        started = FakeGame(at(13, 9), id=1)
        plan = self.plan([started], [], now=now)
        self.assertEqual(plan.to_cancel, [])
        past_crawled = FakeGame(at(13, 10), away_team="Example Opponent B")
        plan = self.plan([], [past_crawled], now=now)
        self.assertEqual(plan.to_add, [])
        plan = self.plan(
            [started], [replace(started, start_datetime=at(13, 10))], now=now
        )
        self.assertEqual(plan.to_update, [])

    def test_disappeared_future_game_is_cancelled(self):
        stored = FakeGame(at(20, 9), id=1)
        plan = self.plan([stored], [])
        self.assertEqual(plan.to_cancel, [stored])

    def test_days_use_taipei_time_not_utc(self):
        # 07:00 Taipei is 23:00 UTC on the previous day.
        stored = FakeGame(at(20, 7), id=1)
        crawled = FakeGame(datetime(2026, 12, 20, 1, 0, tzinfo=timezone.utc))
        plan = self.plan([stored], [crawled])
        self.assertEqual(plan.to_update, [(stored, crawled)])


class CancelledGameSyncTest(unittest.TestCase):
    now = at(13, 8)

    def plan(self, stored, crawled, cancelled):
        return plan_schedule_sync(
            stored, crawled, self.now, TAIPEI, cancelled_games=cancelled
        )

    def test_manually_cancelled_game_still_on_the_site_is_not_re_added(self):
        cancelled = FakeGame(at(20, 9), id=1)
        crawled = FakeGame(at(20, 9))
        plan = self.plan([], [crawled], [cancelled])
        self.assertEqual(plan.to_add, [])
        self.assertEqual(plan.blocked, [(cancelled, crawled)])

    def test_cancelled_only_game_blocks_a_moved_listing_on_that_day(self):
        cancelled = FakeGame(at(20, 9), id=1)
        crawled = FakeGame(at(20, 13), away_team="Example Opponent B")
        plan = self.plan([], [crawled], [cancelled])
        self.assertEqual(plan.blocked, [(cancelled, crawled)])
        self.assertEqual(plan.to_add, [])

    def test_doubleheader_blocks_only_the_cancelled_opponent(self):
        active = FakeGame(at(20, 9), id=1)
        cancelled = FakeGame(at(20, 13), away_team="Example Opponent B", id=2)
        crawled = [replace(active, id=None), replace(cancelled, id=None)]
        plan = self.plan([active], crawled, [cancelled])
        self.assertEqual(plan.blocked, [(cancelled, crawled[1])])
        self.assertEqual((plan.to_add, plan.to_update, plan.to_cancel), ([], [], []))

    def test_new_opponent_beside_an_active_game_is_still_added(self):
        active = FakeGame(at(20, 9), id=1)
        cancelled = FakeGame(at(20, 13), away_team="Example Opponent B", id=2)
        extra = FakeGame(at(20, 16), away_team="Example Opponent C")
        plan = self.plan([active], [replace(active, id=None), extra], [cancelled])
        self.assertEqual(plan.to_add, [extra])
        self.assertEqual(plan.blocked, [])

    def test_cancellation_on_another_day_does_not_block(self):
        cancelled = FakeGame(at(20, 9), id=1)
        crawled = FakeGame(at(21, 9))
        plan = self.plan([], [crawled], [cancelled])
        self.assertEqual(plan.to_add, [crawled])
        self.assertEqual(plan.blocked, [])


class LeagueStatusSyncTest(unittest.TestCase):
    now = at(13, 8)

    def plan(self, stored, crawled, postponed=(), held=()):
        return plan_schedule_sync(
            stored,
            crawled,
            self.now,
            TAIPEI,
            postponed_games=postponed,
            held_games=held,
        )

    def test_split_keeps_only_game_fields_and_treats_old_records_as_scheduled(self):
        fields = {"year": 2027, "home_team": TEAM}
        records = [
            dict(fields),
            dict(fields, league_status="scheduled", league_status_code="finish"),
            dict(
                fields,
                league_status="postponed",
                league_status_code="delay",
                league_comment="因雨延賽",
            ),
            dict(fields, league_status="unknown", league_status_code="cancel"),
        ]
        scheduled, postponed, unknown = split_league_status(records)
        self.assertEqual([e[0] for e in scheduled], [fields, fields])
        self.assertEqual(postponed, [(fields, "delay", "因雨延賽")])
        self.assertEqual(unknown, [(fields, "cancel", None)])

    def test_postponed_game_is_cancelled_with_notice_not_plainly(self):
        stored = FakeGame(at(20, 9), id=1)
        postponed = FakeGame(at(20, 9), league_comment="因雨延賽")
        plan = self.plan([stored], [], postponed=[postponed])
        self.assertEqual(plan.postponed, [(stored, postponed)])
        self.assertEqual((plan.to_cancel, plan.to_add, plan.to_update), ([], [], []))

    def test_postponed_doubleheader_game_matches_by_opponent(self):
        first = FakeGame(at(20, 9), id=1)
        second = FakeGame(at(20, 13), away_team="Example Opponent B", id=2)
        postponed = replace(second, id=None)
        plan = self.plan([first, second], [replace(first, id=None)], [postponed])
        self.assertEqual(plan.postponed, [(second, postponed)])
        self.assertEqual((plan.to_cancel, plan.to_update), ([], []))

    def test_postponed_row_without_time_still_matches_its_day(self):
        stored = FakeGame(at(20, 9), id=1)
        postponed = FakeGame(at(20, 0), away_team="Example Opponent B")
        plan = self.plan([stored], [], postponed=[postponed])
        self.assertEqual(plan.postponed, [(stored, postponed)])

    def test_makeup_game_on_another_day_is_added(self):
        stored = FakeGame(at(20, 9), id=1)
        makeup = FakeGame(at(27, 9))
        plan = self.plan([stored], [makeup], postponed=[replace(stored, id=None)])
        self.assertEqual(plan.to_add, [makeup])
        self.assertEqual([pair[0] for pair in plan.postponed], [stored])

    def test_unknown_status_leaves_the_stored_game_alone(self):
        stored = FakeGame(at(20, 9), id=1)
        held = FakeGame(at(20, 9), league_status_code="cancel")
        plan = self.plan([stored], [], held=[held])
        self.assertEqual(plan.held, [(stored, held)])
        self.assertEqual((plan.to_cancel, plan.to_add, plan.postponed), ([], [], []))

    def test_unknown_status_new_game_is_not_added(self):
        held = FakeGame(at(20, 9), league_status_code="cancel")
        plan = self.plan([], [], held=[held])
        self.assertEqual(plan.held, [(None, held)])
        self.assertEqual(plan.to_add, [])


class ManualGameSyncTest(unittest.TestCase):
    """Games officers added by hand against what the league site lists."""

    def setUp(self):
        self.now = at(13, 8)

    def plan(self, stored, crawled, kinds, **extra):
        plan = plan_schedule_sync(
            stored, crawled, self.now, TAIPEI, manual_kinds=kinds, **extra
        )
        return plan

    def assertUntouched(self, plan):
        for name in ("to_cancel", "to_update", "rescheduled", "adopted", "postponed"):
            self.assertEqual(getattr(plan, name), [], name)

    def test_games_the_league_does_not_list_are_kept(self):
        for kind in ("friendly", "league_extra"):
            plan = self.plan([FakeGame(at(20, 9), id=1)], [], {1: kind})
            self.assertUntouched(plan)
            self.assertEqual(plan.to_add, [])

    def test_another_opponent_that_day_is_added_beside_it(self):
        league = FakeGame(at(20, 13), away_team="Example Opponent B")
        for kind in ("friendly", "league_extra"):
            plan = self.plan([FakeGame(at(20, 9), id=1)], [league], {1: kind})
            self.assertUntouched(plan)
            self.assertEqual(plan.to_add, [league])

    def test_a_friendly_is_never_merged_even_with_the_same_opponent(self):
        league = FakeGame(at(20, 9))
        plan = self.plan([FakeGame(at(20, 9), id=1)], [league], {1: "friendly"})
        self.assertUntouched(plan)
        self.assertEqual(plan.to_add, [league])

    def test_a_listed_extra_is_adopted_and_takes_the_league_time(self):
        extra = FakeGame(at(20, 9), id=1)
        league = FakeGame(at(20, 13))
        plan = self.plan([extra], [league], {1: "league_extra"})
        self.assertEqual(plan.adopted, [extra])
        self.assertEqual(plan.to_update, [(extra, league)])
        self.assertEqual((plan.to_add, plan.to_cancel), ([], []))

    def test_the_ordinary_game_is_matched_before_the_extra(self):
        ordinary = FakeGame(at(20, 9), id=1)
        extra = FakeGame(at(20, 13), id=2)
        kinds = {2: "league_extra"}
        plan = self.plan([ordinary, extra], [FakeGame(at(20, 9))], kinds)
        self.assertUntouched(plan)
        second = FakeGame(at(20, 14))
        plan = self.plan([ordinary, extra], [FakeGame(at(20, 9)), second], kinds)
        self.assertEqual(plan.adopted, [extra])
        self.assertEqual(plan.to_update, [(extra, second)])

    def test_numbers_that_do_not_match_change_nothing(self):
        ordinary = FakeGame(at(20, 9), id=1)
        extra = FakeGame(at(20, 13), id=2)
        league = FakeGame(at(20, 11))
        plan = self.plan([ordinary, extra], [league], {2: "league_extra"})
        self.assertUntouched(plan)
        self.assertEqual(plan.to_add, [])
        self.assertEqual(
            plan.unclear_days, [(at(20, 9).date(), [ordinary, extra], [league])]
        )

    def test_a_postponed_extra_is_adopted_then_postponed(self):
        extra = FakeGame(at(20, 9), id=1)
        postponed = FakeGame(at(20, 9), league_comment="因雨延賽")
        plan = self.plan([extra], [], {1: "league_extra"}, postponed_games=[postponed])
        self.assertEqual(plan.adopted, [extra])
        self.assertEqual(plan.postponed, [(extra, postponed)])

    def test_the_same_opponent_on_another_day_is_added_and_pointed_out(self):
        extra = FakeGame(at(20, 9), id=1)
        league = FakeGame(at(21, 9))
        plan = self.plan([extra], [league], {1: "league_extra"})
        self.assertUntouched(plan)
        self.assertEqual(plan.to_add, [league])
        self.assertEqual(plan.possible_duplicates, [(extra, league)])

    def test_a_cancelled_friendly_does_not_block_the_league(self):
        league = FakeGame(at(20, 9))
        plan = self.plan(
            [],
            [league],
            {1: "friendly"},
            cancelled_games=[FakeGame(at(20, 9), id=1)],
        )
        self.assertEqual((plan.to_add, plan.blocked), ([league], []))

    def test_a_cancelled_extra_blocks_only_the_same_opponent(self):
        cancelled = FakeGame(at(20, 9), id=1)
        same = FakeGame(at(20, 9))
        other = FakeGame(at(20, 9), away_team="Example Opponent B")
        kinds = {1: "league_extra"}
        plan = self.plan([], [same], kinds, cancelled_games=[cancelled])
        self.assertEqual((plan.to_add, plan.blocked), ([], [(cancelled, same)]))
        plan = self.plan([], [other], kinds, cancelled_games=[cancelled])
        self.assertEqual((plan.to_add, plan.blocked), ([other], []))

    def test_an_extra_added_again_is_adopted_despite_the_cancelled_one(self):
        again = FakeGame(at(20, 13), id=2)
        league = FakeGame(at(20, 13))
        plan = self.plan(
            [again],
            [league],
            {1: "league_extra", 2: "league_extra"},
            cancelled_games=[FakeGame(at(20, 9), id=1)],
        )
        self.assertEqual(plan.adopted, [again])
        self.assertEqual((plan.to_add, plan.blocked), ([], []))

    def test_what_is_left_of_a_day_includes_the_added_game(self):
        league = FakeGame(at(20, 9), id=1)
        friendly = FakeGame(at(20, 13), away_team="Example Opponent B", id=2)
        plan = self.plan([league, friendly], [], {2: "friendly"})
        self.assertEqual(plan.to_cancel, [])
        (reduced,) = plan.reduced_days
        self.assertEqual(reduced.cancelled, [league])
        self.assertEqual(reduced.remaining, [(friendly, friendly)])

    def test_adoption_is_stored_before_the_change_and_officers_hear(self):
        extra = FakeGame(at(20, 9), id=1, invitation_time=at(12, 8))
        plan = self.plan([extra], [FakeGame(at(20, 13))], {1: "league_extra"})
        actions = RecordingActions()
        apply_plan(plan, self.now, actions, TAIPEI)
        self.assertEqual(
            actions.kinds(), ["adopt", "manage", "update", "manage", "broadcast"]
        )
        self.assertIn("回覆都保留", actions.calls[1][1])

    def test_unclear_and_possible_duplicates_only_tell_officers(self):
        ordinary, extra = FakeGame(at(20, 9), id=1), FakeGame(at(20, 13), id=2)
        kinds = {2: "league_extra", 3: "league_extra"}
        other_day = FakeGame(at(25, 9), away_team="Example Opponent B", id=3)
        added = FakeGame(at(26, 9), away_team="Example Opponent B")
        plan = self.plan(
            [ordinary, extra, other_day], [FakeGame(at(20, 11)), added], kinds
        )
        actions = RecordingActions()
        apply_plan(plan, self.now, actions, TAIPEI)
        self.assertEqual(actions.kinds(), ["add", "log", "manage", "manage"])
        self.assertIn("系統有 09:00、13:00，聯盟賽程還有 11:00", actions.calls[2][1])
        self.assertIn("如果是同一場", actions.calls[3][1])


class RecordingActions:
    def __init__(self, broadcast_ok=True):
        self.calls = []
        self.app_calls = []
        self.broadcast_ok = broadcast_ok

    def app_notify(self, kind, game, *extra):
        comment = extra[0] if kind == "postponement" else None
        self.app_calls.append((kind, game.id, comment))

    def summary(self, game):
        return f"{game.start_datetime:%m/%d %H:%M} vs {game.away_team} @{game.location}"

    def date_label(self, game):
        start = game.start_datetime.astimezone(TAIPEI)
        return f"{start.month}/{start.day}（{'一二三四五六日'[start.weekday()]}）"

    def opponent(self, game):
        return game.away_team if game.home_team == TEAM else game.home_team

    def update_game(self, game_id, crawled):
        self.calls.append(("update", game_id, crawled.start_datetime))

    def add_game(self, game):
        self.calls.append(("add", game.start_datetime))

    def reschedule_game(self, game_id, crawled):
        self.calls.append(("reschedule", game_id, crawled.start_datetime))
        return 4

    def adopt_game(self, game_id, now):
        self.calls.append(("adopt", game_id))

    def mark_cancellation_announced(self, game_id, now):
        self.calls.append(("announced", game_id))

    def cancel_game(self, game_id, now):
        self.calls.append(("cancel", game_id))

    def broadcast(self, message):
        self.calls.append(("broadcast", message))
        return self.broadcast_ok

    def log(self, message):
        self.calls.append(("log", message))

    def alarm(self, message):
        self.calls.append(("alarm", message))

    def manage(self, message):
        self.calls.append(("manage", message))

    def kinds(self):
        return [call[0] for call in self.calls]


class ApplyPlanTest(unittest.TestCase):
    now = at(13, 8)

    def test_invited_game_change_is_written_then_broadcast(self):
        stored = FakeGame(at(20, 9), id=7, invitation_time=at(10, 12))
        crawled = FakeGame(at(20, 13), location="Example Field 2")
        actions = RecordingActions()
        apply_plan(SyncPlan(to_update=[(stored, crawled)]), self.now, actions)

        self.assertEqual(actions.kinds(), ["update", "manage", "broadcast"])
        self.assertEqual(actions.calls[0], ("update", 7, at(20, 13)))
        self.assertEqual(actions.app_calls, [("change", 7, None)])
        message = actions.calls[2][1]
        self.assertEqual(
            message,
            "賽程有異動，請大家留意⚠️\n"
            "原本：12/20 09:00 vs Example Opponent A @Example Field 1\n"
            "改成：12/20 13:00 vs Example Opponent A @Example Field 2\n"
            "\n"
            "已經回覆的人，麻煩確認新的時間地點還能不能出席，不行的話記得更新回覆喔！",
        )
        self.assertEqual(
            actions.calls[1][1],
            "【賽程異動】12/20（日）比賽時間場地異動：vs Example Opponent A "
            "09:00 → 13:00，Example Field 1 → Example Field 2。"
            "出席回覆已保留，已通知隊員確認。",
        )

    def test_uninvited_game_change_is_not_broadcast(self):
        stored = FakeGame(at(20, 9), id=7)
        actions = RecordingActions()
        apply_plan(
            SyncPlan(to_update=[(stored, FakeGame(at(20, 13)))]), self.now, actions
        )
        self.assertEqual(actions.kinds(), ["update", "manage"])
        self.assertTrue(actions.calls[1][1].endswith("出席回覆已保留。"))
        self.assertEqual(actions.app_calls, [])

    def test_length_change_shows_both_time_ranges(self):
        stored = FakeGame(at(20, 9), id=7, invitation_time=at(10, 12))
        crawled = FakeGame(at(20, 9), duration=180)
        actions = RecordingActions()
        apply_plan(SyncPlan(to_update=[(stored, crawled)]), self.now, actions)
        self.assertIn(
            "比賽時間異動：vs Example Opponent A 09:00–11:30 → 09:00–12:00。",
            actions.calls[1][1],
        )

    def test_opponent_change_is_announced(self):
        stored = FakeGame(at(20, 9), id=7, invitation_time=at(10, 12))
        crawled = FakeGame(at(20, 9), away_team="Example Opponent B")
        actions = RecordingActions()
        apply_plan(SyncPlan(to_update=[(stored, crawled)]), self.now, actions)
        self.assertEqual(actions.kinds(), ["update", "manage", "broadcast"])
        self.assertIn(
            "比賽對手異動：vs Example Opponent A Example Opponent A → Example Opponent B。",
            actions.calls[1][1],
        )

    def test_home_away_swap_only_is_logged_not_announced(self):
        stored = FakeGame(at(20, 9), id=7, invitation_time=at(10, 12))
        crawled = replace(stored, home_team=stored.away_team, away_team=TEAM, id=None)
        actions = RecordingActions()
        apply_plan(SyncPlan(to_update=[(stored, crawled)]), self.now, actions)
        self.assertEqual(actions.kinds(), ["update", "log"])
        self.assertIn("只改了主隊、客隊，不通知隊員", actions.calls[1][1])

    def test_year_or_season_only_change_is_not_broadcast(self):
        stored = FakeGame(at(20, 9), id=7, invitation_time=at(10, 12))
        crawled = FakeGame(at(20, 9), year=2027, season=3)
        actions = RecordingActions()
        apply_plan(SyncPlan(to_update=[(stored, crawled)]), self.now, actions)
        self.assertEqual(actions.kinds(), ["update", "log"])
        self.assertIn("只改了年度、季別", actions.calls[1][1])

    def test_failed_broadcast_raises_an_alarm_with_the_message(self):
        stored = FakeGame(at(20, 9), id=7, invitation_time=at(10, 12))
        actions = RecordingActions(broadcast_ok=False)
        apply_plan(
            SyncPlan(to_update=[(stored, FakeGame(at(20, 13)))]), self.now, actions
        )
        self.assertEqual(actions.kinds(), ["update", "manage", "broadcast", "alarm"])
        self.assertTrue(
            actions.calls[3][1].startswith(
                "【請手動通知】賽程異動的 LINE 沒發出去，請把下面這段轉給隊員：\n"
            )
        )
        self.assertIn("改成：12/20 13:00", actions.calls[3][1])

    def test_blocked_game_tells_officers_how_to_restore(self):
        actions = RecordingActions()
        cancelled = FakeGame(at(20, 9), id=1)
        plan = SyncPlan(blocked=[(cancelled, FakeGame(at(20, 9)))])
        apply_plan(plan, self.now, actions)
        self.assertEqual(
            actions.calls,
            [
                (
                    "manage",
                    "【請確認】12/20（日）09:00 vs Example Opponent A 在系統裡已取消，"
                    "但聯盟賽程上還有。確實取消就不用處理；照常比賽請到比賽頁按「恢復比賽」。",
                )
            ],
        )

    def test_postponed_invited_game_gets_its_own_notice_once(self):
        stored = FakeGame(at(20, 9), id=7, invitation_time=at(10, 12))
        league = FakeGame(at(20, 9), league_comment="因雨延賽")
        actions = RecordingActions()
        apply_plan(SyncPlan(postponed=[(stored, league)]), self.now, actions)
        self.assertEqual(
            actions.kinds(), ["cancel", "manage", "broadcast", "announced"]
        )
        self.assertEqual(actions.app_calls, [("postponement", 7, "因雨延賽")])
        self.assertEqual(
            actions.calls[2][1],
            "⛈️ 下面的比賽延賽囉，當天不用到場：\n"
            "12/20 09:00 vs Example Opponent A @Example Field 1\n"
            "聯盟說明：因雨延賽",
        )

    def test_postponed_broadcast_failure_falls_back_to_generic_notice(self):
        stored = FakeGame(at(20, 9), id=7, invitation_time=at(10, 12))
        actions = RecordingActions(broadcast_ok=False)
        apply_plan(
            SyncPlan(postponed=[(stored, FakeGame(at(20, 9)))]), self.now, actions
        )
        self.assertEqual(actions.kinds(), ["cancel", "manage", "broadcast", "alarm"])
        self.assertEqual(
            actions.calls[2][1],
            "⛈️ 下面的比賽延賽囉，當天不用到場：\n"
            "12/20 09:00 vs Example Opponent A @Example Field 1",
        )
        self.assertTrue(actions.calls[3][1].startswith("【延賽通知失敗】"))

    def test_same_day_postponements_share_one_notice(self):
        first = FakeGame(at(20, 9), id=7, invitation_time=at(10, 12))
        second = FakeGame(
            at(20, 13), id=8, away_team="Example Opponent B", invitation_time=at(10, 12)
        )
        rain = "因雨延賽"
        plan = SyncPlan(
            postponed=[
                (second, FakeGame(at(20, 13), league_comment=rain)),
                (first, FakeGame(at(20, 9), league_comment=rain)),
            ]
        )
        actions = RecordingActions()
        apply_plan(plan, self.now, actions, TAIPEI)
        self.assertEqual(
            actions.kinds(),
            ["cancel", "cancel", "manage", "broadcast", "announced", "announced"],
        )
        self.assertEqual(
            actions.calls[3][1],
            "⛈️ 下面的比賽延賽囉，當天不用到場：\n"
            "12/20 09:00 vs Example Opponent A @Example Field 1\n"
            "12/20 13:00 vs Example Opponent B @Example Field 1\n"
            "聯盟說明：因雨延賽",
        )
        self.assertEqual(
            actions.calls[2][1],
            "【延賽】12/20（日）09:00 vs Example Opponent A、"
            "13:00 vs Example Opponent B（因雨延賽），已通知隊員。",
        )

    def test_different_comments_go_after_each_game(self):
        first = FakeGame(at(20, 9), id=7, invitation_time=at(10, 12))
        second = FakeGame(at(20, 13), id=8, invitation_time=at(10, 12))
        plan = SyncPlan(
            postponed=[
                (first, FakeGame(at(20, 9), league_comment="因雨延賽")),
                (second, FakeGame(at(20, 13), league_comment="場地因素")),
            ]
        )
        actions = RecordingActions()
        apply_plan(plan, self.now, actions, TAIPEI)
        notice = actions.calls[3][1]
        self.assertIn("@Example Field 1（因雨延賽）\n", notice)
        self.assertTrue(notice.endswith("@Example Field 1（場地因素）"))
        self.assertNotIn("聯盟說明", notice)
        self.assertIn("09:00 vs Example Opponent A（因雨延賽）、", actions.calls[2][1])

    def test_postponements_on_different_days_get_separate_notices(self):
        first = FakeGame(at(20, 9), id=7, invitation_time=at(10, 12))
        second = FakeGame(at(21, 9), id=8, invitation_time=at(10, 12))
        plan = SyncPlan(
            postponed=[(first, FakeGame(at(20, 9))), (second, FakeGame(at(21, 9)))]
        )
        actions = RecordingActions()
        apply_plan(plan, self.now, actions, TAIPEI)
        self.assertEqual(actions.kinds().count("broadcast"), 2)

    def test_only_invited_games_are_listed_in_the_member_notice(self):
        invited = FakeGame(at(20, 9), id=7, invitation_time=at(10, 12))
        quiet = FakeGame(at(20, 13), id=8, away_team="Example Opponent B")
        plan = SyncPlan(
            postponed=[(invited, FakeGame(at(20, 9))), (quiet, FakeGame(at(20, 13)))]
        )
        actions = RecordingActions()
        apply_plan(plan, self.now, actions, TAIPEI)
        self.assertEqual(
            actions.kinds(),
            ["cancel", "cancel", "manage", "broadcast", "announced"],
        )
        self.assertNotIn("Example Opponent B", actions.calls[3][1])
        self.assertEqual(actions.calls[4], ("announced", 7))

    def test_postponed_uninvited_game_is_cancelled_quietly(self):
        stored = FakeGame(at(20, 9), id=7)
        actions = RecordingActions()
        apply_plan(
            SyncPlan(postponed=[(stored, FakeGame(at(20, 9)))]), self.now, actions
        )
        self.assertEqual(actions.kinds(), ["cancel", "manage"])
        self.assertTrue(actions.calls[1][1].endswith("Example Opponent A。"))

    def test_unknown_status_raises_an_alarm_without_changes(self):
        stored = FakeGame(at(20, 9), id=7)
        held = FakeGame(at(20, 9), league_status_code="cancel")
        actions = RecordingActions()
        apply_plan(SyncPlan(held=[(stored, held), (None, held)]), self.now, actions)
        self.assertEqual(actions.kinds(), ["alarm", "alarm"])
        self.assertEqual(
            actions.calls[0][1],
            "【系統警示】聯盟賽程出現新的狀態「cancel」：12/20（日）09:00 vs "
            "Example Opponent A。這場先不更動，請確認官網並更新爬蟲的狀態清單。",
        )

    def test_rescheduled_invited_game_clears_replies_and_asks_again(self):
        stored = FakeGame(at(20, 9), id=7, invitation_time=at(10, 12))
        crawled = FakeGame(at(27, 9))
        actions = RecordingActions()
        apply_plan(SyncPlan(rescheduled=[(stored, crawled)]), self.now, actions)
        self.assertEqual(actions.kinds(), ["reschedule", "manage", "broadcast"])
        self.assertEqual(actions.app_calls, [("reschedule", 7, None)])
        self.assertEqual(actions.calls[0], ("reschedule", 7, at(27, 9)))
        self.assertEqual(
            actions.calls[1][1],
            "【賽程異動】12/20（日）比賽日期異動：vs Example Opponent A 改到 "
            "12/27（日）09:00。原本的回覆已清空，已通知隊員重新回覆。",
        )
        self.assertEqual(
            actions.calls[2][1],
            "賽程有異動，請大家留意⚠️\n"
            "原本：12/20 09:00 vs Example Opponent A @Example Field 1\n"
            "改成：12/27 09:00 vs Example Opponent A @Example Field 1\n"
            "\n"
            "因為改了日期，原本的回覆都清空了，麻煩大家重新回覆喔！",
        )

    def test_rescheduled_uninvited_game_is_not_broadcast(self):
        actions = RecordingActions()
        plan = SyncPlan(rescheduled=[(FakeGame(at(20, 9), id=7), FakeGame(at(27, 9)))])
        apply_plan(plan, self.now, actions)
        self.assertEqual(actions.kinds(), ["reschedule", "manage"])

    def reduced(self, cancelled, remaining):
        from schedule_sync import ReducedDay

        return ReducedDay(cancelled[0].start_datetime.date(), cancelled, remaining)

    def test_losing_the_second_game_lists_only_what_is_left(self):
        first = FakeGame(at(20, 9), id=1, invitation_time=at(10, 12))
        second = FakeGame(
            at(20, 13), away_team="Example Opponent B", id=2, invitation_time=at(10, 12)
        )
        plan = SyncPlan(
            reduced_days=[self.reduced([second], [(first, replace(first, id=None))])]
        )
        actions = RecordingActions()
        apply_plan(plan, self.now, actions, TAIPEI)
        self.assertEqual(
            actions.kinds(), ["cancel", "manage", "broadcast", "announced"]
        )
        self.assertEqual(actions.app_calls, [("cancellation", 2, None)])
        self.assertEqual(
            actions.calls[1][1],
            "【比賽取消】聯盟移除了 12/20（日）13:00 vs Example Opponent B。"
            "已發過邀請的話，會自動通知隊員。",
        )
        self.assertEqual(
            actions.calls[2][1],
            "12/20（日）的比賽有變動⚠️ 當天只剩這一場：\n"
            "09:00 vs Example Opponent A @Example Field 1\n"
            "集合時間一樣是 08:00 喔！",
        )
        self.assertEqual(actions.calls[3], ("announced", 2))

    def test_losing_the_first_game_tells_the_new_gathering_time(self):
        first = FakeGame(at(20, 9), id=1, invitation_time=at(10, 12))
        second = FakeGame(at(20, 13), id=2, invitation_time=at(10, 12))
        moved = FakeGame(at(20, 14))
        plan = SyncPlan(
            to_update=[(second, moved)],
            reduced_days=[self.reduced([first], [(second, moved)])],
        )
        actions = RecordingActions()
        apply_plan(plan, self.now, actions, TAIPEI)
        # The change of the remaining game is folded into the day notice.
        self.assertEqual(actions.kinds().count("broadcast"), 1)
        notice = [c[1] for c in actions.calls if c[0] == "broadcast"][0]
        self.assertEqual(
            notice,
            "12/20（日）的比賽有變動⚠️ 當天只剩這一場：\n"
            "14:00（原本 13:00） vs Example Opponent A @Example Field 1\n"
            "集合時間改成 13:00，請大家留意喔！",
        )
        manage = [c[1] for c in actions.calls if c[0] == "manage"]
        self.assertTrue(manage[0].startswith("【賽程異動】"))
        self.assertTrue(manage[0].endswith("已通知隊員確認。"))
        self.assertTrue(manage[1].startswith("【比賽取消】"))
        self.assertLess(
            actions.kinds().index("manage"), actions.kinds().index("broadcast")
        )

    def test_reduced_day_with_an_uninvited_cancelled_game_stays_quiet(self):
        first = FakeGame(at(20, 9), id=1, invitation_time=at(10, 12))
        second = FakeGame(at(20, 13), id=2)
        moved = FakeGame(at(20, 10))
        plan = SyncPlan(
            to_update=[(first, moved)],
            reduced_days=[self.reduced([second], [(first, moved)])],
        )
        actions = RecordingActions()
        apply_plan(plan, self.now, actions, TAIPEI)
        broadcasts = [c[1] for c in actions.calls if c[0] == "broadcast"]
        self.assertEqual(len(broadcasts), 1)
        self.assertTrue(broadcasts[0].startswith("賽程有異動"))

    def test_reduced_day_broadcast_failure_falls_back_to_cancellation(self):
        first = FakeGame(at(20, 9), id=1)
        second = FakeGame(at(20, 13), id=2, invitation_time=at(10, 12))
        plan = SyncPlan(
            reduced_days=[self.reduced([second], [(first, replace(first, id=None))])]
        )
        actions = RecordingActions(broadcast_ok=False)
        apply_plan(plan, self.now, actions, TAIPEI)
        self.assertEqual(actions.kinds(), ["cancel", "manage", "broadcast", "alarm"])
        self.assertTrue(actions.calls[3][1].startswith("【比賽變動通知失敗】"))

    def test_adds_and_cancels_are_applied_and_logged(self):
        actions = RecordingActions()
        plan = SyncPlan(
            to_add=[FakeGame(at(21, 9))], to_cancel=[FakeGame(at(22, 9), id=3)]
        )
        apply_plan(plan, self.now, actions)
        self.assertEqual(actions.kinds(), ["add", "log", "cancel", "manage"])
        self.assertEqual(
            actions.calls[3][1],
            "【比賽取消】聯盟移除了 12/22（二）09:00 vs Example Opponent A。"
            "已發過邀請的話，會自動通知隊員。",
        )
        self.assertEqual(actions.calls[2], ("cancel", 3))


if __name__ == "__main__":
    unittest.main()
