import logging
from datetime import datetime, timedelta

import attendance_nudges
import message_templates
import shared_module.attendance_analyzer as attendance_analyzer
import shared_module.message_templates.linebot_game_message as linebot_game_message
from cancelled_games import announceable_game_fields, drop_cancelled_games
from flask import Flask, abort, jsonify
from health import create_health_blueprint
from manual_games import add_manual_games, without_replaced_games
from shared_module.announcement.linebot import LineBotAnnouncementHelper
from shared_module.attendance_reply import officer_game_label
from shared_module.games_crawler_client import CrawlerClient
from shared_module.message_templates.general_message import reply_text_mapping
from shared_module.message_templates.line_notify_message import (
    generate_error_message,
    generate_schedule_message_for_team,
)
from shared_module.models.games import Game
from shared_module.notify.discord_notify import DiscordNotifyHelper
from shared_module.portal_data.runtime import is_rollout_freeze_enabled
from shared_module.settings import local_timezone

from envs import attendance_nudges_minimum_players, game_crawl_api

# 設置日誌記錄器
logging.basicConfig(level=logging.INFO)

app = Flask(__name__)
app.register_blueprint(create_health_blueprint())

discord_notify_helper = DiscordNotifyHelper()


def notify_successful_log(message: str):
    discord_notify_helper.notify_successful_log(message)


def notify_alarm_log(message: str):
    discord_notify_helper.notify_alarm_log(message)


def notify_management_message(message: str):
    discord_notify_helper.notify_management_message(message)


linebot_announcement_helper = None


def get_linebot_announcement_helper():
    global linebot_announcement_helper
    if linebot_announcement_helper is None:
        linebot_announcement_helper = LineBotAnnouncementHelper()
    return linebot_announcement_helper


def announce(message: str):
    get_linebot_announcement_helper().announce(message)


def cancelled_games() -> list[Game]:
    now = datetime.now(local_timezone)
    start = now - timedelta(days=1)
    end = now + timedelta(days=40)
    return [
        game
        for invited in (False, True)
        for announced in (False, True)
        for game in Game.search_games(
            start,
            end,
            has_invited=invited,
            has_cancelled=True,
            has_cancellation_announced=announced,
        )
    ]


def with_manual_games(crawled: list[Game]) -> list[Game]:
    """This week's games: the league's list plus what officers added."""
    from shared_module.models.db import engine
    from shared_module.portal_data.manual_games import unadopted_game_kinds

    now = datetime.now(local_timezone)
    active = Game.search_between(now - timedelta(days=1), now + timedelta(days=40))
    kinds = unadopted_game_kinds(engine)
    cancelled = cancelled_games()
    manual_cancelled = [game for game in cancelled if game.id in kinds]
    league = drop_cancelled_games(
        crawled,
        [game for game in cancelled if game.id not in kinds]
        + without_replaced_games(manual_cancelled, active, local_timezone),
        local_timezone,
    )
    return add_manual_games(league, active, kinds, local_timezone)


@app.route("/run-future-game-announcement", methods=["POST"])
def run_future_game_announcement():
    try:
        games = CrawlerClient(game_crawl_api).get_games()
        if games is None:
            raise RuntimeError("賽程爬蟲讀不到聯盟賽程")
        game_list = with_manual_games(
            [Game.from_dict(data) for data in announceable_game_fields(games)]
        )
        message = generate_schedule_message_for_team(game_list)
        announce(message)
        notify_successful_log(message_templates.run_future_game_announcement_successful)
    except Exception as e:
        # Members still hear that this week's schedule is unavailable.
        try:
            announce(generate_error_message())
            impact = message_templates.weekly_fallback_sent
        except Exception:
            impact = message_templates.weekly_fallback_failed
        notify_alarm_log(
            message_templates.run_future_game_announcement.format(
                impact=impact, result=repr(e)
            )
        )

    return ""


@app.route("/run-game-attendance-count", methods=["POST"])
def run_game_attendance_count():
    if is_rollout_freeze_enabled():
        return jsonify(status="ok", classification="rollout_freeze")
    try:
        games = Game.search_for_invited()
        for game in games:
            notify_management_message(
                message_templates.attendance_count(
                    officer_game_label(
                        game.start_datetime, game.home_team, game.away_team
                    ),
                    attendance_analyzer.get_attendance_of_game(game.id),
                    attendance_analyzer.get_unreplied_count(game.id),
                    reply_text_mapping,
                )
            )
        notify_successful_log(message_templates.run_game_attendance_count_successful)

    except Exception as e:
        notify_alarm_log(
            message_templates.run_game_attendance_count.format(result=repr(e))
        )

    return ""


@app.route("/run-attendance-nudges", methods=["POST"])
def run_attendance_nudges():
    if is_rollout_freeze_enabled():
        return jsonify(status="ok", classification="rollout_freeze")
    try:
        from shared_module.models.db import engine
        from shared_module.portal_data.system_notifications import (
            SystemNotificationRepository,
        )
        from shared_module.settings import is_current_team

        summary = attendance_nudges.run(
            SystemNotificationRepository(engine),
            datetime.now(local_timezone),
            local_timezone,
            is_current_team,
            minimum_players=attendance_nudges_minimum_players(),
        )
    except Exception as e:
        logging.error("Attendance nudges failed: %s", type(e).__name__)
        notify_alarm_log(message_templates.run_attendance_nudges.format(result=repr(e)))
        return jsonify(status="error"), 500
    notify_successful_log(
        message_templates.run_attendance_nudges_successful.format(
            reminders=summary.reply_reminders, alerts=summary.shorthanded_alerts
        )
    )
    return jsonify(
        status="ok",
        reply_reminders=summary.reply_reminders,
        shorthanded_alerts=summary.shorthanded_alerts,
    )


if __name__ == "__main__":
    app.run(host="0.0.0.0", port=8080)
