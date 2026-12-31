from collections import defaultdict
from dataclasses import dataclass, field
from datetime import date, datetime, timedelta, timezone, tzinfo
from typing import Optional, Sequence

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
    # Hand-added league games that the league site now lists; from here on
    # they are ordinary league games (see to_update for any difference).
    adopted: list = field(default_factory=list)
    # (day, stored games, league games) against one opponent whose numbers do
    # not match because of a hand-added game; none of them is changed.
    unclear_days: list = field(default_factory=list)
    # (hand-added game, new league game) pairs on different days that may be
    # the same game; the league game is added and a person decides.
    possible_duplicates: list = field(default_factory=list)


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


def _split_manual_games(
    plan: "SyncPlan",
    stored: list,
    league: list,
    kinds: dict,
    local_timezone: tzinfo,
) -> tuple[list, list, list]:
    """Take hand-added games out of the comparison with the league.

    Returns (stored games to compare, hand-added games to leave alone, league
    games to skip). ``kinds`` maps ids of games the league has not listed to
    "friendly" or "league_extra". Only a league_extra can be adopted, and only
    by a league game on the same day between the same teams that no ordinary
    stored game accounts for.
    """
    compare = [game for game in stored if game.id not in kinds]
    untouched = [game for game in stored if kinds.get(game.id) == "friendly"]
    skipped = []

    def key(game):
        return _local_date(game, local_timezone), _teams(game)

    extras = defaultdict(list)
    for game in stored:
        if kinds.get(game.id) == "league_extra":
            extras[key(game)].append(game)
    for group in sorted(extras, key=lambda k: (k[0], sorted(k[1]))):
        added = extras[group]
        ordinary = [game for game in compare if key(game) == group]
        listed = [game for game in league if key(game) == group]
        for game in list(ordinary):
            same = next((c for c in listed if same_fields(game, c)), None)
            if same is not None:
                ordinary.remove(game)
                listed.remove(same)
        if not listed:
            # The site does not list it yet.
            untouched.extend(added)
        elif len(listed) == len(ordinary) + len(added):
            plan.adopted.extend(added)
            compare.extend(added)
        else:
            plan.unclear_days.append((group[0], ordinary + added, listed))
            untouched.extend(ordinary + added)
            for game in ordinary:
                compare.remove(game)
            skipped.extend(listed)
    return compare, untouched, skipped


def _without(games: Sequence, removed: list) -> list:
    """Drop exactly these objects; equal-looking games may both exist."""
    return [game for game in games if not any(game is other for other in removed)]


