# MT5 Read-Only Bridge for macOS

The MT5 desktop terminal remains the only place where you sign in. The
`TradePilotReadOnly.mq5` Expert Advisor (EA) sends account, market, chart,
position, and recent-deal snapshots to this local FastAPI service. The web app
can read those snapshots but cannot place, edit, or close trades.

The EA and API use separate bearer tokens:

- `MT5_PUSH_TOKEN`: used only by the EA to upload snapshots and fetch dashboard
  settings.
- `MT5_API_TOKEN`: used by the dashboard to read snapshots and update settings.

Do not put either token in source code or commit it. The web app keeps its
read token in memory only. Do not enter your MT5 password in the web app.

## 1. Start the API on your Mac

Open Terminal and run:

```zsh
cd "$HOME/Documents/dự án mới/web_trader/backend"
python3 -m venv .venv
.venv/bin/python -m pip install -r requirements.txt
export MT5_API_TOKEN="$("$PWD/.venv/bin/python" -c 'import secrets; print(secrets.token_urlsafe(32))')"
export MT5_PUSH_TOKEN="$("$PWD/.venv/bin/python" -c 'import secrets; print(secrets.token_urlsafe(32))')"
export MT5_ALLOWED_ORIGINS="http://localhost:5173"
.venv/bin/python -m uvicorn app:app --host 127.0.0.1 --port 8000
```

Keep this Terminal window open. Copy the generated `MT5_API_TOKEN` and
`MT5_PUSH_TOKEN` values somewhere private for the next steps. If you close the
terminal, generate both tokens again before restarting the API.

## 2. Install and start the MT5 Expert Advisor

1. Sign in to the desired Demo or Real account in the MT5 desktop terminal.
2. Open MetaEditor from MT5 and open
   `backend/TradePilotReadOnly.mq5`.
3. Compile it, then in MT5 open **Tools → Options → Expert Advisors** and add
   `http://127.0.0.1:8000` to the allowed WebRequest URLs.
4. Attach **TradePilotReadOnly** to a chart. In its Inputs, set `InpPushToken`
   to the private `MT5_PUSH_TOKEN` generated above. Leave
   `InpApiBaseUrl` as `http://127.0.0.1:8000`.
5. Enable algorithmic trading/Expert Advisors in MT5. The EA only reads
   account and market data; it contains no trade-send, modify, or close calls.

The EA uses the selected symbols and chart timeframe configured by the
dashboard. Keep the EA attached and the terminal running. `WebRequest` is
synchronous and requires the URL allowlist entry.

## 3. Open the dashboard on the iPhone

The web dashboard can be deployed as a static Cloudflare Worker with Wrangler
assets. The API and MT5 EA must stay on the Mac because that is where the MT5
terminal runs.

1. In Cloudflare Workers Builds, set the project root directory to `app`, build
   command to `npm run build`, and deploy command to `npx wrangler deploy`. The
   [`../app/wrangler.jsonc`](../app/wrangler.jsonc) file serves the generated
   `dist/` folder. Do not run Wrangler from `backend/` or deploy FastAPI as a
   Worker.
2. Install Tailscale on the Mac and iPhone and sign both into the same private
   tailnet. Configure Tailscale Serve (or an equivalent private HTTPS VPN
   proxy) to forward HTTPS requests to the Mac's local API at
   `http://127.0.0.1:8000`. Do not bind FastAPI to `0.0.0.0` or make the API
   public.
3. Use the Cloudflare dashboard's exact HTTPS origin in `MT5_ALLOWED_ORIGINS`
   on the Mac, for example
   `https://tradepilot-dashboard.<your-worker-subdomain>.workers.dev`.
   Include `http://localhost:5173` as a second value if you also use local
   Vite. Restart FastAPI after changing this variable.
4. Open the deployed HTTPS dashboard in Safari on the iPhone. In **Tài khoản
   MT5**, enter the private Tailscale HTTPS address for the Mac API and the
   `MT5_API_TOKEN`. Keep the iPhone connected to the same tailnet. The browser
   sends requests directly to the private Mac API; account snapshots are not
   stored by the Cloudflare static frontend.

## 4. Run the web app locally

In another Terminal window:

```zsh
cd "$HOME/Documents/dự án mới/web_trader/app"
npm run dev
```

Open the displayed local Vite URL, select **Tài khoản MT5**, use API URL
`http://127.0.0.1:8000`, and enter the private `MT5_API_TOKEN`. Select Demo or
Real to match the account currently signed in to MT5. Account-mode mismatches
and stale/missing EA snapshots are reported rather than shown as live data.

## API endpoints

- `GET /health` — API and recent EA-push status; no secret values are returned.
- `POST /api/mt5/push` — authenticated EA snapshot upload.
- `GET /api/mt5/ea-config` — authenticated dashboard settings for the EA.
- `POST /api/mt5/config` — authenticated dashboard settings update.
- `GET /api/mt5/dashboard?mode=demo|real` — authenticated current snapshot.
- `POST /api/mt5/connect?mode=demo|real` — authenticated snapshot check.
- `POST /api/mt5/logout` — clear cached dashboard data only; it does not log the
  terminal out.

Snapshots are stored in memory and expire after 12 seconds without an EA push.
The API binds to loopback by default. Do not expose it directly to the public
internet; remote access requires a private, authenticated HTTPS/VPN setup.

The dashboard is read-only. No AI strategy, automated order entry, or promise
of profit is implemented.
