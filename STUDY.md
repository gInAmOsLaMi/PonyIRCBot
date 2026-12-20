# PonyIRCBot — Connection Map & Study (STUDY.md)

Phase 1 of the senior-engineer study-then-fix mission. Workspace clone:
`/tmp/opencode/ircbot-study`, branch `study-fixes`. Original repo:
`gInAmOsLaMi/PonyIRCBot`. Partner's dir (`~/aslacradio/PonyIRCBot`) was
never touched. `_corral/`/`_repos/` treated read-only; upstream library
behavior is recorded here as findings, not edits.

## Method

Read every `.pony` entry point and its transitive `use` closure from
`main.pony`, plus `postgresql/`, `.github/workflows/`, `config/README.md`,
`README.md`, and the vendored `ponylang/postgres 0.16.0` library under
`_corral/` (especially `postgres/_query_state.pony`). Grep-based
zero-reference proof for deletions.

Toolchain (pinned): `ponyc 0.78.2`, `corral 0.9.2`, `pony-lint 0.78.2-custom`,
`PATH="$HOME/.local/share/ponyup/bin:$PATH"`, build:
`corral run -- ponyc -D openssl_3.0.x .`.

**Baseline:** full build exits 0. The only `pony-lint` failure is a
clone-directory-name artifact: the package is `ircbot_study` (because the
clone is named `ircbot-study`), so `pony-lint` looks for `ircbot_study.pony`
which doesn't exist. The real repo is cloned as `PonyIRCBot` and ships
`PonyIRCBot.pony`, which satisfies this rule. Not a real finding.

---

## Connection map

Each connection: endpoints with `path:line` citations, state, mismatch /
dead assumption found, and disposition (fixed / deleted / noted / not mine).

### 1. Postgres — host/port/db/user flow

Endpoints: `bot.ini [postgres]` → `main.pony` → `db/store.pony`
→ `pg.SessionConnectInfo` (`ServerConnectInfo` + `DatabaseConnectInfo`).

**main.pony**
- L39: `FileAuth(env.root)` — all file auth rooted at `env.root` (cwd).
- L35-38: defaults `ini_path="bot.ini"`, `cmds_path="commands.ini"`,
  `games_path="games"` — all relative to cwd.
- L45: `_bootstrap_pgpass(f_auth, ini_p, home)` reads `bot.ini` **`[postgres]`**
  section (L73): `host` L74, `port` L75, `dbname` L76, `user` L77,
  `password` L78; writes `~/.pgpass` (format `host:port:db:user:pass`,
  L80-85) with `chmod 0x180` (0600, L86).
- L47-48: `_read_pgpass(f_auth, home)` reads `~/.pgpass` and returns
  `(host, port, dbname, user, password)` from the **first** non-comment line
  with `>= 5` colon parts (L104-108) — it does **not** match against
  host/db/user, so it assumes the first line is the right one (dead
  assumption; works when only one entry exists).
- L111: fallback when no `~/.pgpass` / empty HOME:
  `("127.0.0.1", "5436", "ponyircbot", "postgres", "")`.
- L53-65: `DbStore(...)` constructed with `TCPConnectAuth(env.root)` (L55)
  and the pgpass-derived credentials.
- L49-51: prints `Connecting DB -> host:port db=... user=...` (note: password
  intentionally not printed).

**MISMATCH (M-1) — DB target naming.** The canonical bootstrap source of truth
is `postgresql/docker-init.sql`: it creates **database `ponyircbot_test`**
(L1) and **role `ponyircbot` / password `ponyircbot_test`** (L5-7).

Three competing values exist:
- `main.pony` L111 fallback: db=`ponyircbot`, user=`postgres`, pass=``.
- `docker-compose.yml` L9-12: `POSTGRES_USER=postgres`,
  `POSTGRES_PASSWORD=ponyircbot_test`, `POSTGRES_DB=ponyircbot`.
- `docker-init.sql` L1, L5-7: db=`ponyircbot_test`, role=`ponyircbot`,
  pass=`ponyircbot_test`.

