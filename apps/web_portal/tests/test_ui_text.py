import sys
import unittest
from datetime import datetime, timedelta, timezone
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from ui_text import (  # noqa: E402
    AUDIT_ACTION_LABELS,
    clock_with_colon,
    local_datetime,
    portal_label,
)

TAIPEI = timezone(timedelta(hours=8))
MODELS = (
    Path(__file__).resolve().parents[3]
    / "shared_lib"
    / "shared_module"
    / "portal_data"
    / "models.py"
)


class PortalLabelTest(unittest.TestCase):
    def test_stored_codes_read_as_chinese(self):
        self.assertEqual(portal_label("active", "person_status"), "啟用中")
        self.assertEqual(portal_label("pending", "identity_status"), "待處理")
        self.assertEqual(portal_label("team_player", "qualification"), "正式球員")
        self.assertEqual(portal_label("revoked", "qualification_status"), "已撤銷")
        self.assertEqual(portal_label("access_changed", "audit_action"), "變更權限")

    def test_unknown_code_falls_back_to_itself(self):
        self.assertEqual(portal_label("future_state", "person_status"), "future_state")

    def test_every_audit_action_in_the_schema_has_a_label(self):
        source = MODELS.read_text(encoding="utf-8")
        start = source.index("\"action IN ('identity_pending'")
        block = source[start : source.index("name=", start)]
        actions = {
            part.split("'")[1] for part in block.split(",") if part.count("'") >= 2
        }
        self.assertTrue(actions)
        self.assertEqual(actions - set(AUDIT_ACTION_LABELS), set())


class TimeFormatTest(unittest.TestCase):
    def test_end_time_gets_a_colon(self):
        self.assertEqual(clock_with_colon("0300"), "03:00")
        self.assertEqual(clock_with_colon("21:30"), "21:30")

    def test_aware_datetime_is_shown_in_taipei_time(self):
        value = datetime(2027, 1, 6, 16, 0, tzinfo=timezone.utc)
        self.assertEqual(local_datetime(value, TAIPEI), "2027/01/07 00:00")

    def test_non_datetime_passes_through(self):
        self.assertEqual(local_datetime("—", TAIPEI), "—")


if __name__ == "__main__":
    unittest.main()
