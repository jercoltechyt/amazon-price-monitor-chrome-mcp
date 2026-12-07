# Autonomous Amazon Competitor Price Monitor (Chrome MCP + Supabase Realtime)

An open-source, production-ready reference architecture for monitoring **10 to 50 high-priority competitor Amazon SKUs** from a single AI agent prompt—using **real local Google Chrome** via **Chrome DevTools MCP** (`chrome-devtools-mcp`), a **scoped Supabase MCP** connection, **deterministic Postgres triggers** (zero LLM arithmetic hallucinations), and a **zero-build Dark Editorial Realtime dashboard** on `localhost:3000`.

> **Responsible Use Scope:** This pipeline is intentionally engineered for low-volume, human-paced monitoring (10–50 strategic competitor SKUs with 3–10 second pauses). Do **not** use it for high-frequency datacenter scraping of thousands of SKUs per hour.

---

## Architecture Overview

```text
  [ Single Prompt in Antigravity / Claude Code / Cursor ]
                          │
       ┌──────────────────┴──────────────────┐
       ▼                                     ▼
  Chrome DevTools MCP                  Supabase MCP (Scoped)
  (--autoConnect / CDP 9222)           (?project_ref=...&features=database)
       │                                     │
  Real Local Chrome                    1. Read active tracked_products
  evaluate_script() -> <250 tokens     2. Insert compact JSON -> price_snapshots
  (vs 278,649 raw DOM/markdown tokens)       │
                                             ▼
                                   Postgres AFTER INSERT Trigger
                                   - Blocks status != 'ok' & price <= 0 (no false $0)
                                   - Computes exact delta_amount & delta_pct
                                   - Emits price_drop / below_target / out_of_stock
                                             │
                                             ▼
                                   Supabase Realtime (postgres_changes)
                                             │
                                             ▼
                              http://127.0.0.1:3000 (Dark Editorial SPA)
                              Live alerts pushed with zero manual page reload
```

---

## Why This Beats Headless Scrapers and Cloud Shopping Agents

1. **No brittle headless CSS pipelines:** Headless bots leak automation fingerprints and fail silently when store markup shifts. Running inside your real local Chrome instance with Chrome DevTools MCP (`chrome-devtools-mcp --autoConnect`, Chrome 144+) preserves normal browser behavior.
2. **Local browser vs. blocked cloud agents:** As of December 2026, Amazon blocks 99 named crawlers in `robots.txt` and blocked Meta's cloud-hosted Muse agent in September 2026 under its Conditions of Use after the Ninth Circuit's *Amazon v. Perplexity* ruling distinguished local user-driven browsers from cloud VMs. You also own 100% of your Postgres history.
3. **Token budget engineering (`<250` vs. `278,649` tokens):** Raw markdown/DOM scrapes of an Amazon page can exceed **278,649 tokens**, crashing MCP clients that enforce a **25,000-token** response cap (Claude Code / Cursor) or **20,000-token** cap (Cline). `scripts/extract_amazon_snippet.js` runs via `evaluate_script` and returns a clean JSON object under **250 tokens**.
4. **Zero LLM math hallucinations:** The AI agent never calculates discounts or decides when to alert. It only inserts raw snapshots into `public.price_snapshots`. A deterministic PL/pgSQL `AFTER INSERT` trigger (`public.handle_price_snapshot()`) validates `price_numeric > 0`, blocks false `$0.00` overwrites on stockouts or CAPTCHAs, and computes exact `delta_amount` and `delta_pct`.

---

## Quickstart (Under 2 Minutes)

### 1. Create Tables, Trigger, RLS & Realtime in Supabase
Open your Supabase project's **SQL Editor** and run:
1. [`supabase/schema.sql`](supabase/schema.sql) — creates `tracked_products`, `price_snapshots`, `price_alerts`, the deterministic `AFTER INSERT` trigger, explicit `GRANT SELECT` + read-only `anon` RLS policies, and `supabase_realtime` publication membership.
2. [`supabase/seed_demo_products.sql`](supabase/seed_demo_products.sql) — seeds two real Amazon ASINs (`B0863TXGM3`, `B09HM94VDS`) so you can test immediately.

> **Why Supabase Realtime instead of Table Editor?** Supabase Studio's Table Editor does not auto-refresh on external inserts. Enabling `supabase_realtime` plus read-only `SELECT` RLS policies lets the dashboard push live alerts automatically.

### 2. Configure `.env` (Publishable Key Only)
```powershell
Copy-Item .env.example .env
```
Fill in `SUPABASE_URL` and `SUPABASE_PUBLISHABLE_KEY` (your public `sb_publishable_...` or `anon` key).
`dashboard/server.py` hot-reloads `.env` on every browser refresh (`F5`) and enforces a built-in **security guard** that refuses to serve a `service_role` JWT, `sb_secret_*`, or Personal Access Token (`sbp_*`).

