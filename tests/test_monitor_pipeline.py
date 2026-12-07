#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Automated test suite for the Amazon Competitor Price Monitor (Chrome MCP + Supabase Realtime)."""

from __future__ import annotations

from decimal import Decimal
from http.server import ThreadingHTTPServer
import json
from pathlib import Path
import sys
import threading
import unittest
from urllib.request import urlopen

REPO_ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(REPO_ROOT))

from dashboard.server import (  # noqa: E402
    STATIC_DIR,
    is_forbidden_secret_key,
    make_handler,
    resolve_runtime_config,
)
from scripts.verify_pipeline import ProductRow, TriggerSimulator  # noqa: E402


class TestSqlTriggerLogic(unittest.TestCase):
    def setUp(self) -> None:
        self.sim = TriggerSimulator()
        self.sim.products["sku1"] = ProductRow(
            product_id="sku1",
            asin="B09HM94VDS",
            product_name="Logitech MX Master 3S Wireless Mouse",
            target_price=Decimal("105.00"),
            min_drop_amount=Decimal("2.00"),
            last_price=Decimal("119.99"),
            last_in_stock=True,
        )

    def test_ignores_parse_error_and_captcha(self) -> None:
        for bad_status in ("parse_error", "captcha_blocked"):
            alerts = self.sim.insert_snapshot("sku1", Decimal("0.00"), False, status=bad_status)
            self.assertEqual(alerts, [])
            self.assertEqual(self.sim.products["sku1"].last_price, Decimal("119.99"))
            self.assertTrue(self.sim.products["sku1"].last_in_stock)

    def test_blocks_false_zero_price_overwrite(self) -> None:
        alerts = self.sim.insert_snapshot("sku1", Decimal("0.00"), False, status="ok")
        self.assertEqual(len(alerts), 1)
        self.assertEqual(alerts[0].alert_type, "out_of_stock")
        self.assertEqual(self.sim.products["sku1"].last_price, Decimal("119.99"))

    def test_price_drop_and_below_target_math(self) -> None:
        alerts = self.sim.insert_snapshot("sku1", Decimal("99.99"), True, status="ok")
        types = [a.alert_type for a in alerts]
        self.assertEqual(types, ["price_drop", "below_target"])
        self.assertEqual(alerts[0].delta_amount, Decimal("-20.00"))
        self.assertEqual(alerts[0].delta_pct, Decimal("-16.67"))
        self.assertEqual(self.sim.products["sku1"].last_price, Decimal("99.99"))

    def test_small_drop_below_min_threshold_is_ignored(self) -> None:
        alerts = self.sim.insert_snapshot("sku1", Decimal("119.00"), True, status="ok")
        self.assertEqual(alerts, [])
        self.assertEqual(self.sim.products["sku1"].last_price, Decimal("119.00"))

    def test_back_in_stock_transition(self) -> None:
        self.sim.insert_snapshot("sku1", None, False, status="ok")
        restored = self.sim.insert_snapshot("sku1", Decimal("119.99"), True, status="ok")
        self.assertEqual(len(restored), 1)
        self.assertEqual(restored[0].alert_type, "back_in_stock")
        self.assertTrue(self.sim.products["sku1"].last_in_stock)


class TestDashboardSecurityAndServer(unittest.TestCase):
    def test_blocks_forbidden_supabase_secrets(self) -> None:
        self.assertTrue(is_forbidden_secret_key("sbp_live_token_123")[0])
        self.assertTrue(is_forbidden_secret_key("sb_secret_private_123")[0])
        service_jwt = "eyJhbGciOiJIUzI1NiJ9.eyJyb2xlIjoic2VydmljZV9yb2xlIn0.sig"
        self.assertTrue(is_forbidden_secret_key(service_jwt)[0])
        anon_jwt = "eyJhbGciOiJIUzI1NiJ9.eyJyb2xlIjoiYW5vbiJ9.sig"
        self.assertFalse(is_forbidden_secret_key(anon_jwt)[0])
        self.assertFalse(is_forbidden_secret_key("sb_publishable_demo_public_key")[0])

    def test_live_dotenv_hot_reload_without_restart(self) -> None:
        import tempfile
        with tempfile.TemporaryDirectory() as tmp:
            tmp_root = Path(tmp)
            init_cfg = resolve_runtime_config(tmp_root, demo_replay=False)
            self.assertEqual(init_cfg["mode"], "demo_replay")
            srv = ThreadingHTTPServer(
                ("127.0.0.1", 0),
                make_handler(init_cfg, STATIC_DIR, repo_root=tmp_root, force_demo_replay=False),
            )
            port = srv.server_address[1]
            t = threading.Thread(target=srv.serve_forever, daemon=True)
            t.start()
            try:
                # Write .env with UTF-8 BOM while server is ALREADY running
                env_bytes = b"\xef\xbb\xbfSUPABASE_URL=https://demo123.supabase.co\nSUPABASE_PUBLISHABLE_KEY=sb_publishable_test123\n"
                (tmp_root / ".env").write_bytes(env_bytes)
                with urlopen(f"http://127.0.0.1:{port}/api/config", timeout=5) as resp:
                    reloaded = json.loads(resp.read().decode("utf-8"))
                    self.assertEqual(reloaded["mode"], "supabase_realtime")
                    self.assertEqual(reloaded["supabaseUrl"], "https://demo123.supabase.co")
            finally:
                srv.shutdown()
                srv.server_close()

    def test_http_endpoints_and_ui_rendering(self) -> None:
        cfg = resolve_runtime_config(REPO_ROOT, demo_replay=True)
        server = ThreadingHTTPServer(("127.0.0.1", 0), make_handler(cfg, STATIC_DIR))
        port = server.server_address[1]
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            with urlopen(f"http://127.0.0.1:{port}/api/health", timeout=5) as resp:
                health = json.loads(resp.read().decode("utf-8"))
                self.assertEqual(health["status"], "ok")
                self.assertEqual(health["mode"], "demo_replay")

            with urlopen(f"http://127.0.0.1:{port}/api/config", timeout=5) as resp:
                api_cfg = json.loads(resp.read().decode("utf-8"))
                self.assertEqual(api_cfg["tokenBudgetCap"], 25000)

            with urlopen(f"http://127.0.0.1:{port}/", timeout=5) as resp:
                html = resp.read().decode("utf-8")
                self.assertIn('<meta name="color-scheme" content="dark">', html)
                self.assertNotIn("innerHTML", html)

            # Live headless Chromium render check if Playwright is installed
            try:
                from playwright.sync_api import sync_playwright
            except ImportError:
                return

            with sync_playwright() as p:
                browser = p.chromium.launch(headless=True)
                try:
                    page = browser.new_page(viewport={"width": 960, "height": 1040})
                    errors: list[str] = []
                    page.on("pageerror", lambda err: errors.append(str(err)))
                    page.goto(f"http://127.0.0.1:{port}/", wait_until="domcontentloaded")
                    page.wait_for_function(
                        "() => document.querySelectorAll('.alert-row').length >= 2",
                        timeout=8000,
                    )
                    self.assertEqual(errors, [])
                    self.assertEqual(page.locator("#kpi-skus").inner_text(), "2")
                    self.assertEqual(page.locator("#kpi-alerts").inner_text(), "2")
                    # Enforce strict 90-degree geometry
                    radius = page.locator(".kpi-card").first.evaluate(
                        "el => getComputedStyle(el).borderRadius"
                    )
                    self.assertEqual(radius, "0px")
                finally:
                    browser.close()
        finally:
            server.shutdown()
            server.server_close()


if __name__ == "__main__":
    unittest.main()
