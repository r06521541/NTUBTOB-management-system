import unittest

from tools.mobile_staging_data import _google_link_after_state_is_valid


def after(**overrides):
    value = {
        "status": "linked",
        "source_provider": "line",
        "target_provider": "google",
        "outcome": "recovery_link",
    }
    value.update(overrides)
    return value


class GoogleLinkAfterStateTest(unittest.TestCase):
    def test_recovery_and_self_link_are_both_product_outcomes(self):
        self.assertTrue(_google_link_after_state_is_valid(after()))
        self.assertTrue(_google_link_after_state_is_valid(after(outcome="self_link")))

    def test_anything_else_is_drift(self):
        for invalid in (
            None,
            {},
            after(outcome="unknown"),
            after(status="pending"),
            after(source_provider="google"),
            after(target_provider="line"),
            {**after(), "extra": True},
        ):
            with self.subTest(invalid=invalid):
                self.assertFalse(_google_link_after_state_is_valid(invalid))


if __name__ == "__main__":
    unittest.main()
