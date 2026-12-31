import importlib.util
import sys
import types
import unittest
from datetime import timedelta, timezone
from pathlib import Path
from unittest.mock import Mock, patch

FUNCTION_DIR = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(FUNCTION_DIR))


def module(name, **attributes):
    created = types.ModuleType(name)
    vars(created).update(attributes)
    return created


class ManualGamesReadTest(unittest.TestCase):
    """The real entry point with its database and messages replaced."""

    def setUp(self):
        self.discord = Mock()
        self.kinds = Mock(return_value={})
        self.game = Mock()
        self.game.search_between.return_value = []
        self.plan = Mock()
        crawler = Mock(get_games=Mock(return_value=[]))
        settings = module(
            "shared_module.settings",
            current_team="Example",
            local_timezone=timezone(timedelta(hours=8)),
        )
        stubs = {
            "functions_framework": module("functions_framework", http=lambda f: f),
            # This suite runs without the database packages installed.
            "sqlalchemy": module(
                "sqlalchemy", delete=Mock(), select=Mock(), update=Mock()
            ),
            "sqlalchemy.orm": module("sqlalchemy.orm", Session=Mock()),
            "envs": module("envs", game_crawl_api="unused"),
            "shared_module": module("shared_module", settings=settings),
            "shared_module.settings": settings,
            "shared_module.games_crawler_client": module(
                "games_crawler_client", CrawlerClient=Mock(return_value=crawler)
            ),
            "shared_module.models": module("models"),
            "shared_module.models.db": module("db", engine="engine"),
            "shared_module.models.game_attendance_replies": module(
                "replies", GameAttendanceReply=Mock()
            ),
            "shared_module.models.games": module("games", Game=self.game),
            "shared_module.notify": module("notify"),
            "shared_module.notify.discord_notify": module(
                "discord_notify", DiscordNotifyHelper=Mock(return_value=self.discord)
            ),
            "shared_module.portal_data": module("portal_data"),
            "shared_module.portal_data.manual_games": module(
                "manual_games", adopt_game=Mock(), unadopted_game_kinds=self.kinds
            ),
        }
        spec = importlib.util.spec_from_file_location(
            "update_schedule_main_under_test", FUNCTION_DIR / "main.py"
        )
        self.main = importlib.util.module_from_spec(spec)
        with patch.dict(sys.modules, stubs):
            spec.loader.exec_module(self.main)
        self.main.cancelled_games_between = Mock(return_value=[])
        self.main.apply_plan = self.plan

    def test_an_unreadable_manual_list_stops_the_sync(self):
        self.kinds.side_effect = RuntimeError("fictional detail")
        self.main.main(None)
        self.plan.assert_not_called()
        alarm = self.discord.notify_alarm_log.call_args.args[0]
        self.assertIn("讀不到手動新增的比賽", alarm)
        self.assertNotIn("fictional detail", alarm)

    def test_the_manual_kinds_reach_the_plan(self):
        self.kinds.return_value = {5: "friendly"}
        with patch.object(
            self.main, "plan_schedule_sync", wraps=self.main.plan_schedule_sync
        ) as planned:
            self.main.main(None)
        self.assertEqual(planned.call_args.kwargs["manual_kinds"], {5: "friendly"})
        self.plan.assert_called_once()


if __name__ == "__main__":
    unittest.main()
