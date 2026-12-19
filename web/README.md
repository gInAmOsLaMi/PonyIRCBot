# `web/` Package — Pure-Pony Web Dashboard & LiveView Scoreboard

This package provides a web-based dashboard for PonyIRCBot using pure Pony libraries:
- **hobby** — HTTP server framework
- **stallion** — HTTP request/response handling
- **livery** — LiveView WebSocket framework for real-time updates

## Files in This Package

| File | Purpose |
|------|---------|
| **`web.pony`** | `WebForm` primitive: form parsing + HTML escaping (used by `web_server.pony`) |
| **`web_html.pony`** | `WebHtml` primitive rendering dark-mode HTML pages for public scoreboard, admin login, and game editor |
| **`web_server.pony`** | `WebPortal` actor: starts hobby/stallion HTTP server (port 8080) and livery LiveView WebSocket (port 8081). Used by `main.pony` (`main.pony` L130). |
| **`live_scores.pony`** | `ScoreboardLiveView` (livery LiveView) for real-time public scoreboard via WebSocket PubSub |

## Architecture

```
WebPortal (actor)
├── hobby/stallion HTTP Server (port 8080)
│   ├── GET  /           → Public LiveView scoreboard
│   ├── GET  /login      → Admin login page
│   ├── POST /login      → Password authentication (cookie-based)
│   ├── GET  /logout     → Clear auth cookie
│   ├── GET  /admin      → Admin game editor (tabs: trivia, trebek, twist, kaos, monopoly, uno)
│   ├── POST /admin/save → Save game data (trivia, trebek, twist, kaos, monopoly, uno)
│   └── POST /admin/delete → Delete game data
└── livery LiveView WebSocket (port 8081)
    └── /live → ScoreboardLiveView (real-time leaderboard via PubSub)
```

## Data Flow

1. **Public Scoreboard**: `DbAdmin` → `fetch_scoreboard` → `ScoreSocketBridge` → `PubSub.publish("scores")` → LiveView clients
2. **Admin CRUD**: HTTP POST → `AdminAsyncHandler` → `DbAdmin` (save/delete) → `fetch_admin_data` → HTML response
3. **Authentication**: Cookie-based (`pony_auth=<owner_pass>`), HttpOnly, validated in `AdminAsyncHandler._is_authed()`

## Games Integration

Admin tabs cover all 7 games from GAMES.md:
- Trivia, Trebek, Text Twist, KAOS, Monopoly, UNO
- Duck Hunt has no admin config (simple timing game)

## Styling Conventions

- Dark mode: `#020617` background, `#e2e8f0` text
- Cards: `#0f172a` background, `#1e293b` border
- Buttons: `#2563eb` primary, `#dc2626` danger
- System UI font stack, responsive layout (max-width 960px)
- No external CSS/JS libraries — pure Pony + inline `<style>`/`<script>`

## Constraints (pony-skills)

- No external CSS/JS libraries or frameworks
- Pure Pony stdlib + hobby/stallion/livery only
- Follow pony-prose for all text content
- No truncated code or placeholders