### 3. Configure Scoped MCP Servers
Merge [`mcp_configs/mcp_servers.example.json`](mcp_configs/mcp_servers.example.json) into your AI client config:
- **Chrome DevTools MCP:**
  - Personal Chrome 144+: enable `chrome://inspect/#remote-debugging` and use `chrome-devtools-mcp@latest --autoConnect`.
  - Dedicated split-screen profile: use `--browserUrl=http://127.0.0.1:9222` with `scripts/launch_split_screen.ps1`.
- **Supabase MCP (Least-Privilege Scoping):**
  ```text
  https://mcp.supabase.com/mcp?project_ref=YOUR_PROJECT_REF&features=database
  ```
  Because Supabase MCP operates above RLS with developer privileges, **always** scope to a single non-sensitive `project_ref`, restrict `features=database`, and keep manual tool confirmation enabled to defend against indirect prompt injection from external web pages.

### 4. Launch Split-Screen & Run One Prompt
On Windows 11, run:
```powershell
powershell -ExecutionPolicy Bypass -File scripts\launch_split_screen.ps1
```
*(To preview the UI and live alert pipeline offline without Supabase credentials, pass `-DemoReplay` or run `python dashboard/server.py --demo-replay`.)*

Then paste the single prompt from [`mcp_configs/agent_prompt.md`](mcp_configs/agent_prompt.md) into your AI agent.

---

## Running Automated Verification & Tests

Verify SQL trigger guards, JavaScript extractor token budgets (`<250 tokens`), server secret blocking, and live DOM rendering:

```powershell
python -W error scripts/verify_pipeline.py --offline
python -W error -m unittest discover -s tests -v
```

---

## Production Scaling & Alternative MCP Bridges

During live demos we place Chrome on the left and the dashboard on the right so you can see the full data path. **In real production deployments**, monitoring runs in the background while your pricing/ops team only watches the Realtime dashboard or forwards `price_alerts` rows to Slack/WhatsApp via a Supabase Database Webhook.

| Need | Recommended MCP Option | Why |
| :--- | :--- | :--- |
| **Live local Chrome (zero extensions)** | `chrome-devtools-mcp@latest --autoConnect` | Official Google MCP server; attaches directly to Chrome 144+ via CDP and exposes `evaluate_script`. |
| **Built-in CAPTCHA pause + `max_chars` guard** | `@agent360/browser-mcp@latest` (`browsermcp.dev`) | Exposes 41 granular tools including `browser_get_page_content(selector, max_chars)` and `browser_ask_user` to pause for manual CAPTCHA/2FA completion. |
| **Scheduled background execution** | `@playwright/mcp@latest --cdp-endpoint=chrome` | Ideal for repeatable scheduled runs and accessibility-tree automation in background workers. |

---

## Troubleshooting & Companion Video Guides

### Common Real-World Gotchas
- **Outside the US (`"cannot be shipped to your selected delivery location"` / `price_numeric: null`):** Brand-new Chrome profiles inherit your IP country, causing Amazon.com to hide US Buy Box prices on domestic-only SKUs. Click **Deliver to** in the top-left of Amazon once in the demo Chrome window and enter a US ZIP code (for example, `10001`). Chrome persists that cookie across future runs inside `chrome_amazon_profile/`.
- **Windows MCP `spawn npx ENOENT` in Cursor or Claude Desktop:** Desktop GUI apps on Windows often miss user `PATH` entries. Replace `"command": "npx"` with the full path from `where.exe npx` (e.g., `C:\\Program Files\\nodejs\\npx.cmd`).
- **Editing `.env` while `localhost:3000` is already open:** Simply press `F5` in the dashboard window—`dashboard/server.py` reloads `.env` dynamically (including Windows PowerShell UTF-8 BOM files) without restarting Python.

### Step-by-Step Video Guides
- **Prerequisite — 2-Minute Supabase MCP Setup:** [Ridiculously Easy AI Database Access via MCP](https://www.youtube.com/watch?v=DdU8Yvki3oA)
- **Core Stack — Chrome DevTools MCP Deep-Dive:** [Chrome DevTools MCP: Stop AI Writing Broken Code](https://www.youtube.com/watch?v=OhJfAZpu5Ss)
- **Windows Troubleshooting — Fixing MCP `spawn ENOENT`:** [Cursor AI: Fixing MCP Server 'spawn ENOENT' Crashing](https://www.youtube.com/watch?v=SASAAUOBsx0)
- **Architecture Context — Why Anti-Bots & Fingerprints Block Headless Bots:** [How Cloudflare Actually Identifies Bots And How to Fix It](https://www.youtube.com/watch?v=jqrdvNNWUW8)

---

## License

Released under the [MIT License](LICENSE).