def plan_schedule_sync(
    stored_games: Sequence,
    crawled_games: Sequence,
    now: datetime,
    local_timezone: tzinfo,
    cancelled_games: Sequence = (),
    postponed_games: Sequence = (),
    held_games: Sequence = (),
    manual_kinds: Optional[dict] = None,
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

    ``manual_kinds`` maps the ids of hand-added games the league has not
    listed to their kind. They are never cancelled, changed or matched to
    another opponent's game; see ``_split_manual_games`` for adoption.
    """
    plan = SyncPlan()
    manual_kinds = manual_kinds or {}
    stored_games, untouched, skipped = _split_manual_games(
        plan,
        list(stored_games),
        [*crawled_games, *postponed_games, *held_games],
        manual_kinds,
        local_timezone,
    )
    crawled_games = _without(crawled_games, skipped)
    postponed_games = _without(postponed_games, skipped)
    held_games = _without(held_games, skipped)
    cancelled_games = [
        game for game in cancelled_games if manual_kinds.get(game.id) != "friendly"
    ]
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
        cancelled_league = [g for g in cancelled if g.id not in manual_kinds]
        only_game = (
            len(cancelled_league) == 1
            and not stored_by_day.get(day)
            and len(crawled_by_day.get(day, [])) == 1
        )
        for game in crawled_left:
            if game.start_datetime < now:
                continue
            match = next((c for c in cancelled if _teams(c) == _teams(game)), None)
            if match is None and only_game:
                match = cancelled_league[0]
            if match is None:
                plan.to_add.append(game)
            else:
                plan.blocked.append((match, game))

    _pair_rescheduled(plan, local_timezone)

    for game in untouched:
        if manual_kinds.get(game.id) == "league_extra" and game.start_datetime >= now:
            day = _local_date(game, local_timezone)
            plan.possible_duplicates.extend(
                (game, added)
                for added in plan.to_add
                if _teams(added) == _teams(game)
                and 0
                < abs((_local_date(added, local_timezone) - day).days)
                <= RESCHEDULE_WINDOW_DAYS
            )
        # Still played, so a notice about what is left that day lists it.
        pairs_by_day.setdefault(_local_date(game, local_timezone), []).append(
            (game, game)
        )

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


def member_change_items(stored, crawled) -> list[str]:
    """What members care about: time (incl. length), field and opponent.

    Year, season and a home/away swap against the same opponent do not
    change when or where they play, so they are not listed.
    """
    items = []
    if (
        stored.start_datetime != crawled.start_datetime
        or stored.duration != crawled.duration
    ):
        items.append("時間")
    if stored.location != crawled.location:
        items.append("場地")
    if _teams(stored) != _teams(crawled):
        items.append("對手")
    return items


def members_care_about_change(stored, crawled) -> bool:
    return bool(member_change_items(stored, crawled))


def change_announcement(old_summary: str, new_summary: str) -> str:
    return (
        "賽程有異動，請大家留意⚠️\n"
        f"原本：{old_summary}\n"
        f"改成：{new_summary}\n"
        "\n"
        "已經回覆的人，麻煩確認新的時間地點還能不能出席，不行的話記得更新回覆喔！"
    )


def reschedule_announcement(old_summary: str, new_summary: str) -> str:
    return (
        "賽程有異動，請大家留意⚠️\n"
        f"原本：{old_summary}\n"
        f"改成：{new_summary}\n"
        "\n"
        "因為改了日期，原本的回覆都清空了，麻煩大家重新回覆喔！"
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


def reduced_day_announcement(
    day_label: str, lines: list, gathering: str, gathering_changed: bool
) -> str:
    count = "這一場" if len(lines) == 1 else f"這 {len(lines)} 場"
    closing = (
        f"集合時間改成 {gathering}，請大家留意喔！"
        if gathering_changed
        else f"集合時間一樣是 {gathering} 喔！"
    )
    return "\n".join([f"{day_label}的比賽有變動⚠️ 當天只剩{count}：", *lines, closing])


def _clock(moment: datetime, local_timezone: tzinfo) -> str:
    return moment.astimezone(local_timezone).strftime("%H:%M")


def _time_range(game, local_timezone: tzinfo) -> str:
    end = game.start_datetime + timedelta(minutes=game.duration)
    return (
        f"{_clock(game.start_datetime, local_timezone)}–{_clock(end, local_timezone)}"
    )


def _gathering_time(games, local_timezone: tzinfo) -> datetime:
    first = min(game.start_datetime for game in games)
    return first.astimezone(local_timezone) - GATHERING_LEAD


def _officer_game(game, actions, local_timezone: tzinfo) -> str:
    """``12/25（五）11:00 vs 輔大`` for officer messages."""
    return (
        f"{actions.date_label(game)}{_clock(game.start_datetime, local_timezone)}"
        f" vs {actions.opponent(game)}"
    )


def officer_change_message(
    stored, crawled, actions, local_timezone: tzinfo, notified: bool
) -> str:
    items = member_change_items(stored, crawled)
    details = []
    if "時間" in items:
        if stored.duration != crawled.duration:
            details.append(
                f"{_time_range(stored, local_timezone)} → "
                f"{_time_range(crawled, local_timezone)}"
            )
        else:
            details.append(
                f"{_clock(stored.start_datetime, local_timezone)} → "
                f"{_clock(crawled.start_datetime, local_timezone)}"
            )
    if "場地" in items:
        details.append(f"{stored.location} → {crawled.location}")
    if "對手" in items:
        details.append(f"{actions.opponent(stored)} → {actions.opponent(crawled)}")
    tail = "出席回覆已保留，已通知隊員確認。" if notified else "出席回覆已保留。"
    return (
        f"【賽程異動】{actions.date_label(stored)}比賽{''.join(items)}異動："
        f"vs {actions.opponent(stored)} {'，'.join(details)}。{tail}"
    )


def apply_plan(
    plan: SyncPlan, now: datetime, actions, local_timezone: tzinfo = TAIPEI
) -> None:
    """Run a sync plan through ``actions``, which owns DB writes and messages.

    Each change is written before it is announced, so a failed or repeated
    run never announces the same change twice. Officers hear about a change
    before members do.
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

    # Adopted first: after a crash in between, the next run updates the game.
    for game in plan.adopted:
        actions.adopt_game(game.id, now)
        actions.manage(
            f"【賽程合併】手動新增的 {_officer_game(game, actions, local_timezone)}"
            " 已出現在聯盟賽程上，之後會跟著聯盟更新。大家的回覆都保留。"
        )

    for stored, crawled in plan.to_update:
        actions.update_game(stored.id, crawled)
        if not members_care_about_change(stored, crawled):
            # Only the year, season or home/away side changed.
            changed = "、".join(describe_change(stored, crawled))
            actions.log(
                f"賽程更新 -- {_officer_game(stored, actions, local_timezone)}"
                f" 只改了{changed}，不通知隊員"
            )
            continue
        invited = stored.invitation_time is not None
        notify_members = invited and stored.id not in covered_by_day_notice
        actions.manage(
            officer_change_message(
                stored, crawled, actions, local_timezone, notified=invited
            )
        )
        if invited:
            # The App has no day notice, so every invited change gets one.
            actions.app_notify("change", stored, crawled)
        if not notify_members:
            # Not invited yet: the later invitation carries the new details.
            continue
        announcement = change_announcement(
            actions.summary(stored), actions.summary(crawled)
        )
        if not actions.broadcast(announcement):
            actions.alarm(
                "【請手動通知】賽程異動的 LINE 沒發出去，請把下面這段轉給隊員：\n"
                f"{announcement}"
            )

    for stored, crawled in plan.rescheduled:
        actions.reschedule_game(stored.id, crawled)
        invited = stored.invitation_time is not None
        actions.manage(
            f"【賽程異動】{actions.date_label(stored)}比賽日期異動："
            f"vs {actions.opponent(stored)} 改到 {actions.date_label(crawled)}"
            f"{_clock(crawled.start_datetime, local_timezone)}。原本的回覆已清空"
            + ("，已通知隊員重新回覆。" if invited else "。")
        )
        if not invited:
            continue
        actions.app_notify("reschedule", stored, crawled)
        announcement = reschedule_announcement(
            actions.summary(stored), actions.summary(crawled)
        )
        if not actions.broadcast(announcement):
            actions.alarm(
                "【請手動通知】賽程異動的 LINE 沒發出去，請把下面這段轉給隊員：\n"
                f"{announcement}"
            )

    for reduced in plan.reduced_days:
        for game in reduced.cancelled:
            actions.cancel_game(game.id, now)
            actions.manage(league_removed_message(game, actions, local_timezone))
        remaining = sorted(reduced.remaining, key=lambda pair: pair[1].start_datetime)
        lines = []
        for stored, crawled in remaining:
            clock = _clock(crawled.start_datetime, local_timezone)
            if crawled.start_datetime != stored.start_datetime:
                clock += f"（原本 {_clock(stored.start_datetime, local_timezone)}）"
            lines.append(f"{clock} vs {actions.opponent(crawled)} @{crawled.location}")
        old_gathering = _gathering_time(
            [stored for stored, _ in reduced.remaining] + reduced.cancelled,
            local_timezone,
        )
        new_gathering = _gathering_time(
            [crawled for _, crawled in remaining], local_timezone
        )
        notice = reduced_day_announcement(
            actions.date_label(reduced.cancelled[0]),
            lines,
            new_gathering.strftime("%H:%M"),
            new_gathering != old_gathering,
        )
        if reduced not in announced_days:
            continue
        for game in reduced.cancelled:
            if game.invitation_time is not None and game.start_datetime >= now:
                actions.app_notify("cancellation", game)
        if actions.broadcast(notice):
            for game in reduced.cancelled:
                actions.mark_cancellation_announced(game.id, now)
        else:
            actions.alarm(
                "【比賽變動通知失敗】當天變化的 LINE 沒發出去，"
                f"系統之後會改發一般取消通知：\n{notice}"
            )

    for game in plan.to_add:
        actions.add_game(game)
        actions.log(f"賽程更新 -- 已成功添加新比賽\n{actions.summary(game)}")

    for game in plan.to_cancel:
        actions.cancel_game(game.id, now)
        actions.manage(league_removed_message(game, actions, local_timezone))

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
        announced = [
            (stored, entry)
            for (stored, _), entry in zip(games, entries)
            if stored.invitation_time is not None and stored.start_datetime >= now
        ]
        actions.manage(
            officer_postponement_message(
                [stored for stored, _ in games],
                [comment for _, comment in entries],
                actions,
                local_timezone,
                notified=bool(announced),
            )
        )
        if not announced:
            continue
        for stored, (_, comment) in announced:
            actions.app_notify("postponement", stored, comment)
        notice = postponement_announcement([entry for _, entry in announced])
        if actions.broadcast(notice):
            # The cancellation trigger skips announced games, so members do
            # not also get the generic cancellation notice.
            for stored, _ in announced:
                actions.mark_cancellation_announced(stored.id, now)
        else:
            actions.alarm(
                "【延賽通知失敗】延賽的 LINE 沒發出去，系統之後會改發一般取消通知：\n"
                f"{notice}"
            )

    for stored, league_game in plan.held:
        target = stored if stored else league_game
        actions.alarm(
            "【系統警示】聯盟賽程出現新的狀態"
            f"「{getattr(league_game, 'league_status_code', None)}」："
            f"{_officer_game(target, actions, local_timezone)}。"
            "這場先不更動，請確認官網並更新爬蟲的狀態清單。"
        )

    for day, stored_games, league_games in plan.unclear_days:
        ours = "、".join(_clock(g.start_datetime, local_timezone) for g in stored_games)
        site = "、".join(_clock(g.start_datetime, local_timezone) for g in league_games)
        actions.manage(
            f"【請確認】{day.month}/{day.day} vs {actions.opponent(stored_games[0])}"
            f" 的比賽對不起來：系統有 {ours}，聯盟賽程還有 {site}。"
            "這幾場先不更動，請到 Portal 取消多出來的比賽。"
        )

    for manual, added in plan.possible_duplicates:
        actions.manage(
            f"【請確認】聯盟賽程新增了 {_officer_game(added, actions, local_timezone)}，"
            f"手動新增的 {_officer_game(manual, actions, local_timezone)} 也還在。"
            "如果是同一場，請到 Portal 取消手動新增的那場。"
        )

    for cancelled, crawled in plan.blocked:
        actions.manage(
            f"【請確認】{_officer_game(cancelled, actions, local_timezone)}"
            " 在系統裡已取消，但聯盟賽程上還有。"
            "確實取消就不用處理；照常比賽請到比賽頁按「恢復比賽」。"
        )


def league_removed_message(game, actions, local_timezone: tzinfo) -> str:
    return (
        f"【比賽取消】聯盟移除了 {_officer_game(game, actions, local_timezone)}。"
        "已發過邀請的話，會自動通知隊員。"
    )


def officer_postponement_message(
    games: list, comments: list, actions, local_timezone: tzinfo, notified: bool
) -> str:
    shared = len(set(comments)) == 1
    parts = []
    for game, comment in zip(games, comments):
        part = (
            f"{_clock(game.start_datetime, local_timezone)}"
            f" vs {actions.opponent(game)}"
        )
        if comment and not shared:
            part += f"（{comment}）"
        parts.append(part)
    text = f"【延賽】{actions.date_label(games[0])}{'、'.join(parts)}"
    if shared and comments[0]:
        text += f"（{comments[0]}）"
    return text + ("，已通知隊員。" if notified else "。")
