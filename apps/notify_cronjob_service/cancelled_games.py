from datetime import tzinfo
from typing import Iterable


def drop_cancelled_games(
    games: Iterable, cancelled_games: Iterable, local_timezone: tzinfo
) -> list:
    """Remove crawled games that officers or the sync already cancelled.

    The league site can keep listing a game after it was cancelled verbally,
    so a crawled game on the same local day between the same two teams as a
    cancelled stored game is left out of announcements.
    """

    def key(game):
        return (
            game.start_datetime.astimezone(local_timezone).date(),
            frozenset((game.home_team, game.away_team)),
        )

    cancelled_keys = {key(game) for game in cancelled_games}
    return [game for game in games if key(game) not in cancelled_keys]


LEAGUE_STATUS_KEYS = ("league_status", "league_status_code", "league_comment")


def announceable_game_fields(records: Iterable[dict]) -> list[dict]:
    """Drop postponed games and the crawler's league status keys.

    Records from the old crawler have no league status and are all kept.
    Games with an unknown status stay listed; the schedule sync alerts on them.
    """
    return [
        {key: value for key, value in record.items() if key not in LEAGUE_STATUS_KEYS}
        for record in records
        if record.get("league_status") != "postponed"
    ]
