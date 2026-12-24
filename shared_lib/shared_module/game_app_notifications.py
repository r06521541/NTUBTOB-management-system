"""App notifications for league games (invitation, reminder, changes).

LINE keeps its own messages; these are the App versions of the same moments,
stored through ``SystemNotificationRepository.publish`` so a retried run never
sends the same notification twice (one per type, game and title) and the push
drain job delivers them. Callers treat a failure here as an alarm, never as a
reason to skip or repeat the LINE message.
"""

from __future__ import annotations

from dataclasses import dataclass
from datetime import datetime, timedelta, tzinfo
from typing import Iterable, Optional, Sequence

WEEKDAYS = "一二三四五六日"
# 能到、晚到、早走、未定 still expect to come; 不到 (2) does not.
COMING_REPLIES = frozenset({1, 3, 4, 5})
INVITATION_TYPE = "attendance_reminder"
REMINDER_TYPE = "game_reminder"
CHANGE_TYPE = "game_change"


@dataclass(frozen=True)
class GameFacts:
    game_id: int
    start: datetime
    duration_minutes: int
    location: str
    opponent: str
    is_home: Optional[bool]
    offseason: bool = False

    @classmethod
    def of(cls, game) -> "GameFacts":
        """From a ``shared_module.models.games.Game``."""
        return cls(
            game_id=game.id,
            start=game.start_datetime,
            duration_minutes=game.duration or 0,
            location=game.location or "球場未定",
            opponent=game.get_opponent() or "對手未定",
            is_home=game.get_is_home_team(),
            offseason=game.season == 3,
        )


def date_label(moment: datetime, local_timezone: tzinfo) -> str:
    local = moment.astimezone(local_timezone)
    return f"{local.month}/{local.day}（{WEEKDAYS[local.weekday()]}）"


def clock(moment: datetime, local_timezone: tzinfo) -> str:
    return moment.astimezone(local_timezone).strftime("%H:%M")


def span(game: GameFacts, local_timezone: tzinfo) -> str:
    end = game.start + timedelta(minutes=game.duration_minutes)
    return f"{clock(game.start, local_timezone)}–{clock(end, local_timezone)}"


def side(game: GameFacts) -> str:
    """The league's guest bats first, so the home team fields first."""
    if game.is_home is None:
        return ""
    return "先守（三壘側）" if game.is_home else "先攻（一壘側）"


def _game_name(game: GameFacts, local_timezone: tzinfo) -> str:
    return f"{date_label(game.start, local_timezone)}vs {game.opponent}"


def invitation(game: GameFacts, local_timezone: tzinfo) -> tuple[str, str]:
    detail = f"{span(game, local_timezone)} @{game.location}"
    if side(game):
        detail += f"・{side(game)}"
    return (
        f"比賽邀請：{_game_name(game, local_timezone)}",
        f"{detail}。能不能來都點進來回覆一下，方便幹部安排🙏",
    )


def reminder(games: Sequence[GameFacts], local_timezone: tzinfo) -> tuple[str, str]:
    """One notice for the games of the same day, first game first."""
    games = sorted(games, key=lambda game: game.start)
    first = games[0]
    gathering = first.start - timedelta(hours=1)
    lines = [f"{clock(gathering, local_timezone)} 集合。"]
    for game in games:
        line = f"{'🥎' if game.offseason else '⚾'} {span(game, local_timezone)} vs {game.opponent}"
        if side(game):
            line += f"・{side(game)}"
        lines.append(line)
    if any(game.offseason for game in games):
        lines.append("季後賽身分證要記得帶！")
    return (
        f"明天有比賽⚾ {date_label(first.start, local_timezone)}@{first.location}",
        "\n".join(lines),
    )


def cancellation(game: GameFacts, local_timezone: tzinfo) -> tuple[str, str]:
    return (
        f"比賽取消：{_game_name(game, local_timezone)}",
        f"原訂 {clock(game.start, local_timezone)} @{game.location}，"
        "當天不用到場。有疑問請問幹部。",
    )


