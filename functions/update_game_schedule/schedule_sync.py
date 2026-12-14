from collections import defaultdict
from dataclasses import dataclass, field
from datetime import date, datetime, timedelta, timezone, tzinfo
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
# Changing only these does not change when or where members play.
MEMBER_SILENT_FIELDS = frozenset({"year", "season"})
TAIPEI = timezone(timedelta(hours=8))
# A game that vanished from one day and reappeared on another (same teams)
# within this many days is treated as rescheduled, not cancelled and added.
RESCHEDULE_WINDOW_DAYS = 30
GATHERING_LEAD = timedelta(hours=1)


@dataclass
class SyncPlan:
    to_add: list = field(default_factory=list)
    to_cancel: list = field(default_factory=list)
    # (stored game, crawled game) pairs that describe the same game.
    to_update: list = field(default_factory=list)
    # (cancelled stored game, crawled game) pairs: the crawler still lists a
    # game that is cancelled here, so it is not re-added.
    blocked: list = field(default_factory=list)
    # (stored game, postponed league game) pairs: cancel with a postponement notice.
    postponed: list = field(default_factory=list)
    # (stored game or None, league game) pairs whose league status code is new
    # to us; nothing is changed for that game until a person checks it.
    held: list = field(default_factory=list)
    # (stored game, crawled game) pairs moved to another day: update the game
    # and clear its replies so members answer again.
    rescheduled: list = field(default_factory=list)
    # Days that keep some games but lose others (e.g. a doubleheader that
    # becomes a single game). Members get one notice about what is left
    # instead of a plain cancellation.
    reduced_days: list = field(default_factory=list)


@dataclass
class ReducedDay:
    day: date
    # Stored games that are cancelled on that day.
    cancelled: list
    # (stored game, crawled game) pairs that still take place that day.
    remaining: list


LEAGUE_STATUS_KEYS = ("league_status", "league_status_code", "league_comment")


def split_league_status(records: Sequence[dict]) -> tuple[list, list, list]:
    """Split crawler records into scheduled, postponed and unknown-status lists.

    Each list holds ``(game_fields, status_code, comment)`` where
    ``game_fields`` has only the seven ``Game`` fields. Records from the old
    crawler carry no league status and count as scheduled.
    """
    scheduled, postponed, unknown = [], [], []
    for record in records:
        fields = {k: v for k, v in record.items() if k not in LEAGUE_STATUS_KEYS}
        status = record.get("league_status", "scheduled")
        entry = (fields, record.get("league_status_code"), record.get("league_comment"))
        if status == "scheduled":
            scheduled.append(entry)
        elif status == "postponed":
            postponed.append(entry)
        else:
            unknown.append(entry)
    return scheduled, postponed, unknown


def same_fields(stored, crawled) -> bool:
    return all(getattr(stored, name) == getattr(crawled, name) for name in GAME_FIELDS)


def _local_date(game, local_timezone: tzinfo) -> date:
    return game.start_datetime.astimezone(local_timezone).date()


def _teams(game) -> frozenset:
    return frozenset((game.home_team, game.away_team))


def _closest(game, candidates: list):
    return min(
        candidates,
        key=lambda c: abs((c.start_datetime - game.start_datetime).total_seconds()),
    )


def _pair_single_leftover(stored_left: list, crawled_left: list, pairs: list):
    """When one side has a single game left, pair it with its closest match."""
    if not stored_left or not crawled_left:
        return
    if len(crawled_left) == 1:
        game = crawled_left.pop()
        stored = _closest(game, stored_left)
        stored_left.remove(stored)
        pairs.append((stored, game))
    elif len(stored_left) == 1:
        stored = stored_left.pop()
        game = _closest(stored, crawled_left)
        crawled_left.remove(game)
        pairs.append((stored, game))


