"""Offline tests for tools/league_schedule_snapshot.py (requests and gcloud mocked)."""

import contextlib
import importlib.util
import io
import json
import sys
import types
import unittest
from pathlib import Path
from unittest.mock import MagicMock, patch

REPOSITORY_ROOT = Path(__file__).resolve().parents[3]


def load_tool():
    spec = importlib.util.spec_from_file_location(
        "league_schedule_snapshot_under_test",
        REPOSITORY_ROOT / "tools" / "league_schedule_snapshot.py",
    )
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def fake_requests(body: bytes, status_code=200):
    response = MagicMock()
    response.status_code = status_code
    response.content = body

    def parse():
        return json.loads(body)

    response.json.side_effect = parse
    return types.SimpleNamespace(get=MagicMock(return_value=response))


SCHEDULE = json.dumps([{"id": "90001", "guest": "範例"}]).encode()
PAGE_URL = "https://league.example/schedule.php"


class SnapshotToolTest(unittest.TestCase):
    def setUp(self):
        self.tool = load_tool()

    def run_tool(self, arguments, requests, gcloud_output=PAGE_URL):
        stdout, stderr = io.StringIO(), io.StringIO()
        with (
            patch.dict(sys.modules, {"requests": requests}),
            patch.object(self.tool, "gcloud", return_value=gcloud_output) as gcloud,
            contextlib.redirect_stdout(stdout),
            contextlib.redirect_stderr(stderr),
        ):
            code = self.tool.main(arguments)
        return code, gcloud, stdout.getvalue(), stderr.getvalue()

    def test_dry_run_reads_the_url_from_game_crawl_and_uploads_nothing(self):
        requests = fake_requests(SCHEDULE)
        code, gcloud, out, _ = self.run_tool(["--bucket", "fake-bucket"], requests)
        self.assertEqual(code, 0)
        requests.get.assert_called_once_with(
            "https://league.example/get_allschedule.php", timeout=20
        )
        gcloud.assert_called_once()
        self.assertEqual(
            gcloud.call_args.args[:3], ("functions", "describe", "game-crawl")
        )
        self.assertIn("dry-run rows=1", out)
        self.assertIn("gs://fake-bucket/league/get_allschedule.json", out)

    def test_execute_uploads_the_body_with_the_fetch_time(self):
        requests = fake_requests(SCHEDULE)
        uploaded = {}

        def gcloud(*arguments):
            if arguments[0] == "storage":
                uploaded["arguments"] = arguments
                uploaded["body"] = Path(arguments[2]).read_bytes()
            return PAGE_URL

        stdout = io.StringIO()
        with (
            patch.dict(sys.modules, {"requests": requests}),
            patch.object(self.tool, "gcloud", side_effect=gcloud),
            contextlib.redirect_stdout(stdout),
        ):
            code = self.tool.main(["--bucket", "fake-bucket", "--execute"])
        self.assertEqual(code, 0)
        self.assertEqual(uploaded["body"], SCHEDULE)
        arguments = uploaded["arguments"]
        self.assertEqual(arguments[:2], ("storage", "cp"))
        self.assertEqual(arguments[3], "gs://fake-bucket/league/get_allschedule.json")
        self.assertIn("--content-type=application/json", arguments)
        self.assertTrue(
            any(a.startswith("--custom-metadata=fetched_at=20") for a in arguments)
        )
        self.assertIn("uploaded rows=1", stdout.getvalue())

    def test_bot_check_page_fails_without_retry_or_upload(self):
        requests = fake_requests(b"<html>One moment, please...</html>")
        code, gcloud, _, err = self.run_tool(
            ["--bucket", "b", "--schedule-url", PAGE_URL, "--execute"], requests
        )
        self.assertEqual(code, 1)
        requests.get.assert_called_once()
        gcloud.assert_not_called()
        self.assertIn("other than JSON", err)
        self.assertNotIn("One moment", err)

    def test_non_list_empty_or_http_error_fails(self):
        for body, status in ((b'{"a": 1}', 200), (b"[]", 200), (SCHEDULE, 503)):
            code, gcloud, _, _ = self.run_tool(
                ["--bucket", "b", "--schedule-url", PAGE_URL, "--execute"],
                fake_requests(body, status),
            )
            self.assertEqual(code, 1, body)
            gcloud.assert_not_called()


if __name__ == "__main__":
    unittest.main()
