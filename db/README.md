# `db/` Package — Pure-Pony PostgreSQL 18 Storage & Bootstrap

This package manages the asynchronous PostgreSQL connection via **`ponylang/postgres`** (`use pg = "postgres"`), creates all 9 bot and game tables automatically, migrates all `.ini` files and Trebek `.json` datasets on first run, deletes the migrated files from disk, and executes live `JSONB` score updates and leaderboard queries.

## Files in This Package

| File | Purpose |
| :--- | :--- |
| **`db.pony`** | Package docstring and `DbReadyReceiver` callback interface. |
| **`db_schema.pony`** | `DbSchema` primitive containing the `CREATE TABLE IF NOT EXISTS` SQL definitions for all 9 tables. |
| **`db_migrator.pony`** | `DbMigrator` primitive that imports all `.ini` files and bulk-loads `games/some.json` / `all.json` via PostgreSQL `jsonb_array_elements()`, then deletes the source files. |
| **`store.pony`** | `DbStore` actor managing the PostgreSQL session, startup state loading, `add_score_json` (`JSONB` per-game breakdown), `query_score` (`!score`), and `query_top` (`!top`). |

## Database Schema (`db_schema.pony`)

| Table | Primary Key | Columns | Purpose |
| :--- | :--- | :--- | :--- |
| **`bot_config`** | `id` (`1`) | `host`, `port`, `nick`, `ident`, `realname`, `channel`, `admin_channel`, `owner`, `owner_pass`, `welcome_msg`, `quit_msg`, `version`, `debug` | Core IRC connection, channels, and owner credentials. |
| **`bot_users`** | `username` | `password` | Registered bot accounts managed by `!adduser` / `!deluser`. |
| **`bot_commands`** | `trigger` | `reply` | Custom chat triggers and reply templates. |
| **`game_trivia`** | `question` | `answer` | Trivia Q&A dataset. |
| **`game_trebek`** | `id` (`SERIAL`) | `category`, `value`, `question`, `answer` | Jeopardy clues imported from `epitron/trebek` JSON. |
| **`game_texttwist`** | `letters` | `words_csv` | Text Twist scrambled letters and valid words. |
| **`game_kaos`** | `topic` | `answers_csv` | KAOS categories and accepted answers. |
| **`game_monopoly`** | `pos` | `name`, `price`, `rent` | Cebu-themed Monopoly board tiles. |
| **`game_scores`** | `player` | `points`, `breakdown` (`JSONB`), `updated_at` | Persistent player points and per-game score breakdown. |
