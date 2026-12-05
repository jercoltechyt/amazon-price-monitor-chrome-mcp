# Single-Prompt Autonomous Run (Paste into Antigravity, Claude Code, or Cursor)

> Prerequisite: Run `powershell -ExecutionPolicy Bypass -File scripts\launch_split_screen.ps1` once so Chrome (CDP 9222) and `localhost:3000` are open side by side.

```text
Check all active competitor SKUs from public.tracked_products via Supabase MCP.
For each SKU, open its URL in Chrome MCP, wait 3 to 5 seconds like a human, run scripts/extract_amazon_snippet.js inline via evaluate_script (never dump full page DOM or markdown), and insert the compact JSON into public.price_snapshots so the Postgres trigger fires alerts automatically.
```
