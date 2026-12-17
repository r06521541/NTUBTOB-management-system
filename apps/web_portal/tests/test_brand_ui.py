import unittest
from pathlib import Path

WEB_PORTAL_DIR = Path(__file__).resolve().parents[1]
STATIC_DIR = WEB_PORTAL_DIR / "static"
TEMPLATES_DIR = WEB_PORTAL_DIR / "templates"


class BrandUiContractTest(unittest.TestCase):
    def test_free_text_entrypoints_explain_data_minimization_without_false_guarantees(
        self,
    ):
        expected = {
            "event_management.html": "活動名稱與行程標題請只填隊務資訊",
            "event_management_edit.html": "活動名稱與行程標題請只填隊務資訊",
            "identity_admin.html": "原因與備註只填本次管理操作所需資訊",
            "identity_review.html": "請勿提供密碼、證件號碼或他人的聯絡資料",
        }
        from jinja2 import Environment, FileSystemLoader

        environment = Environment(
            loader=FileSystemLoader(TEMPLATES_DIR), autoescape=True
        )
        # Same names app.py registers; only parsing is checked here.
        environment.filters.update(
            portal_label=lambda value, kind: value,
            clock=lambda value: value,
            local_time=lambda value, fmt="": value,
        )
        for name, message in expected.items():
            with self.subTest(template=name):
                source = (TEMPLATES_DIR / name).read_text(encoding="utf-8")
                self.assertIn(message, source)
                environment.get_template(name)
        # These hints impose no unreliable name-matching validator or client-side
        # claim that personal information has been automatically removed.

    def test_shared_tokens_define_brand_and_semantic_color_roles(self):
        stylesheet = (STATIC_DIR / "brand.css").read_text(encoding="utf-8")
        expected_tokens = (
            "--brand-primary: #14243b",
            "--brand-primary-hover: #0c1729",
            "--brand-accent: #e9c46a",
            "--color-canvas: #f4f2ed",
            "--color-text: #101828",
            "--color-danger: #a32c21",
            "--color-line: #06c755",
        )
        for token in expected_tokens:
            with self.subTest(token=token):
                self.assertIn(token, stylesheet)

    def test_every_portal_entry_loads_shared_tokens_in_safe_order(self):
        entries = {
            "home.html": "auth.css",
            "not_authenticated.html": "auth.css",
            "line_login_error.html": "auth.css",
            "redirect_page.html": "auth.css",
        }
        for template_name, component_css in entries.items():
            with self.subTest(template=template_name):
                template = (TEMPLATES_DIR / template_name).read_text(encoding="utf-8")
                self.assertIn("filename='brand.css'", template)
                self.assertLess(
                    template.index("filename='brand.css'"),
                    template.index(f"filename='{component_css}'"),
                )

        production_base = (TEMPLATES_DIR / "_portal_base.html").read_text(
            encoding="utf-8"
        )
        self.assertIn("filename='brand.css'", production_base)
        self.assertIn("filename='production_portal.css'", production_base)
        self.assertLess(
            production_base.index("filename='brand.css'"),
            production_base.index("filename='production_portal.css'"),
        )

        demo_base = (TEMPLATES_DIR / "demo" / "base.html").read_text(encoding="utf-8")
        self.assertGreater(
            demo_base.index("filename='brand.css'"),
            demo_base.index("filename='officer_nav.css'"),
        )

    def test_auth_and_member_styles_use_shared_brand_tokens(self):
        auth_css = (STATIC_DIR / "auth.css").read_text(encoding="utf-8")
        member_css = (STATIC_DIR / "member_portal.css").read_text(encoding="utf-8")
        for legacy_brand_color in ("#173f35", "#255e4e", "#f4f2eb"):
            with self.subTest(color=legacy_brand_color):
                self.assertNotIn(legacy_brand_color, auth_css.lower())
                self.assertNotIn(legacy_brand_color, member_css.lower())
        self.assertIn("var(--color-line)", auth_css)
        self.assertIn("var(--brand-primary)", member_css)

    def test_member_navigation_keeps_home_visible_with_core_links(self):
        navigation = (TEMPLATES_DIR / "_member_nav.html").read_text(encoding="utf-8")
        self.assertIn("url_for('member_dashboard')", navigation)
        self.assertIn("url_for('future_games')", navigation)
        self.assertIn("url_for('events')", navigation)
        self.assertIn("url_for('attendance')", navigation)
        self.assertIn("url_for('account')", navigation)
        member_css = (STATIC_DIR / "member_portal.css").read_text(encoding="utf-8")
        self.assertIn("overflow-x: auto", member_css)

    def test_game_and_account_pages_share_mobile_contract(self):
        shared_pages = (
            "attendance.html",
            "account.html",
        )
        for template_name in shared_pages:
            with self.subTest(template=template_name):
                template = (TEMPLATES_DIR / template_name).read_text(encoding="utf-8")
                self.assertIn("extends '_portal_base.html'", template)
                self.assertIn("portal-card", template)
        for template_name in (
            "dashboard.html",
            "games.html",
            "game_detail.html",
            "game_day.html",
            "profile.html",
        ):
            with self.subTest(template=template_name):
                template = (TEMPLATES_DIR / "demo" / template_name).read_text(
                    encoding="utf-8"
                )
                self.assertIn("extends 'demo/base.html'", template)
        css = (STATIC_DIR / "production_portal.css").read_text(encoding="utf-8")
        for contract in (
            "min-height: 44px",
            "focus-visible",
            ".portal-bottom-nav",
        ):
            self.assertIn(contract, css)

    def test_production_refresh_templates_do_not_use_external_cdn(self):
        for template_path in TEMPLATES_DIR.glob("*.html"):
            with self.subTest(template=template_path.name):
                template = template_path.read_text(encoding="utf-8")
                self.assertNotIn("cdn.jsdelivr.net", template)
        for template_name in (
            "dashboard.html",
            "future_games.html",
            "game_detail.html",
        ):
            template = (TEMPLATES_DIR / template_name).read_text(encoding="utf-8")
            self.assertIn("extends '_portal_base.html'", template)
        for template_name in (
            "events.html",
            "event_detail.html",
            "event_unavailable.html",
        ):
            template = (TEMPLATES_DIR / template_name).read_text(encoding="utf-8")
            self.assertIn("extends '_portal_base.html'", template)

    def test_dashboard_featured_game_uses_card_link_without_duplicate_actions(self):
        template = (TEMPLATES_DIR / "dashboard.html").read_text(encoding="utf-8")

        self.assertIn("portal-featured-game-hit-area", template)
        self.assertIn("portal-featured-game-arrow", template)
        self.assertIn("url_for('game_detail', game_id=game.id)", template)
        self.assertIn("先守（三壘側）", template)
        self.assertIn("先攻（一壘側）", template)
        self.assertIn("game.get_is_home_team()", template)
        self.assertNotIn(">查看賽事</a>", template)
        self.assertNotIn(">出席總覽</a>", template)

    def test_dashboard_reply_confirmation_is_site_native_and_progressive(self):
        template = (TEMPLATES_DIR / "dashboard.html").read_text(encoding="utf-8")
        base = (TEMPLATES_DIR / "_portal_base.html").read_text(encoding="utf-8")
        script = (STATIC_DIR / "dashboard_reply.js").read_text(encoding="utf-8")
        css = (STATIC_DIR / "production_portal.css").read_text(encoding="utf-8")

        self.assertIn("data-dashboard-reply-form", template)
        self.assertIn("data-dashboard-reply-dialog", template)
        self.assertEqual(template.count("data-dashboard-reply-dialog"), 1)
        self.assertIn("filename='dashboard_reply.js'", base)
        self.assertNotIn("window.confirm", script)
        for contract in (
            "event.submitter",
            "event.preventDefault()",
            "dialog.showModal",
            'dialog.setAttribute("open", "")',
            "form.requestSubmit(submitter)",
            'dialog.addEventListener("cancel"',
            'document.addEventListener("keydown"',
            'event.key === "Tab"',
            "initiator.focus()",
        ):
            with self.subTest(contract=contract):
                self.assertIn(contract, script)
        self.assertIn(".portal-reply-confirmation", css)
        self.assertIn("z-index: 1200", css)
        self.assertIn(".portal-featured-game .portal-reply-form-row", css)
        self.assertIn("z-index: 2", css)
        self.assertIn("disabled", template)
        required_parts_guard = (
            "if (!gameLabel || !statusLabel || !cancelButton || !confirmButton) return;"
        )
        self.assertIn(required_parts_guard, script)
        self.assertIn("button.disabled = false", script)
        self.assertGreater(
            script.index("button.disabled = false"),
            script.index('confirmButton.addEventListener("click"'),
        )
        self.assertIn(".portal-reply-button:disabled", css)

    def test_theme_color_and_notice_semantics_follow_brand_roles(self):
        demo_base = (TEMPLATES_DIR / "demo" / "base.html").read_text(encoding="utf-8")
        brand_css = (STATIC_DIR / "brand.css").read_text(encoding="utf-8")
        event_detail = (TEMPLATES_DIR / "demo" / "events" / "detail.html").read_text(
            encoding="utf-8"
        )

        self.assertIn('name="theme-color" content="#29415d"', demo_base)
        self.assertNotIn('name="theme-color" content="#173f35"', demo_base)
        self.assertIn(
            ".metric.warning { background: var(--color-warning-soft)", brand_css
        )
        self.assertIn(".notice.notice-danger", brand_css)
        self.assertIn('class="notice notice-danger"', event_detail)


if __name__ == "__main__":
    unittest.main()
