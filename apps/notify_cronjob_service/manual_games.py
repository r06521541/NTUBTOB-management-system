from datetime import tzinfo
from typing import Iterable


def _key(game, local_timezone: tzinfo):
    return (
        game.start_datetime.astimezone(local_timezone).date(),
        frozenset((game.home_team, game.away_team)),
    )


def without_replaced_games(
    cancelled_games: Iterable, active_games: Iterable, local_timezone: tzinfo
) -> list:
    """Cancelled games, minus those an active game replaces.

    Officers change a hand-added game by cancelling it and adding it again.
    The cancelled one must not hide the league's listing of the new one.
    """
    active = {_key(game, local_timezone) for game in active_games}
    return [
        game for game in cancelled_games if _key(game, local_timezone) not in active
    ]


def add_manual_games(
    league_games: Iterable, active_games: Iterable, kinds: dict, local_timezone: tzinfo
) -> list:
    """Add hand-added games the league does not list, in time order.

    A league_extra the site lists meanwhile is announced once, from the site.
    """
    games = list(league_games)
    listed = {_key(game, local_timezone) for game in games}
    games.extend(
        game
        for game in active_games
        if kinds.get(game.id) == "friendly"
        or (
            kinds.get(game.id) == "league_extra"
            and _key(game, local_timezone) not in listed
        )
    )
    return sorted(games, key=lambda game: game.start_datetime)