def _pair_day(stored: list, crawled: list) -> tuple[list, list, list]:
    """Return (matched pairs, unmatched stored, unmatched crawled) for one day.

    1. Identical games pair first.
    2. Games against the same opponent pair in time order when both sides
       have as many of them; a lone game pairs with the closest one.
    3. If one side then has a single game left, it pairs with the closest
       game on the other side, whatever the opponent: the only game left on
       a day is the same game even if the opponent or field changed.
    """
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

    for teams in {_teams(game) for game in crawled_left}:
        same_stored = sorted(
            (s for s in stored_left if _teams(s) == teams),
            key=lambda g: g.start_datetime,
        )
        same_crawled = sorted(
            (c for c in crawled_left if _teams(c) == teams),
            key=lambda g: g.start_datetime,
        )
        if not same_stored:
            continue
        if len(same_stored) == len(same_crawled):
            matched = list(zip(same_stored, same_crawled))
        else:
            matched = []
            _pair_single_leftover(same_stored, same_crawled, matched)
        for stored_game, crawled_game in matched:
            stored_left.remove(stored_game)
            crawled_left.remove(crawled_game)
            pairs.append((stored_game, crawled_game))

    _pair_single_leftover(stored_left, crawled_left, pairs)
    return pairs, stored_left, crawled_left


def _pair_rescheduled(plan: "SyncPlan", local_timezone: tzinfo) -> None:
    """Move unique same-teams cancel/add pairs on different days to rescheduled."""

    def candidates(game, pool):
        day = _local_date(game, local_timezone)
        return [
            other
            for other in pool
            if _teams(other) == _teams(game)
            and _local_date(other, local_timezone) != day
            and abs((_local_date(other, local_timezone) - day).days)
            <= RESCHEDULE_WINDOW_DAYS
        ]

    for stored in list(plan.to_cancel):
        added = candidates(stored, plan.to_add)
        if len(added) != 1 or len(candidates(added[0], plan.to_cancel)) != 1:
            continue
        plan.to_cancel.remove(stored)
        plan.to_add.remove(added[0])
        plan.rescheduled.append((stored, added[0]))


def plan_schedule_sync(
    stored_games: Sequence,
    crawled_games: Sequence,
    now: datetime,
    local_timezone: tzinfo,
    cancelled_games: Sequence = (),
    postponed_games: Sequence = (),
    held_games: Sequence = (),
) -> SyncPlan:
    """Compare active stored games with crawled games, grouped by local date.

    Games that already started are never added or cancelled, and a change is
    only applied when the old or the new start time is still in the future.
    A crawled game that matches a cancelled stored game (same day and teams,
    or the only game of a day with no active game) is blocked instead of
    added, because the league may cancel a game without updating its site.

    ``postponed_games`` are league games marked postponed: the stored game
    they match (same day and teams, or the only game of a day) is cancelled
    with a postponement notice instead of a plain cancellation.
    ``held_games`` have a league status code we do not know; the stored game
    they match is left alone so a person can decide.
    """
    plan = SyncPlan()
    crawled_by_day = defaultdict(list)
    for game in crawled_games:
        crawled_by_day[_local_date(game, local_timezone)].append(game)
    remaining = list(stored_games)

    def take_match(league_game):
        day = _local_date(league_game, local_timezone)
        same_day = [g for g in remaining if _local_date(g, local_timezone) == day]
        match = next((g for g in same_day if _teams(g) == _teams(league_game)), None)
        if match is None and len(same_day) == 1 and not crawled_by_day.get(day):
            match = same_day[0]
        if match is not None:
            remaining.remove(match)
        return match

    for game in held_games:
        plan.held.append((take_match(game), game))
    for game in postponed_games:
        match = take_match(game)
        if match is not None:
            plan.postponed.append((match, game))

    stored_by_day = defaultdict(list)
    for game in remaining:
        stored_by_day[_local_date(game, local_timezone)].append(game)
    cancelled_by_day = defaultdict(list)
    for game in cancelled_games:
        cancelled_by_day[_local_date(game, local_timezone)].append(game)

    pairs_by_day = {}
    for day in sorted(set(stored_by_day) | set(crawled_by_day)):
        pairs, stored_left, crawled_left = _pair_day(
            stored_by_day.get(day, []), crawled_by_day.get(day, [])
        )
        pairs_by_day[day] = pairs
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

    _pair_rescheduled(plan, local_timezone)

    cancels_by_day = defaultdict(list)
    for game in plan.to_cancel:
        cancels_by_day[_local_date(game, local_timezone)].append(game)
    for day, cancelled in sorted(cancels_by_day.items()):
        remaining = [
            (stored, crawled)
            for stored, crawled in pairs_by_day.get(day, [])
            if crawled.start_datetime >= now
        ]
        if not remaining:
            continue
        for game in cancelled:
            plan.to_cancel.remove(game)
        plan.reduced_days.append(ReducedDay(day, cancelled, remaining))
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
        "賽程有異動，請大家留意⚠️\n"
        f"原本：{old_summary}\n"
        f"改成：{new_summary}\n"
        "\n"
        "已經回覆的人，麻煩確認新的時間地點還能不能出席，不行的話記得更新回覆喔！"
    )


