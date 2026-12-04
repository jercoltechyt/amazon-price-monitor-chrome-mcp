# Single-Prompt Autonomous Run (Paste into Antigravity, Claude Code, or Cursor)

```text
Launch scripts/launch_split_screen.ps1 so Chrome and localhost:3000 sit side by side.
Then query active SKUs from public.tracked_products via Supabase MCP.
For each product, open its URL in Chrome MCP, pause 3 to 5 seconds like a human, run scripts/extract_amazon_snippet.js via evaluate_script (never dump full page markdown or DOM), and insert the returned JSON into public.price_snapshots.
Let the Postgres trigger compute all price deltas and stock alerts automatically.
```
