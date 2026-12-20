# Status

Pony IRCBot is beta quality that will change frequently. Expect breaking changes. That said, you should feel comfortable using it.

# PonyIRCBot

An asynchronous, capability-secure IRC bot written in **Pony** (`0.78.2+`), powered by a pure-Pony **PostgreSQL 18** backend (`ponylang/postgres`) with automatic `~/.pgpass` (`0600`) generation, one-time `.ini`/`.json` bootstrap and auto-deletion, password-based PM authentication, an admin audit channel, and a multi-bot 7-game IRC engine.

## Project Structure

```text
PonyIRCBot/
├── PonyIRCBot.pony          # Root module docstring (required by pony-lint)
├── main.pony                # Entry point: generates ~/.pgpass (0600), connects DbStore, spawns IRC & Game actors
├── lifecycle.pony           # OS signal listeners (SIGINT / SIGTERM) for graceful IRC QUIT
├── corral.json              # Corral dependency manifest (ponylang/postgres)
├── GAMES.md                 # Player's guide and command list for all 7 IRC games
├── README.md                # Project overview, setup, and usage guide
├── config/
│   ├── botconfig.pony       # Immutable BotConfig model and strict ConfigLoader
│   └── README.md            # Documentation for config/
├── db/
│   ├── db.pony              # Package docstring & DbReadyReceiver interface
│   ├── db_schema.pony       # PostgreSQL 18 table creation DDL (9 tables with JSONB score breakdown)
│   ├── db_migrator.pony     # One-time INI & Trebek JSON -> PostgreSQL 18 bulk migration & file deletion
│   ├── store.pony           # DbStore actor for session lifecycle, JSONB score updates & leaderboard queries
│   └── README.md            # Documentation for db/
├── commands/
│   ├── commands.pony        # IrcParser, CommandLoader, UserStore, and BotCommands router
│   └── README.md            # Documentation for commands/
├── games/
│   ├── games.pony           # Package docstring for games/
│   ├── game_types.pony      # GameLoader, models, ChatSink, and round timer notifications
│   ├── game_bot.pony        # Ephemeral IRC client actor (Pony<GameName>) spawned per active game
│   ├── game_engine.pony     # Main GameEngine coordinator (dual-game pairing, 3-strike auto-off & DB sync)
│   ├── game_trivia.pony     # Trivia game logic
│   ├── game_trebek.pony     # Pony port of epitron/trebek (Jeopardy categories, dollar values, hints, !next)
│   ├── game_duckhunt.pony   # Duck Hunt game logic
│   ├── game_twist.pony      # Text Twist game logic
│   ├── game_kaos.pony       # KAOS rapid-fire category game logic
│   ├── game_uno.pony        # Multiplayer UNO card game logic
│   ├── game_monopoly.pony   # Cebu-themed Monopoly board game logic
│   └── README.md            # Documentation for games/
└── irc/
    ├── irc.pony             # Package docstring for irc/
    ├── ircclient.pony       # Silent IrcClient TCP actor with backpressure queue, admin logs & DB sync
    └── README.md            # Documentation for irc/
```

## Architecture & Data Flow

```text
   bot.ini + commands.ini + users.ini + games/*.ini + games/*.json (First Run Only — Auto-Deleted)
      │
      ├──► ~/.pgpass (chmod 0600)
      ▼
  db/store.pony ◄────► PostgreSQL 18 (9 tables + JSONB live score tracking)
      │
      ▼ (on_db_ready)
  main.pony ─────────► games/game_engine.pony ──► Spawns up to 2 Pony<GameName> bots
      │                        ▲
      ▼                        │ ChatSink
  irc/ircclient.pony ◄─────────┘
      ▲
      │
  lifecycle.pony (SIGINT / SIGTERM)
```

## Prerequisites

* **Pony Compiler (`ponyc`)**: Tested on `0.78.2`
* **Corral (`corral`)**: Pony dependency manager (for `ponylang/postgres`)
* **PostgreSQL**: PostgreSQL `14+` (`18` recommended for native `jsonb_array_elements` bulk import)
* **OpenSSL**: `3.0.x` or `3.5.x` development headers
* **`pony-lint`** *(optional)*: For checking official Pony style and docstring rules

## Setup, Build & Run

1. **Create the PostgreSQL database** (canonical target: `postgresql/docker-init.sql`):
   ```bash
   sudo -u postgres psql -c "CREATE ROLE ponyircbot WITH LOGIN SUPERUSER PASSWORD 'ponyircbot_test';"
   sudo -u postgres psql -c "CREATE DATABASE ponyircbot_test OWNER ponyircbot;"
   ```

2. **Fetch dependencies and compile**:
   ```bash
   corral fetch
   corral run -- ponyc -D openssl_3.0.x .
   ```

3. **First Run (Generates `~/.pgpass`, migrates all `.ini`/`.json` files to PostgreSQL, and deletes them)**:
   Ensure `bot.ini` (with the `[postgres]` section), `commands.ini`, `games/*.ini`, and `games/some.json` (or `all.json`) are in place, then launch cleanly without exposing credentials in `ps x`:
   ```bash
   nohup ./PonyIRCBot >/dev/null 2>&1 &
   ```
   On startup, the bot writes `~/.pgpass` with `0600` permissions, imports all `.ini` and Trebek `.json` datasets into PostgreSQL, and removes the migrated files from disk. All subsequent runs authenticate via `~/.pgpass` and load state directly from PostgreSQL.

4. **Check or Stop Process**:
   * Check running bot: `pgrep -a PonyIRCBot`
   * Stop via IRC (when logged in): send `!quit`
   * Stop via terminal: `pkill PonyIRCBot` (triggers `SIGTERM` clean IRC `QUIT`)

## Commands Quick Reference

### Authentication & Admin (`commands/`)
* **Owner Login (PM only):** `/msg PonyIRCBot !login <owner_pass>`
* **User Login (PM only):** `/msg PonyIRCBot !login <username> <password>`
* **User Management (Owner only, synced to PostgreSQL):** `!adduser <username> <password>`, `!deluser <username>`, `!users`
* **Bot Control (Authenticated):** `!reload`, `!quit`, `!logout`
* **General:** `!help [cmd]`

### IRC Games (`games/` — see [GAMES.md](GAMES.md))
* **Always-On Main Bot Commands:** `!games`, `!score`, `!top`, `!stop <game>`, `!stopgame`
* **Plain-Text Games (Max 1 active):** `!trivia` (`PonyTrivia`), `!trebek` (`PonyTrebek` + `!next`), `!texttwist` (`PonyTwist`), `!kaos` (`PonyKaos`)
* **Command-Driven Games:** `!duckhunt` (`PonyDuckHunt`: `!bang` / `!bef`), `!uno` (`PonyUno`: `!join`, `!startuno`, `!play`, `!draw`, PM `!hand`), `!monopoly` (`PonyMonopoly`: `!join`, `!startmono`, `!roll`, `!buy`, `!cash`)
