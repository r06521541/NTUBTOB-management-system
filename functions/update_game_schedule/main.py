from datetime import datetime, timedelta, timezone

import functions_framework
import shared_module.settings as settings
from game_filter import filter_games
from schedule_sync import (
    GAME_FIELDS,
    apply_plan,
    plan_schedule_sync,
    split_league_status,
)
from shared_module.games_crawler_client import CrawlerClient
from shared_module.models.db import engine
from shared_module.models.game_attendance_replies import GameAttendanceReply
from shared_module.models.games import Game
from shared_module.notify.discord_notify import DiscordNotifyHelper
from shared_module.portal_data.manual_games import adopt_game, unadopted_game_kinds
from sqlalchemy import delete, select, update
from sqlalchemy.orm import Session

import envs

discord_notify_helper = DiscordNotifyHelper()

SYNC_FAILED_LEAGUE = "【系統警示】賽程同步失敗：讀不到聯盟賽程，這次沒有更新任何比賽。"

SYNC_FAILED_MANUAL = (
    "【系統警示】賽程同步失敗：讀不到手動新增的比賽，這次沒有更新任何比賽。"
)


def notify_successful_log(message: str):
    discord_notify_helper.notify_successful_log(message)


def notify_alarm_log(message: str):
    discord_notify_helper.notify_alarm_log(message)


def notify_management_message(message: str):
    discord_notify_helper.notify_management_message(message)


class SyncActions:
    def summary(self, game: Game) -> str:
        return game.generate_short_summary_for_team()

    def date_label(self, game: Game) -> str:
        return game.get_formatted_date()

    def opponent(self, game: Game) -> str:
        return game.get_opponent()

    def update_game(self, game_id: int, crawled: Game):
        values = {name: getattr(crawled, name) for name in GAME_FIELDS}
        with Session(engine) as session:
            session.execute(update(Game).where(Game.id == game_id).values(**values))
            session.commit()

    def reschedule_game(self, game_id: int, crawled: Game) -> int:
        """Move the game and clear its replies in one transaction."""
        values = {name: getattr(crawled, name) for name in GAME_FIELDS}
        with Session(engine) as session, session.begin():
            session.execute(update(Game).where(Game.id == game_id).values(**values))
            result = session.execute(
                delete(GameAttendanceReply).where(
                    GameAttendanceReply.game_id == game_id
                )
            )
            return result.rowcount

    def adopt_game(self, game_id: int, now: datetime):
        adopt_game(engine, game_id, now)

    def add_game(self, game: Game):
        Game.add_game(game)

    def cancel_game(self, game_id: int, now: datetime):
        Game.update_cancellation_time(game_id, now)

    def mark_cancellation_announced(self, game_id: int, now: datetime):
        Game.update_cancellation_announcement_time(game_id, now)

    def broadcast(self, message: str) -> bool:
        import shared_module.line_messaging_api as line_messaging_api
        from linebot.v3.messaging import TextMessage

        return line_messaging_api.broadcast([TextMessage(text=message)])

    def app_notify(self, kind: str, game: Game, *extra) -> None:
        """Tell App users too; a failure only alarms, LINE is unaffected."""
        from shared_module.game_app_notifications import GameAppNotifier, GameFacts
        from shared_module.portal_data.system_notifications import (
            SystemNotificationRepository,
        )

        try:
            notifier = GameAppNotifier(
                SystemNotificationRepository(engine),
                settings.local_timezone,
                lambda: datetime.now(timezone.utc),
            )
            args = [GameFacts.of(game)]
            if kind in {"change", "reschedule"}:
                args.append(GameFacts.of(extra[0]))
            elif kind == "postponement":
                args.append(extra[0])
            getattr(notifier, kind)(*args)
        except Exception as error:
            notify_alarm_log(
                f"【系統警示】App 賽程通知建立失敗（{kind}）：LINE 照常處理，"
                f"只有 App 使用者沒收到。\n{type(error).__name__}"
            )

    log = staticmethod(notify_successful_log)
    alarm = staticmethod(notify_alarm_log)
    manage = staticmethod(notify_management_message)


def cancelled_games_between(start_time: datetime, end_time: datetime) -> list[Game]:
    with Session(engine) as session:
        return list(
            session.scalars(
                select(Game).where(
                    Game.start_datetime.between(start_time, end_time),
                    Game.cancellation_time.is_not(None),
                )
            )
        )


@functions_framework.http
def main(request):
    team_name = settings.current_team
    now = datetime.now(timezone.utc)
    # Compare whole local days so a moved game is still paired with the
    # stored row after its original start time has passed.
    today_begin = now.astimezone(settings.local_timezone).replace(
        hour=0, minute=0, second=0, microsecond=0
    )
    end_time = now + timedelta(days=30)
    try:
        crawled = game_crawl(team_name, today_begin, end_time)
    except Exception as error:
        notify_alarm_log(f"{SYNC_FAILED_LEAGUE}\n聯盟賽程格式無法解析：{error!r}")
        return ""
    if crawled is None:
        notify_alarm_log(f"{SYNC_FAILED_LEAGUE}\n爬蟲沒有回傳比賽")
        return ""
    games_before_update = Game.search_between(today_begin, end_time)
    if games_before_update is None:
        notify_alarm_log(
            "【系統警示】賽程同步失敗：讀不到系統裡的比賽，這次沒有更新任何比賽。"
        )
        return ""

    cancelled_games = cancelled_games_between(today_begin, end_time)
    # Read after the games: a game added in between is then simply not here
    # yet, instead of looking like one the league removed.
    try:
        manual_kinds = unadopted_game_kinds(engine)
    except Exception as error:
        notify_alarm_log(f"{SYNC_FAILED_MANUAL}\n{type(error).__name__}")
        return ""

    scheduled, postponed, held = crawled
    plan = plan_schedule_sync(
        games_before_update,
        scheduled,
        now,
        settings.local_timezone,
        cancelled_games=cancelled_games,
        postponed_games=postponed,
        held_games=held,
        manual_kinds=manual_kinds,
    )

    apply_plan(plan, now, SyncActions(), settings.local_timezone)

    notify_successful_log("賽程更新 -- 已成功完成此次games資料表的更新")
    return ""


def game_crawl(team_name: str, start_time: datetime, end_time: datetime):
    """Return (scheduled, postponed, unknown-status) Game lists, or None.

    Raises when the crawler returns records that cannot be read.
    """
    games_crawler_client = CrawlerClient(envs.game_crawl_api)
    games = games_crawler_client.get_games()
    if games is None:
        return None
    groups = []
    for entries in split_league_status(games):
        group = []
        for fields, status_code, comment in entries:
            game = Game.from_dict(fields)
            # Plain attributes for messages; they are not mapped columns.
            game.league_status_code = status_code
            game.league_comment = comment
            group.append(game)
        groups.append(filter_games(group, team_name, start_time, end_time))
    return tuple(groups)
