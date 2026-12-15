from datetime import datetime, timedelta

from ..models.games import Game
from .general_message import offseason_game_sign


def generate_no_game_message() -> str:
    return (
        "本週賽程來囉📅 最近一個月沒有聯盟賽，大家好好休息！"
        "有臨時比賽幹部會再通知喔。"
    )


def generate_error_message() -> str:
    return "本週賽程暫時讀不到，請先以幹部通知或聯盟官網為準，我們正在處理喔！"


def generate_schedule_message_for_team(games: list[Game]) -> str:
    message = "本週賽程來囉📅\n"

    this_week_games, this_month_games = Game.get_games_in_this_week_and_month(games)

    if len(this_week_games) == 0 and len(this_month_games) == 0:
        return generate_no_game_message()

    has_offseason = False
    if len(this_week_games) > 0:
        message = message + "\n本週的比賽如下：\n"
    for game in this_week_games:
        message = message + game.generate_summary_for_team() + "\n"
        if game.season == 3:
            has_offseason = True

    if len(this_month_games) > 0:
        if len(this_week_games) > 0:
            message = message + "\n近一個月其餘的比賽如下：\n"
        else:
            message = message + "\n近一個月的比賽如下：\n"
    for game in this_month_games:
        message = message + game.generate_summary_for_team() + "\n"
        if game.season == 3:
            has_offseason = True

    if has_offseason:
        message = message + f"\n{offseason_game_sign} 黃球為季後賽\n"
    message = message + "\n期待你到場助陣！\U0001F4AA"
    return message
