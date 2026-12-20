"""
Pure-Pony PostgreSQL storage, schema setup, and one-time INI/JSON bootstrap.
"""

use "collections"
use "../commands"
use "../config"
use "../games"

interface tag DbReadyReceiver
  be on_db_ready(
    cfg: BotConfig,
    cmds: CommandMap,
    users: Map[String, String] val,
    game_data: GameData,
    trebek_clues: Array[TrebekClue] val,
    monopoly_win_points: U64)
  be on_db_error(msg: String)

interface tag GameDataReceiver
  be on_game_data_reloaded(game_data: GameData)

// Signalled by DbMigrator once all ini/json seed data has been fired into the
// database. DbStore then proceeds to load botconfig (step 2).
interface tag MigrationReceiver
  be on_migration_done()
