from collections import defaultdict
from dataclasses import dataclass, field
from datetime import date, datetime, tzinfo
from typing import Sequence

GAME_FIELDS = (
    "year",
    "season",
    "start_datetime",
    "duration",
    "location",
    "home_team",
    "away_team",
)


@dataclass
class SyncPlan:
    to_add: list = field(default_factory=list)
    to_cancel: list = field(default_factory=list)
    # (stored game, crawled game) pairs that describe the same game.
    to_update: list = field(default_factory=list)
    # (cancelled stored game, crawled game) pairs: the crawler still lists a
    # game that is cancelled here, so it is not re-added.
    blocked: list = field(default_factory=list)


def same_fields(stored, crawled) -> bool:
    return all(getattr(stored, name) == getattr(crawled, name) for name in GAME_FIELDS)


def _local_date(game, local_timezone: tzinfo) -> date:
    return game.start_datetime.astimezone(local_timezone).date()


def _teams(game) -> frozenset:
    return frozenset((game.home_team, game.away_team))


def _pair_day(stored: list, crawled: list) -> tuple[list, list, list]:
    """Return (matched pairs, unmatched stored, unmatched crawled) for one day."""
    if len(stored) == 1 and len(crawled) == 1:
        # The only game on that day is the same game, even if the opponent or
        # location changed.
        return [(stored[0], crawled[0])], [], []

    pairs = []
    stored_left = list(stored)
    crawled_left = []
    for game in crawled:
        exact = next((s for s in stored_left if same_fields(s, game)), None)
        if exact is None:
            crawled_left.append(game)
        else:
            stored_left.remove(exact)
            pairs.append((exact, game))

    crawled_unmatched = []
    for game in crawled_left:
        candidates = [s for s in stored_left if _teams(s) == _teams(game)]
        same_teams_crawled = [c for c in crawled_left if _teams(c) == _teams(game)]
        if len(candidates) == 1 and len(same_teams_crawled) == 1:
            stored_left.remove(candidates[0])
            pairs.append((candidates[0], game))
        else:
            crawled_unmatched.append(game)
    return pairs, stored_left, crawled_unmatched


def plan_schedule_sync(
    stored_games: Sequence,
    crawled_games: Sequence,
    now: datetime,
    local_timezone: tzinfo,
    cancelled_games: Sequence = (),
) -> SyncPlan:
    """Compare active stored games with crawled games, grouped by local date.

    Games that already started are never added or cancelled, and a change is
    only applied when the old or the new start time is still in the future.
    A crawled game that matches a cancelled stored game (same day and teams,
    or the only game of a day with no active game) is blocked instead of
    added, because the league may cancel a game without updating its site.
    """
    stored_by_day = defaultdict(list)
    crawled_by_day = defaultdict(list)
    for game in stored_games:
        stored_by_day[_local_date(game, local_timezone)].append(game)
    for game in crawled_games:
        crawled_by_day[_local_date(game, local_timezone)].append(game)
    cancelled_by_day = defaultdict(list)
    for game in cancelled_games:
        cancelled_by_day[_local_date(game, local_timezone)].append(game)

    plan = SyncPlan()
    for day in sorted(set(stored_by_day) | set(crawled_by_day)):
        pairs, stored_left, crawled_left = _pair_day(
            stored_by_day.get(day, []), crawled_by_day.get(day, [])
        )
        for stored, crawled in pairs:
            if same_fields(stored, crawled):
                continue
            if stored.start_datetime < now and crawled.start_datetime < now:
                continue
            plan.to_update.append((stored, crawled))
        plan.to_cancel.extend(g for g in stored_left if g.start_datetime >= now)
        cancelled = cancelled_by_day.get(day, [])
        only_game = (
            len(cancelled) == 1
            and not stored_by_day.get(day)
            and len(crawled_by_day.get(day, [])) == 1
        )
        for game in crawled_left:
            if game.start_datetime < now:
                continue
            match = next((c for c in cancelled if _teams(c) == _teams(game)), None)
            if match is None and only_game:
                match = cancelled[0]
            if match is None:
                plan.to_add.append(game)
            else:
                plan.blocked.append((match, game))
    return plan


def describe_change(stored, crawled) -> list[str]:
    labels = {
        "start_datetime": "時間",
        "duration": "時長",
        "location": "場地",
        "home_team": "主隊",
        "away_team": "客隊",
        "year": "年度",
        "season": "季別",
    }
    return [
        labels[name]
        for name in GAME_FIELDS
        if getattr(stored, name) != getattr(crawled, name)
    ]


def change_announcement(old_summary: str, new_summary: str) -> str:
    return (
        "⚠️ 賽程異動\n"
        f"原：{old_summary}\n"
        f"新：{new_summary}\n"
        "已回覆出席的隊友，請確認新的時間地點是否仍能出席；不行的話請更新回覆。"
    )


def apply_plan(plan: SyncPlan, now: datetime, actions) -> None:
    """Run a sync plan through ``actions``, which owns DB writes and messages.

    Each change is written before it is announced, so a failed or repeated
    run never announces the same change twice.
    """
    for stored, crawled in plan.to_update:
        announcement = change_announcement(
            actions.summary(stored), actions.summary(crawled)
        )
        changed = "、".join(describe_change(stored, crawled))
        actions.update_game(stored.id, crawled)
        actions.manage(f"賽程更新 -- 比賽{changed}異動，出席回覆保留\n{announcement}")
        if stored.invitation_time is None:
            # Not announced yet: the later invitation already carries the new details.
            continue
        if not actions.broadcast(announcement):
            actions.alarm(f"賽程異動通知發送失敗，請幹部手動通知\n{announcement}")

    for game in plan.to_add:
        actions.add_game(game)
        actions.log(f"賽程更新 -- 已成功添加新比賽\n{actions.summary(game)}")

    for game in plan.to_cancel:
        actions.cancel_game(game.id, now)
        actions.log(f"賽程更新 -- 已成功取消這場比賽\n{actions.summary(game)}")

    for cancelled, crawled in plan.blocked:
        actions.manage(
            "賽程更新 -- 官網仍列出一場已取消的比賽，未重新加入\n"
            f"已取消：{actions.summary(cancelled)}\n"
            f"官網：{actions.summary(crawled)}\n"
            "若比賽確實取消可忽略；若照常進行，請到 Web Portal 比賽頁按「恢復比賽」。"
        )