def members_care_about_change(stored, crawled) -> bool:
    return any(
        getattr(stored, name) != getattr(crawled, name)
        for name in GAME_FIELDS
        if name not in MEMBER_SILENT_FIELDS
    )


def postponement_announcement(entries: Sequence[tuple[str, object]]) -> str:
    """One notice for ``(summary, league comment)`` entries of the same day."""
    comments = [comment for _, comment in entries]
    shared = len(set(comments)) == 1
    lines = ["⛈️ 下面的比賽延賽囉，當天不用到場："]
    for summary, comment in entries:
        lines.append(summary if shared or not comment else f"{summary}（{comment}）")
    if shared and comments[0]:
        lines.append(f"聯盟說明：{comments[0]}")
    return "\n".join(lines)


def reschedule_announcement(old_summary: str, new_summary: str) -> str:
    # Draft wording; the final copy is decided with the Owner.
    return (
        "比賽改期囉⚠️\n"
        f"原本：{old_summary}\n"
        f"改成：{new_summary}\n"
        "\n"
        "原本的回覆已經清空，請大家重新回覆喔！"
    )


def reduced_day_announcement(summaries: list, gathering: str | None) -> str:
    # Draft wording; the final copy is decided with the Owner.
    lines = ["比賽有變動，當天改成只打："]
    lines.extend(summaries)
    if gathering:
        lines.append(f"集合時間改成 {gathering}")
    return "\n".join(lines)


def _gathering_time(games, local_timezone: tzinfo) -> datetime:
    first = min(game.start_datetime for game in games)
    return first.astimezone(local_timezone) - GATHERING_LEAD


