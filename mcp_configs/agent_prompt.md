# Single-Prompt Autonomous Run (Paste into Antigravity, Claude Code, or Cursor)

```text
Launch `powershell -ExecutionPolicy Bypass -File scripts/launch_split_screen.ps1 -KeepAlive` as a persistent background/daemon process so both visible Windows 11 split-screen windows (Chrome on the left and localhost:3000 on the right) stay open on screen.
Then query active SKUs from public.tracked_products via Supabase MCP.
For each product, open its URL in Chrome MCP, pause 3 to 5 seconds like a human, read scripts/extract_amazon_snippet.js and execute its function inline via Chrome MCP evaluate_script (never dump full page markdown or DOM), and insert the returned JSON into public.price_snapshots.
Let the Postgres trigger compute all price deltas and stock alerts automatically.
```