The compose port mapping `127.0.0.1:5436:5432` (L14) matches the fallback
port `5436` — no port mismatch. The mismatch is db/user/pass naming, and
compose vs init.sql disagree with each other. With `POSTGRES_HOST_AUTH_METHOD:
trust` (compose L12), the password is not actually checked, but the dbname
and user still must exist.

- CI `ci-bot.ini` (generated in `.github/workflows/ci.yml` L125-149):
  `[postgres]` host=`postgres`, port=`5432`, dbname=`ponyircbot`, user=
  `postgres`, password=`smokepass` — mirrors compose, not init.sql. The
  `127.0.0.1:1` CI guard is in `[server]` port=1 (L135): IRC connects to a
  closed port so the bot cannot touch the real network. That guard is CI
  configuration, not code.

**store.pony**
- L56-60: `pg.ServerConnectInfo(net_auth, db_host, db_port where
  auth_requirement' = pg.AllowAnyAuth)` (L58) — **trust/password-agnostic
  auth assumption**; `pg.DatabaseConnectInfo(db_name, db_user, db_pass)` (L59);
  `pg.Session(server_info, db_info, this)` (L60).
- L62-77: `pg_session_authenticated` runs a **DO-block** bootstrap:
  `DO $$ BEGIN " + DbSchema.ddl() + " " + seed_cfg + " END $$;` (L74-77)
  against `pg.SimpleQuery`. The seed hardcodes IRC config values
  (`irc.underx.org`, `6667`, `PonyIRCBot`, `ponybot`, `#Cybergates`, ...)
  L69-73 — these come from the DO-block, not from `bot.ini`/config.
- L79-83: `pg_session_connection_failed` → `on_db_error("PostgreSQL connection
  failed.")` (reported, graceful).
- L487-493: `pg_query_failed` → `_query_mode = 0`,
  `on_db_error("PostgreSQL query error.")` (reported, graceful).
- L495-498: `close()` closes the session.

