#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Zero-dependency local HTTP server for the Amazon Competitor Price Monitor Dashboard.

Features:
- Serves the Dark Editorial 90-degree Realtime SPA on http://127.0.0.1:3000 (default).
- Exposes /api/config with ONLY public client settings (SUPABASE_URL + SUPABASE_PUBLISHABLE_KEY).
- Security Guard: Refuses to serve Supabase service_role JWTs or Personal Access Tokens (sbp_*).
- Includes --demo-replay mode (SSE stream at /api/demo-stream) to verify real-time UI updates offline.
"""

from __future__ import annotations

import argparse
import base64
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import sys
import time
from typing import Any
from urllib.parse import urlparse

BASE_DIR = Path(__file__).resolve().parent
REPO_ROOT = BASE_DIR.parent
STATIC_DIR = BASE_DIR / "static"


def load_dotenv(env_path: Path) -> dict[str, str]:
    """Parse a simple KEY=VALUE .env file without third-party dependencies."""
    values: dict[str, str] = {}
    if not env_path.is_file():
        return values
    for raw_line in env_path.read_text(encoding="utf-8-sig").splitlines():
        line = raw_line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, val = line.split("=", 1)
        key = key.strip()
        val = val.strip().strip('"').strip("'")
        if key:
            values[key] = val
    return values


def is_forbidden_secret_key(key_value: str) -> tuple[bool, str]:
    """Block Supabase Personal Access Tokens (sbp_) and service_role JWTs from browser exposure."""
    cleaned = (key_value or "").strip()
    if not cleaned:
        return False, ""

    if cleaned.startswith("sbp_"):
        return True, "Supabase Personal Access Token (sbp_*) must never be exposed to the browser."

    if cleaned.startswith("sb_secret_"):
        return True, "Supabase secret key (sb_secret_*) must never be exposed to the browser."

    parts = cleaned.split(".")
    if len(parts) == 3:
        payload_b64 = parts[1]
        padding = "=" * (-len(payload_b64) % 4)
        try:
            payload_raw = base64.urlsafe_b64decode(payload_b64 + padding)
            payload = json.loads(payload_raw.decode("utf-8"))
            if isinstance(payload, dict) and payload.get("role") == "service_role":
                return True, "Supabase service_role JWT must never be exposed to the browser."
        except (ValueError, UnicodeDecodeError, json.JSONDecodeError):
            pass

    return False, ""


def resolve_runtime_config(repo_root: Path, demo_replay: bool = False) -> dict[str, Any]:
    """Build sanitized browser config from environment variables and .env."""
    env_file = load_dotenv(repo_root / ".env")
    supabase_url = os.environ.get("SUPABASE_URL") or env_file.get("SUPABASE_URL", "")
    publishable_key = (
        os.environ.get("SUPABASE_PUBLISHABLE_KEY")
        or env_file.get("SUPABASE_PUBLISHABLE_KEY", "")
    )

    # Ignore placeholder values from .env.example
    if "YOUR_PROJECT_REF" in supabase_url:
        supabase_url = ""
    if "YOUR_SUPABASE_PUBLISHABLE" in publishable_key:
        publishable_key = ""

    forbidden, reason = is_forbidden_secret_key(publishable_key)
    if forbidden:
        raise ValueError(f"SECURITY BLOCK: {reason}")

    mode = "demo_replay" if demo_replay or not (supabase_url and publishable_key) else "supabase_realtime"
    return {
        "mode": mode,
        "supabaseUrl": supabase_url if mode == "supabase_realtime" else "",
        "supabaseKey": publishable_key if mode == "supabase_realtime" else "",
        "tokenBudgetCap": 25000,
    }


def build_demo_events() -> list[dict[str, Any]]:
    """Deterministic offline replay mirroring the exact Postgres AFTER INSERT trigger behavior."""
    now_iso = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
    return [
        {
            "delay_s": 0.0,
            "event": "bootstrap",
            "payload": {
                "products": [
                    {
                        "id": "11111111-1111-4111-8111-111111111101",
                        "asin": "B0863TXGM3",
                        "product_name": "Sony WH-1000XM4 Wireless Noise Cancelling Headphones",
                        "url": "https://www.amazon.com/dp/B0863TXGM3",
                        "target_price": 220.00,
                        "last_price": 248.00,
                        "last_in_stock": True,
                        "last_checked_at": None,
                    },
                    {
                        "id": "11111111-1111-4111-8111-111111111102",
                        "asin": "B09HM94VDS",
                        "product_name": "Logitech MX Master 3S Wireless Mouse",
                        "url": "https://www.amazon.com/dp/B09HM94VDS",
                        "target_price": 105.00,
                        "last_price": 119.99,
                        "last_in_stock": True,
                        "last_checked_at": None,
                    },
                ],
                "alerts": [],
                "last_token_count": 0,
            },
        },
        {
            "delay_s": 1.2,
            "event": "snapshot_and_alert",
            "payload": {
                "product": {
                    "id": "11111111-1111-4111-8111-111111111101",
                    "asin": "B0863TXGM3",
                    "product_name": "Sony WH-1000XM4 Wireless Noise Cancelling Headphones",
                    "url": "https://www.amazon.com/dp/B0863TXGM3",
                    "target_price": 220.00,
                    "last_price": 198.00,
                    "last_in_stock": True,
                    "last_checked_at": now_iso,
                },
                "alert": {
                    "id": 1,
                    "product_id": "11111111-1111-4111-8111-111111111101",
                    "asin": "B0863TXGM3",
                    "product_name": "Sony WH-1000XM4 Wireless Noise Cancelling Headphones",
                    "alert_type": "price_drop",
                    "previous_price": 248.00,
                    "new_price": 198.00,
                    "delta_amount": -50.00,
                    "delta_pct": -20.16,
                    "created_at": now_iso,
                },
                "token_count": 46,
            },
        },
        {
            "delay_s": 1.4,
            "event": "snapshot_and_alert",
            "payload": {
                "product": {
                    "id": "11111111-1111-4111-8111-111111111102",
                    "asin": "B09HM94VDS",
                    "product_name": "Logitech MX Master 3S Wireless Mouse",
                    "url": "https://www.amazon.com/dp/B09HM94VDS",
                    "target_price": 105.00,
                    "last_price": 119.99,
                    "last_in_stock": False,
                    "last_checked_at": now_iso,
                },
                "alert": {
                    "id": 2,
                    "product_id": "11111111-1111-4111-8111-111111111102",
                    "asin": "B09HM94VDS",
                    "product_name": "Logitech MX Master 3S Wireless Mouse",
                    "alert_type": "out_of_stock",
                    "previous_price": 119.99,
                    "new_price": None,
                    "delta_amount": None,
                    "delta_pct": None,
                    "created_at": now_iso,
                },
                "token_count": 69,
            },
        },
    ]


def make_handler(
    config: dict[str, Any],
    static_dir: Path,
    repo_root: Path | None = None,
    force_demo_replay: bool | None = None,
) -> type[BaseHTTPRequestHandler]:
    effective_force_demo = (
        (config.get("mode") == "demo_replay") if force_demo_replay is None else force_demo_replay
    )

    def current_config() -> dict[str, Any]:
        if repo_root is not None and not effective_force_demo:
            return resolve_runtime_config(repo_root, demo_replay=False)
        return config

    class MonitorHandler(BaseHTTPRequestHandler):
        def log_message(self, fmt: str, *args: Any) -> None:
            # Quiet clean stdout log
            sys.stdout.write(f"[dashboard] {self.address_string()} - {fmt % args}\n")
            sys.stdout.flush()

        def _send_json(self, payload: dict[str, Any], status: int = 200) -> None:
            body = json.dumps(payload).encode("utf-8")
            self.send_response(status)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Cache-Control", "no-store")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def do_GET(self) -> None:
            parsed = urlparse(self.path)
            route = parsed.path

            if route == "/api/health":
                live_cfg = current_config()
                self._send_json({"status": "ok", "mode": live_cfg["mode"]})
                return

            if route == "/api/config":
                self._send_json(current_config())
                return

            if route == "/api/demo-stream":
                self.send_response(200)
                self.send_header("Content-Type", "text/event-stream; charset=utf-8")
                self.send_header("Cache-Control", "no-cache")
                self.send_header("Connection", "close")
                self.end_headers()
                try:
                    for item in build_demo_events():
                        if item["delay_s"] > 0:
                            time.sleep(item["delay_s"])
                        chunk = (
                            f"event: {item['event']}\n"
                            f"data: {json.dumps(item['payload'])}\n\n"
                        ).encode("utf-8")
                        self.wfile.write(chunk)
                        self.wfile.flush()
                except BrokenPipeError:
                    pass
                return

            if route in ("/", "/index.html"):
                index_file = static_dir / "index.html"
                if not index_file.is_file():
                    self._send_json({"error": "index.html missing"}, status=404)
                    return
                body = index_file.read_bytes()
                self.send_response(200)
                self.send_header("Content-Type", "text/html; charset=utf-8")
                self.send_header("Cache-Control", "no-store")
                self.send_header("X-Content-Type-Options", "nosniff")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)
                return

            self._send_json({"error": "not found"}, status=404)

    return MonitorHandler


def run_server(host: str, port: int, demo_replay: bool) -> int:
    config = resolve_runtime_config(REPO_ROOT, demo_replay=demo_replay)
    handler_cls = make_handler(
        config,
        STATIC_DIR,
        repo_root=REPO_ROOT,
        force_demo_replay=demo_replay,
    )
    server = ThreadingHTTPServer((host, port), handler_cls)
    print(f"Price Monitor Dashboard listening on http://{host}:{port} (mode={config['mode']})")
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\nShutting down dashboard server.")
    finally:
        server.server_close()
    return 0


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    env_file = load_dotenv(REPO_ROOT / ".env")
    default_port = int(os.environ.get("DASHBOARD_PORT") or env_file.get("DASHBOARD_PORT") or 3000)
    parser = argparse.ArgumentParser(description="Run the Amazon Price Monitor Realtime Dashboard.")
    parser.add_argument("--host", default="127.0.0.1", help="Bind host (default: 127.0.0.1)")
    parser.add_argument("--port", type=int, default=default_port, help="Bind port (default: 3000)")
    parser.add_argument(
        "--demo-replay",
        action="store_true",
        help="Run deterministic offline alert replay over SSE without requiring Supabase credentials.",
    )
    return parser.parse_args(argv)


if __name__ == "__main__":
    args = parse_args()
    raise SystemExit(run_server(args.host, args.port, args.demo_replay))
