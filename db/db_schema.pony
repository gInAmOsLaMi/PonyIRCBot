primitive DbSchema
  """
  Defines PostgreSQL table creation DDL for PonyIRCBot.
  """
  fun ddl(): String =>
    "CREATE TABLE IF NOT EXISTS bot_config (" +
    "id INT PRIMARY KEY DEFAULT 1, " +
    "host TEXT NOT NULL, port TEXT NOT NULL, nick TEXT NOT NULL, " +
    "ident TEXT NOT NULL, realname TEXT NOT NULL, channel TEXT NOT NULL, " +
    "admin_channel TEXT NOT NULL, owner TEXT NOT NULL, " +
    "owner_pass TEXT NOT NULL, welcome_msg TEXT NOT NULL, " +
    "quit_msg TEXT NOT NULL, version TEXT NOT NULL, debug BOOLEAN NOT NULL);" +
    "CREATE TABLE IF NOT EXISTS bot_users (" +
    "username TEXT PRIMARY KEY, password TEXT NOT NULL);" +
    "CREATE TABLE IF NOT EXISTS bot_commands (" +
    "trigger TEXT PRIMARY KEY, reply TEXT NOT NULL);" +
    "CREATE TABLE IF NOT EXISTS game_trivia (" +
    "question TEXT PRIMARY KEY, answer TEXT NOT NULL);" +
    "CREATE TABLE IF NOT EXISTS game_trebek (" +
    "id SERIAL PRIMARY KEY, category TEXT NOT NULL, " +
    "value BIGINT NOT NULL DEFAULT 200, question TEXT NOT NULL, " +
    "answer TEXT NOT NULL);" +
    "CREATE TABLE IF NOT EXISTS game_texttwist (" +
    "letters TEXT PRIMARY KEY, words_csv TEXT NOT NULL);" +
    "CREATE TABLE IF NOT EXISTS game_kaos (" +
    "topic TEXT PRIMARY KEY, answers_csv TEXT NOT NULL);" +
    "CREATE TABLE IF NOT EXISTS game_monopoly (" +
    "pos INT PRIMARY KEY, name TEXT NOT NULL, price BIGINT NOT NULL, rent BIGINT NOT NULL);" +
    "CREATE TABLE IF NOT EXISTS game_monopoly_config (" +
    "id INT PRIMARY KEY DEFAULT 1, " +
    "win_points BIGINT NOT NULL DEFAULT 30);" +
    "INSERT INTO game_monopoly_config (id) VALUES (1) ON CONFLICT (id) DO NOTHING;" +
    "CREATE TABLE IF NOT EXISTS game_duckhunt_config (" +
    "id SERIAL PRIMARY KEY, " +
    "name TEXT NOT NULL UNIQUE, " +
    "intro TEXT NOT NULL, " +
    "quack TEXT NOT NULL, " +
    "hit TEXT NOT NULL, " +
    "befriend TEXT NOT NULL, " +
    "miss TEXT NOT NULL, " +
    "early TEXT NOT NULL, " +
    "points BIGINT NOT NULL DEFAULT 15);" +
    "CREATE TABLE IF NOT EXISTS game_uno (" +
    "id INT PRIMARY KEY DEFAULT 1, " +
    "start_cards BIGINT NOT NULL DEFAULT 5, " +
    "win_points BIGINT NOT NULL DEFAULT 30, " +
    "colors_csv TEXT NOT NULL DEFAULT 'RED,BLUE,GREEN,YELLOW', " +
    "values_csv TEXT NOT NULL DEFAULT '0,1,2,3,4,5,6,7,8,9,SKIP,REVERSE,+2');" +
    "INSERT INTO game_uno (id) VALUES (1) ON CONFLICT (id) DO NOTHING;" +
    "CREATE TABLE IF NOT EXISTS game_scores (" +
    "player TEXT PRIMARY KEY, " +
    "points BIGINT NOT NULL DEFAULT 0, " +
    "breakdown JSONB NOT NULL DEFAULT '{}'::jsonb, " +
    "updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW());"