**KNOWN ISSUE (not mine, partner's parallel fix):** the fresh-DB bootstrap
DO-block (store.pony L74-77) is the known `_Unreachable()`/SIGILL-risk class
against the postgres library `postgres/_query_state.pony` (e.g.
`_SimpleQueryInFlight.on_command_complete` L115-154 uses
`match \exhaustive\ rd` on a row description that a DO-block does not
produce, hitting `_Unreachable()` L149/L153). **I do not touch**
`db/store.pony` bootstrap; the partner fixes it on `main` in parallel. I note
it and work around it by not depending on bootstrap behavior in my changes.

**db_admin.pony** (dedicated DB actor for the web dashboard):
- L84-89: same `AllowAnyAuth` connect; L91-98 session auth handlers.
- L425-431: `pg_query_failed` sets `_mode = 0` and **silently returns** — no
  `on_db_error`-style reporting (dropped error path; web admin writes just
  silently fail).

**Disposition:** M-1 fixed in Phase 2 (unify to `ponyircbot_test` /
`ponyircbot` / `ponyircbot_test` in `main.pony` fallback, `docker-compose.yml`,
CI `ci-bot.ini`, `docker-init.sql` made idempotent, docs aligned).

### 2. IRC — `[server]` ini → `irc/ircclient.pony`

Endpoints: `bot.ini [server]` (host/port) → stored in `botconfig` table →
`DbStore` → `IrcClient` → `TCPConnection.client`.

**main.pony:** IRC config does **not** come from `bot.ini` at runtime; it is
loaded from the `botconfig` table by `DbStore` and delivered to `Main` via
`on_db_ready` (L113-155), which builds `IrcClient` (L140-152) with `cfg`,
`cmds`, `users`, `game`, `db`, `_cmds_path`.

**MISMATCH (M-2) — config sections:** `main.pony` `_bootstrap_pgpass` reads
`[postgres]` for DB credentials, while `config/botconfig.pony`
`ConfigLoader.load` (db/db_migrator.pony L40) reads `[server]` and `[bot]`.
`bot.ini` therefore needs **three** sections (`[postgres]`, `[server]`, `[bot]`),
but this is never documented in one place. `config/README.md` only documents
`[server]`/`[bot]` fields (config/botconfig.pony L12-80) and omits `[postgres]`.

**irc/ircclient.pony**
- L10: `actor IrcClient is (TCPConnectionActor &
  ClientLifecycleEventReceiver & ChatSink)`.
- L15-30: fields incl. `_conn`, `_cfg`, `_db`, `_game`, `_send_queue`
  (max 100, L34).
- L36-65: constructor; L65 `TCPConnection.client(auth, _cfg.host,
  _cfg.port, "", this, this)` — **plaintext, no TLS/SSL context**; default
  port from config (README example `6667`).
- L67-68: `register_signal_handler` pushes to `_sig_handlers`.
- L108-110: `_on_connected` sends `NICK`/`USER`.
- L112-113: `_on_connection_failure(reason)` → **`None` (silently swallowed)**
  — dropped error path. No reconnect logic anywhere (on L112-113 or elsewhere):
  once the connection fails, the bot stays disconnected forever.
- L129-206: `_on_received` — PING/PONG (L137-138), `001` auto-join channel +
  admin_channel (L139-143), `366` welcome_msg (L144-153), privmsg parse via
  `IrcParser.privmsg` (L156), command routing `BotCommands.handle_parsed`
  (L160-198), `!reload` → `BotReload` (L261-269 in commands.pony),
  `!quit` → `BotQuit` (L271-279).
- L87-94: `_send_raw` calls `_conn.send(raw)` and **ignores the `SendResult`**
  (dropped error path; pre-connect sends fail as `SendErrorNotConnected` and
  are dropped).
- L250-251: `_on_closed()` → **`None` (silently swallowed)**.
- L115-122: `quit(reason)` — sends QUIT, closes conn, disposes input,
  disposes signal handlers; calls `_db.close()` (L118) but **not**
  `_admin_db.close()` (session leak on shutdown).

**commands/commands.pony**
- L39-56: `CommandLoader.load` reads `[replies]` section; `UserStore.load`/`save`
  `users.ini` `[users]` section.
- L109-333: `BotCommands.handle_parsed` — login/logout/adduser/deluser/users/
  help/reload/quit + INI trigger replies; `BotAction is (BotReply | BotQuit |
  BotReload | None)` (L37).

**Disposition:** M-2 fixed in Phase 2 (docs aligned; `[postgres]` added to
config docs). Error-path fix: `IrcClient._on_connection_failure` and
`_on_closed` now report via `_out.print` instead of silent swallow
(Phase 2). No reconnect added (out of scope; noted). `GameBotClient`
(`games/game_bot.pony`) `_on_connection_failure` L68-69 also `None` but has no
`OutStream` to report through — noted as a known limitation, not fixed.

### 3. Web portal — ports 8080/8081

Endpoints: `main.pony` `on_db_ready` → `WebPortal` → `hobby.Server` (8080) +
`livery.Listener` (8081) → `DbAdmin` (admin DB actor).

**web/web_server.pony**
- L9: `actor WebPortal is (hobby.ServerNotify & WebAdminReceiver)`.
- L18-24: `create(listen_auth, out, cfg, admin_db, http_port = "8080",
  live_port = "8081")`.
- L29-40: **Livery LiveView WebSocket listener** on `0.0.0.0:live_port`
  (8081), route `/live` → `ScoreboardLiveView` (L33-37), `livery.Listener`
  (L39-40).
- L44-111: **Hobby+Stallion HTTP server** on `0.0.0.0:http_port` (8080):
  `/`, `/login`, `/logout`, `/admin`, `/admin/save`, `/admin/delete`,
  `/admin/save_trebek`, `/admin/delete_trebek`; `\exhaustive\ app.build()`
  (L105) with `hobby.ConfigError` branch (L109-110).
- L113-114: `notify_score_changed()` → `admin_db.fetch_scoreboard(...)`
  (ScoreObserver callback from GameEngine).
- L122-126: `listening` (no-op) / `listen_failed` → prints reason.

**main.pony** L130: `WebPortal(listen_auth, _env.out, cfg, admin_db, "8080",
"8081")` — **wired from main**, not orphaned. Ports 8080/8081 are hardcoded
defaults here (not from ini/env).

**web/live_scores.pony** `ScoreboardLiveView` (livery LiveView) subscribes to
PubSub `scores` and renders HTML rows; `ScoreSocketBridge` (L67) is `WebScoreReceiver`.

**web/web.pony** — only `WebForm` primitive (form parsing + HTML escape); no
`WebPortal`. `web_server.pony` holds `WebPortal`.

**Doc inaccuracy:** `web/README.md` L14 says `web_server.pony` is
"(Not used — logic is in `web.pony`)". **False.** `WebPortal` lives in
`web_server.pony` and is used by `main.pony` L130. `web.pony` only provides
`WebForm`. Fixed in Phase 2.

**Disposition:** wired correctly; no mismatch. Doc fix only.

### 4. Actor wiring — main → Store / IrcClient / WebPortal / lifecycle / console

**main.pony `on_db_ready`** (L113-155) wires:
- `DbAdmin` (L126-128) → `_admin_db`, passed to `WebPortal` (L130) and
  `GameEngine`? No — GameEngine gets `db` (DbStore), not DbAdmin.
- `WebPortal` (L130) → `game.attach_score_observer(web)` L137 (WebPortal is a
  `ScoreObserver` via `notify_score_changed` L113 of web_server.pony).
- `GameEngine` (L132) → `game.attach_db(db)` L134,
  `db.attach_game_data_receiver(game)` L135,
  `game.attach_sink(bot)` L153,
  `game.set_trebek_clues` L133, `game.set_monopoly_win_points` L137.
- `IrcClient`/`bot` (L140-152) → receives `game` sink.
- `Lifecycle(sig_auth, bot, _env.out, _env.err)` L154 — `Lifecycle` is a
  **primitive** (lifecycle.pony L42), `Lifecycle.apply` registers SIGINT/SIGTERM
  `SignalHandler`s on the bot (L46-61). Not an actor; no orphan.

**games/game_engine.pony**
- L12: `actor GameEngine is (TimeoutReceiver & GameDataReceiver)`.
- L59-63: `attach_db`, `attach_score_observer` (setters, called from main).
- L71-73: `on_game_data_reloaded` (DbStore `reload_game_data` → store.pony L347
  → `receiver.on_game_data_reloaded` L483).
- L116-120: `!reloadgames` → `db.reload_game_data()` with `\exhaustive\ _db`
  match (L117).

**Orphans / dropped paths:**
- `console.pony` (`ConsoleNotify`/`ConsoleInput`) — **dead file, zero
  references** (see Deletions below). It was clearly intended to attach a
  stdin console to `env.input`, but `main.pony` passes `_env.input` directly
  to `IrcClient` (L146) and never uses `console.pony`. Wiring it would
  conflict (one `InputStream`, one notifier). Genuinely dead → delete.
- `DbAdmin` session never closed (`on_db_error` L157-161 closes only `_db`;
  `quit` L115-122 closes only `_db`) — session leak on shutdown. Fixed in
  Phase 2.
- `debug` field (config/botconfig.pony L24, parsed L80, stored in DB
  store.pony L68/L107/L128) — **never read by any behavior**; dead config
  key. Noted, not removed (removing touches schema/migrator/store; low value,
  out of scope).

**Disposition:** no orphan actors among live code; the only orphan is the dead
`console.pony` file (deleted in Phase 2).

### 5. File-path connections (ini/cmds/games data paths)

- `main.pony` L35-38: `bot.ini`, `commands.ini`, `games` — all **relative to
  `env.root`** (cwd) via `FileAuth(env.root)` L39. Running from another cwd
  breaks all of them unless `bot.ini`/`commands.ini`/`games/` are present
  there. No `--cwd` override or absolute-path fallback. Noted.
- `db/db_migrator.pony`: migrates `bot.ini` (L33-59), `commands.ini` (L60-79),
  `users.ini` (L81-100), and `games/data/{trivia,texttwist,kaos,monopoly,uno,
  some,all,duckhunt}.json` (L102-378) into PostgreSQL, then
  **`FilePath.remove()` deletes the source files** (bot.ini L58, commands.ini
  L78, users.ini L99, each json L125/L151/L177/L219/L252/L280/L310/L377).
  **Destructive one-time bootstrap:** after first run the `.ini`/`.json`
  sources are gone; state lives only in PostgreSQL. `ConfigLoader.load` for
  config migration requires `[server]`+`[bot]` sections (botconfig.pony L64-65).
- `games/game_types.pony` L47: `GameLoader.load(auth, dir = "games")` —
  fallback in-memory game data (3 trivia questions, 1 twist, 1 kaos) used only
  as `GameData(25, ...)` fallback default in store.pony L259 when PostgreSQL
  data is absent.

---

## Dead-code candidates (zero-reference proof)

| File / symbol | Evidence | Disposition |
|---|---|---|
| `console.pony` (`ConsoleNotify`, `ConsoleInput`) | Referenced only inside console.pony (L3, L72, L83). No `use "./console"` anywhere. Not in main's transitive closure. | **Delete** (Phase 2). |
| `debug` config key | Parsed (botconfig.pony L80) but never read in behavior. | Noted; not removed. |
| `web_server.pony` (claimed dead by web/README.md L14) | **Live**: defines `WebPortal`, used by main.pony L130. web/README claim is false. | Doc fix only. |

No `_Unreachable()` calls exist in-repo (grep: none). The one `_Unreachable`
SIGILL-risk class lives in the postgres library `_query_state.pony` on the
DO-block bootstrap path (partner's parallel fix; not mine).

---

## Disposition summary (Phase 1 → Phase 2)

| Connection | State | Mismatch / dead assumption | Fixed / deleted / noted |
|---|---|---|---|
| Postgres credentials | main → store → pg | M-1 db/user/pass vs `docker-init.sql` canonical (`ponyircbot_test`/`ponyircbot`/`ponyircbot_test`) | Fixed (Phase 2) |
| Postgres auth | `AllowAnyAuth` + trust | trust vs password assumption documented | Noted |
| Compose vs init.sql | compose `POSTGRES_DB=ponyircbot`/`user=postgres` | disagrees with init.sql `ponyircbot_test`/`ponyircbot` | Fixed (Phase 2) |
| CI db-smoke | ci-bot.ini mirrors compose | not aligned to canonical | Fixed (Phase 2) |
| IRC TLS | plaintext, port 6667 default | none configured | Noted |
| IRC reconnect | none; failure/closed silently swallowed | dropped error paths | Fixed reporting (Phase 2); no reconnect (out of scope) |
| IRC 127.0.0.1:1 guard | CI ci-bot.ini `[server] port=1` | config-only guard | Noted |
| Web portal 8080/8081 | wired from main | web/README false claim | Doc fixed (Phase 2) |
| Actor wiring | all live actors wired | console.pony dead; admin_db not closed | Deleted console.pony; close admin_db (Phase 2) |
| File paths | relative to cwd | breaks from other cwd | Noted |
| Config docs | config/README.md | omits `[postgres]`; loader usage claims main uses ConfigLoader (it doesn't) | Fixed (Phase 2) |

---

## Phase 2 plan (from this study)

1. `main.pony`: fallback db/user/pass → `ponyircbot_test`/`ponyircbot`/`ponyircbot_test`; close `_admin_db` in `on_db_error` and `quit`; `IrcClient._on_connection_failure`/`_on_closed` report via `_out.print`.
2. `docker-compose.yml`: `POSTGRES_DB=ponyircbot_test`, `POSTGRES_USER=ponyircbot`, `POSTGRES_PASSWORD=ponyircbot_test`.
3. `docker-init.sql`: idempotent `CREATE DATABASE` (`SELECT ... WHERE NOT EXISTS ... \gexec`) so it composes with `POSTGRES_DB`.
4. `.github/workflows/ci.yml` `ci-bot.ini` + service env + psql verification → canonical db/user/pass.
5. Delete `console.pony` (zero-ref proof above).
6. `config/README.md`: document `[postgres]` section; correct `ConfigLoader.load` usage claim (main loads config from DB, not directly).
7. `web/README.md`: correct `web_server.pony` usage claim.
8. `README.md` setup section: align to `ponyircbot_test`/`ponyircbot`.
9. Verify: `ponyc -D openssl_3.0.x .` exit 0; `pony-lint` changed files; no network-dependent tests.