def postponement(
    game: GameFacts, comment: Optional[str], local_timezone: tzinfo
) -> tuple[str, str]:
    body = "當天不用到場。"
    if comment:
        body += f"聯盟說明：{comment}"
    return f"延賽：{_game_name(game, local_timezone)}", body


def change(
    stored: GameFacts, crawled: GameFacts, local_timezone: tzinfo
) -> tuple[str, str]:
    details = []
    if (stored.start, stored.duration_minutes) != (
        crawled.start,
        crawled.duration_minutes,
    ):
        details.append(
            f"{span(stored, local_timezone)} → {span(crawled, local_timezone)}"
        )
    if stored.location != crawled.location:
        details.append(f"{stored.location} → {crawled.location}")
    if stored.opponent != crawled.opponent:
        details.append(f"對手 {stored.opponent} → {crawled.opponent}")
    return (
        f"賽程異動：{_game_name(stored, local_timezone)}",
        "，".join(details or ["比賽資訊有調整"])
        + "。已回覆的人請確認還能不能來，不行記得改回覆。",
    )


def reschedule(
    stored: GameFacts, crawled: GameFacts, local_timezone: tzinfo
) -> tuple[str, str]:
    return (
        f"比賽改期：vs {stored.opponent} 改到 {date_label(crawled.start, local_timezone)}",
        f"{span(crawled, local_timezone)} @{crawled.location}。"
        "原本的回覆已清空，麻煩重新回覆。",
    )


class GameAppNotifier:
    """Publishes one App notification for a game to its team players."""

    def __init__(self, repository, local_timezone: tzinfo, clock_now):
        self.repository = repository
        self.local_timezone = local_timezone
        self.clock_now = clock_now

    def _publish(
        self,
        notification_type: str,
        game_id: int,
        text: tuple[str, str],
        recipients: Iterable[int],
    ) -> Optional[int]:
        recipients = tuple(sorted(set(recipients)))
        if not recipients:
            return None
        title, body = text
        return self.repository.publish(
            notification_type=notification_type,
            title=title,
            body=body,
            game_id=game_id,
            recipient_ids=recipients,
            now=self.clock_now(),
        )

    def _players(self, game_id: int) -> dict:
        rosters = self.repository.rosters_for_games((game_id,))
        return dict(rosters[0].replies) if rosters else {}

    def invitation(self, game: GameFacts) -> Optional[int]:
        return self._publish(
            INVITATION_TYPE,
            game.game_id,
            invitation(game, self.local_timezone),
            self._players(game.game_id),
        )

    def reminder(self, games: Sequence[GameFacts]) -> Optional[int]:
        if not games:
            return None
        rosters = self.repository.rosters_for_games(
            tuple(game.game_id for game in games)
        )
        coming = {
            person_id
            for roster in rosters
            for person_id, reply in roster.replies.items()
            if reply in COMING_REPLIES
        }
        first = min(games, key=lambda game: game.start)
        return self._publish(
            REMINDER_TYPE,
            first.game_id,
            reminder(games, self.local_timezone),
            coming,
        )

    def cancellation(self, game: GameFacts) -> Optional[int]:
        return self._publish(
            CHANGE_TYPE,
            game.game_id,
            cancellation(game, self.local_timezone),
            self._players(game.game_id),
        )

    def postponement(self, game: GameFacts, comment: Optional[str]) -> Optional[int]:
        return self._publish(
            CHANGE_TYPE,
            game.game_id,
            postponement(game, comment, self.local_timezone),
            self._players(game.game_id),
        )

    def change(self, stored: GameFacts, crawled: GameFacts) -> Optional[int]:
        return self._publish(
            CHANGE_TYPE,
            stored.game_id,
            change(stored, crawled, self.local_timezone),
            self._players(stored.game_id),
        )

    def reschedule(self, stored: GameFacts, crawled: GameFacts) -> Optional[int]:
        return self._publish(
            CHANGE_TYPE,
            stored.game_id,
            reschedule(stored, crawled, self.local_timezone),
            self._players(stored.game_id),
        )
