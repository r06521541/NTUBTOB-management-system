import os

channel_access_token = os.environ.get("CHANNEL_ACCESS_TOKEN")
channel_secret = os.environ.get("CHANNEL_SECRET")

game_crawl_api = os.environ.get("GAME_CRAWL_API")


def attendance_nudges_minimum_players(environ=os.environ) -> int:
    """Officers are alerted when fewer players than this can come (default 10)."""
    raw = environ.get("ATTENDANCE_ALERT_MIN_PLAYERS", "")
    if raw.isdigit() and 1 <= int(raw) <= 30:
        return int(raw)
    return 10
