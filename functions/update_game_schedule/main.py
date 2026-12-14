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
from sqlalchemy import delete, select, update
from sqlalchemy.orm import Session

import envs

discord_notify_helper = DiscordNotifyHelper()


def notify_successful_log(message: str):
    discord_notify_helper.notify_successful_log(message)


def notify_alarm_log(message: str):
    discord_notify_helper.notify_alarm_log(message)


def notify_management_message(message: str):
    discord_notify_helper.notify_management_message(message)


class SyncActions:
    def summary(self, game: Game) -> str:
        return game.generate_short_summary_for_team()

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
    crawled = game_crawl(team_name, today_begin, end_time)
    if crawled is None:
        notify_alarm_log("賽程更新失敗 -- 爬蟲撈不到比賽")
        return ""
    games_before_update = Game.search_between(today_begin, end_time)
    if games_before_update is None:
        notify_alarm_log("賽程更新失敗 -- 搜不到資料表中的比賽")
        return ""

    scheduled, postponed, held = crawled
    plan = plan_schedule_sync(
        games_before_update,
        scheduled,
        now,
        settings.local_timezone,
        cancelled_games=cancelled_games_between(today_begin, end_time),
        postponed_games=postponed,
        held_games=held,
    )

    apply_plan(plan, now, SyncActions(), settings.local_timezone)

    notify_successful_log("賽程更新 -- 已成功完成此次games資料表的更新")
    return ""


def game_crawl(team_name: str, start_time: datetime, end_time: datetime):
    """Return (scheduled, postponed, unknown-status) Game lists, or None."""
    games_crawler_client = CrawlerClient(envs.game_crawl_api)
    games = games_crawler_client.get_games()
    if games is None:
        return None
    try:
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
    except Exception as e:
        notify_alarm_log(repr(e))

    return None