def apply_plan(
    plan: SyncPlan, now: datetime, actions, local_timezone: tzinfo = TAIPEI
) -> None:
    """Run a sync plan through ``actions``, which owns DB writes and messages.

    Each change is written before it is announced, so a failed or repeated
    run never announces the same change twice.
    """
    announced_days = [
        reduced
        for reduced in plan.reduced_days
        if any(
            game.invitation_time is not None and game.start_datetime >= now
            for game in reduced.cancelled
        )
    ]
    # Their changes are part of the reduced-day notice instead.
    covered_by_day_notice = {
        stored.id for reduced in announced_days for stored, _ in reduced.remaining
    }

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
        if not members_care_about_change(stored, crawled):
            # Only the year or season changed: members still play as planned.
            continue
        if stored.id in covered_by_day_notice:
            continue
        if not actions.broadcast(announcement):
            actions.alarm(f"賽程異動通知發送失敗，請幹部手動通知\n{announcement}")

    for stored, crawled in plan.rescheduled:
        announcement = reschedule_announcement(
            actions.summary(stored), actions.summary(crawled)
        )
        cleared = actions.reschedule_game(stored.id, crawled)
        actions.manage(
            f"賽程更新 -- 比賽改期，已清空 {cleared} 筆出席回覆\n{announcement}"
        )
        if stored.invitation_time is None:
            continue
        if not actions.broadcast(announcement):
            actions.alarm(f"改期通知發送失敗，請幹部手動通知\n{announcement}")

    for reduced in plan.reduced_days:
        for game in reduced.cancelled:
            actions.cancel_game(game.id, now)
        remaining = sorted(
            (crawled for _, crawled in reduced.remaining),
            key=lambda game: game.start_datetime,
        )
        old_gathering = _gathering_time(
            [stored for stored, _ in reduced.remaining] + reduced.cancelled,
            local_timezone,
        )
        new_gathering = _gathering_time(remaining, local_timezone)
        notice = reduced_day_announcement(
            [actions.summary(game) for game in remaining],
            (
                new_gathering.strftime("%H:%M")
                if new_gathering != old_gathering
                else None
            ),
        )
        cancelled_text = "\n".join(actions.summary(g) for g in reduced.cancelled)
        actions.manage(
            f"賽程更新 -- 當天少了 {len(reduced.cancelled)} 場，已取消\n"
            f"{cancelled_text}\n隊員通知：\n{notice}"
        )
        if reduced not in announced_days:
            continue
        if actions.broadcast(notice):
            for game in reduced.cancelled:
                actions.mark_cancellation_announced(game.id, now)
        else:
            actions.alarm(f"當天變化通知發送失敗，之後會改發一般取消通知\n{notice}")

    for game in plan.to_add:
        actions.add_game(game)
        actions.log(f"賽程更新 -- 已成功添加新比賽\n{actions.summary(game)}")

    for game in plan.to_cancel:
        actions.cancel_game(game.id, now)
        actions.log(f"賽程更新 -- 已成功取消這場比賽\n{actions.summary(game)}")

    postponed_by_day = defaultdict(list)
    for stored, league_game in plan.postponed:
        postponed_by_day[_local_date(stored, local_timezone)].append(
            (stored, league_game)
        )
    for day in sorted(postponed_by_day):
        games = sorted(postponed_by_day[day], key=lambda pair: pair[0].start_datetime)
        entries = [
            (actions.summary(stored), getattr(league_game, "league_comment", None))
            for stored, league_game in games
        ]
        for stored, _ in games:
            actions.cancel_game(stored.id, now)
        actions.manage(
            f"賽程更新 -- 官網標示延賽，已取消 {len(games)} 場比賽\n"
            f"{postponement_announcement(entries)}"
        )
        announced = [
            (stored, entry)
            for (stored, _), entry in zip(games, entries)
            if stored.invitation_time is not None and stored.start_datetime >= now
        ]
        if not announced:
            continue
        notice = postponement_announcement([entry for _, entry in announced])
        if actions.broadcast(notice):
            # The cancellation trigger skips announced games, so members do
            # not also get the generic cancellation notice.
            for stored, _ in announced:
                actions.mark_cancellation_announced(stored.id, now)
        else:
            actions.alarm(f"延賽通知發送失敗，之後會改發一般取消通知\n{notice}")

    for stored, league_game in plan.held:
        target = actions.summary(stored) if stored else actions.summary(league_game)
        actions.alarm(
            "賽程更新 -- 官網出現未知的比賽狀態"
            f"「{getattr(league_game, 'league_status_code', None)}」，這場暫不更動\n"
            f"{target}\n請確認官網並更新爬蟲的狀態代碼清單。"
        )

    for cancelled, crawled in plan.blocked:
        actions.manage(
            "賽程更新 -- 官網仍列出一場已取消的比賽，未重新加入\n"
            f"已取消：{actions.summary(cancelled)}\n"
            f"官網：{actions.summary(crawled)}\n"
            "若比賽確實取消可忽略；若照常進行，請到 Web Portal 比賽頁按「恢復比賽」。"
        )
