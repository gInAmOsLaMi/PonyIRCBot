use "files"
use "ini"
use "json"
use aslasql = "aslasql"
use "../commands"
use "../config"

actor DbMigrator is (aslasql.RowsNotify)
  """
  Migrates bot.ini, commands.ini, users.ini, games/*.ini, and Trebek JSON
  files into PostgreSQL on first run, then removes them from disk.

  Rewritten over aslasql/ponypq (replaces pg.Session + PreparedQuery).
  aslasql has no bind parameters, so user-supplied values are SQL-escaped at
  the call site (documented in aslasql's scope note). Each migration fires its
  queries fire-and-forget; once every migration has been fired,
  receiver.on_migration_done() is signalled.
  """
  var _db: aslasql.Database
  let _receiver: MigrationReceiver tag
  let _auth: FileAuth
  let _ini_path: String
  let _cmds_path: String
  let _games_dir: String

  new create(
    db: aslasql.Database,
    receiver: MigrationReceiver tag,
    auth: FileAuth,
    ini_path: String,
    cmds_path: String,
    games_dir: String)
  =>
    _db = db
    _receiver = receiver
    _auth = auth
    _ini_path = ini_path
    _cmds_path = cmds_path
    _games_dir = games_dir

  be run() =>
    _migrate_config()
    _migrate_commands()
    _migrate_users()
    _migrate_trivia_json(_games_dir + "/data/trivia.json")
    _migrate_twist_json(_games_dir + "/data/texttwist.json")
    _migrate_kaos_json(_games_dir + "/data/kaos.json")
    _migrate_monopoly_json(_games_dir + "/data/monopoly.json")
    _migrate_uno_json(_games_dir + "/data/uno.json")
    _migrate_trebek_json(_games_dir + "/data/some.json")
    _migrate_trebek_json(_games_dir + "/data/all.json")
    _migrate_duckhunt_json(_games_dir + "/data/duckhunt.json")
    _receiver.on_migration_done()
    _migrate_duckhunt_json(_games_dir + "/data/duckhunt.json")
    _receiver.on_migration_done()

  be on_rows(rows: aslasql.Rows val) =>
    None

  be on_query_error(message: String) =>
    None

  fun ref _migrate_config() =>
    try
      let cfg = ConfigLoader.load(_auth, _ini_path)?
      let sql: String =
        "INSERT INTO botconfig (id, host, port, nick, ident, realname, " +
        "channel, admin_channel, owner, owner_pass, welcome_msg, quit_msg, " +
        "version, debug) VALUES (1, " +
        _q(cfg.host) + ", " + _q(cfg.port) + ", " + _q(cfg.nick) + ", " +
        _q(cfg.ident) + ", " + _q(cfg.realname) + ", " +
        _q(cfg.channel) + ", " +
        _q(cfg.admin_channel) + ", " + _q(cfg.owner) + ", " +
        _q(cfg.owner_pass) + ", " + _q(cfg.welcome_msg) + ", " +
        _q(cfg.quit_msg) + ", " + _q(cfg.version) + ", " +
        (if cfg.debug then "true" else "false" end) + ") " +
        "ON CONFLICT (id) DO UPDATE SET " +
        "host=" + _q(cfg.host) + ", port=" + _q(cfg.port) + ", " +
        "nick=" + _q(cfg.nick) + ", ident=" + _q(cfg.ident) + ", " +
        "realname=" + _q(cfg.realname) + ", channel=" + _q(cfg.channel) + ", " +
        "admin_channel=" + _q(cfg.admin_channel) + ", owner=" +
        _q(cfg.owner) + ", " +
        "owner_pass=" + _q(cfg.owner_pass) + ", welcome_msg=" +
        _q(cfg.welcome_msg) + ", quit_msg=" + _q(cfg.quit_msg) + ", " +
        "version=" + _q(cfg.version) + ", debug=" +
        (if cfg.debug then "true" else "false" end)
      _db.query(sql, this)
      FilePath(_auth, _ini_path).remove()
    end

  fun ref _migrate_commands() =>
    try
      let cmds = CommandLoader.load(_auth, _cmds_path)?
      for (k, v) in cmds.pairs() do
        let sql: String =
          "INSERT INTO bot_commands (trigger, reply) VALUES (" +
          _q(k) + ", " + _q(v) +
          ") ON CONFLICT (trigger) DO UPDATE SET reply=" + _q(v)
        _db.query(sql, this)
      end
      FilePath(_auth, _cmds_path).remove()
    end

  fun ref _migrate_users() =>
    let upath = FilePath(_auth, "users.ini")
    if upath.exists() then
      let users = UserStore.load(_auth, "users.ini")
      for (u, pw) in users.pairs() do
        let sql: String =
          "INSERT INTO bot_users (username, password) VALUES (" +
          _q(u) + ", " + _q(pw) +
          ") ON CONFLICT (username) DO UPDATE SET password=" + _q(pw)
        _db.query(sql, this)
      end
      upath.remove()
    end

  fun ref _migrate_trivia_json(json_path: String) =>
    let jpath = FilePath(_auth, json_path)
    match OpenFile(jpath)
    | let file: File =>
      let raw: String val = file.read_string(file.size())
      file.dispose()

      let sql: String =
        "INSERT INTO game_trivia (question, answer) " +
        "SELECT " +
        "  elem->>'question', " +
        "  elem->>'answer' " +
        "FROM jsonb_array_elements(" + _q(raw) +
        "::jsonb->'questions') AS elem " +
        "WHERE elem->>'question' IS NOT NULL AND elem->>'answer' IS NOT NULL"
      _db.query(sql, this)
      jpath.remove()
    end

  fun ref _migrate_twist_json(json_path: String) =>
    let jpath = FilePath(_auth, json_path)
    match OpenFile(jpath)
    | let file: File =>
      let raw: String val = file.read_string(file.size())
      file.dispose()

      let sql: String =
        "INSERT INTO game_texttwist (letters, words_csv) " +
        "SELECT " +
        "  elem->>'letters', " +
        "  (SELECT string_agg(word, ',' ORDER BY word) FROM " +
        "jsonb_array_elements_text(elem->'words') AS word) " +
        "FROM jsonb_array_elements(" + _q(raw) +
        "::jsonb->'rounds') AS elem " +
        "WHERE elem->>'letters' IS NOT NULL AND elem->>'words' IS NOT NULL"
      _db.query(sql, this)
      jpath.remove()
    end

  fun ref _migrate_kaos_json(json_path: String) =>
    let jpath = FilePath(_auth, json_path)
    match OpenFile(jpath)
    | let file: File =>
      let raw: String val = file.read_string(file.size())
      file.dispose()

      let sql: String =
        "INSERT INTO game_kaos (topic, answers_csv) " +
        "SELECT " +
        "  elem->>'topic', " +
        "  (SELECT string_agg(answer, ',' ORDER BY answer) FROM " +
        "jsonb_array_elements_text(elem->'answers') AS answer) " +
        "FROM jsonb_array_elements(" + _q(raw) +
        "::jsonb->'categories') AS elem " +
        "WHERE elem->>'topic' IS NOT NULL AND elem->>'answers' IS NOT NULL"
      _db.query(sql, this)
      jpath.remove()
    end

  fun ref _migrate_monopoly_json(json_path: String) =>
    let jpath = FilePath(_auth, json_path)
    match OpenFile(jpath)
    | let file: File =>
      let raw: String val = file.read_string(file.size())
      file.dispose()

      // Migrate board
      let board_sql: String =
        "INSERT INTO game_monopoly (pos, name, price, rent) " +
        "SELECT " +
        "  (elem->>'pos')::int, " +
        "  elem->>'name', " +
        "  (elem->>'price')::bigint, " +
        "  (elem->>'rent')::bigint " +
        "FROM jsonb_array_elements(" + _q(raw) +
        "::jsonb->'board') AS elem " +
        "WHERE elem->>'pos' IS NOT NULL AND elem->>'name' IS NOT NULL " +
        "ON CONFLICT (pos) DO UPDATE SET " +
        "  name = EXCLUDED.name, " +
        "  price = EXCLUDED.price, " +
        "  rent = EXCLUDED.rent"
      _db.query(board_sql, this)

      // Migrate config
      let config_sql: String =
        "INSERT INTO game_monopoly_config (id, win_points) " +
        "SELECT 1, COALESCE((elem->>'win_points')::bigint, 30) " +
        "FROM jsonb_array_elements(" + _q(raw) +
        "::jsonb->'config') AS elem " +
        "ON CONFLICT (id) DO UPDATE SET win_points = EXCLUDED.win_points"
      _db.query(config_sql, this)
      jpath.remove()
    end

  fun ref _migrate_uno_json(json_path: String) =>
    let jpath = FilePath(_auth, json_path)
    match OpenFile(jpath)
    | let file: File =>
      let raw: String val = file.read_string(file.size())
      file.dispose()

      let sql: String =
        "INSERT INTO game_uno (id, start_cards, win_points, " +
        "colors_csv, values_csv) " +
        "SELECT " +
        "  1, " +
        "  COALESCE((elem->>'start_cards')::bigint, 5), " +
        "  COALESCE((elem->>'win_points')::bigint, 30), " +
        "  (SELECT string_agg(color, ',' ORDER BY color) FROM " +
        "jsonb_array_elements_text(elem->'colors') AS color), " +
        "  (SELECT string_agg(value, ',' ORDER BY value) FROM " +
        "jsonb_array_elements_text(elem->'values') AS value) " +
        "FROM jsonb_array_elements(" + _q(raw) +
        "::jsonb->'config') AS elem " +
        "ON CONFLICT (id) DO UPDATE SET " +
        "  start_cards = EXCLUDED.start_cards, " +
        "  win_points = EXCLUDED.win_points, " +
        "  colors_csv = EXCLUDED.colors_csv, " +
        "  values_csv = EXCLUDED.values_csv"
      _db.query(sql, this)
      jpath.remove()
    end

  fun ref _migrate_trebek_json(json_path: String) =>
    let jpath = FilePath(_auth, json_path)
    match OpenFile(jpath)
    | let file: File =>
      let raw: String val = file.read_string(file.size())
      file.dispose()

      let sql: String =
        "INSERT INTO game_trebek (category, value, question, answer) " +
        "SELECT " +
        "  COALESCE(elem->>'category', 'GENERAL'), " +
        "  COALESCE(NULLIF(regexp_replace(COALESCE(elem->>'value', ''), " +
        "'[^0-9]', '', 'g'), '')::bigint, 200), " +
        "  elem->>'question', " +
        "  elem->>'answer' " +
        "FROM jsonb_array_elements(" + _q(raw) +
        "::jsonb) AS elem " +
        "WHERE elem->>'question' IS NOT NULL AND elem->>'answer' IS NOT NULL"
      _db.query(sql, this)
      jpath.remove()
    end

  fun ref _migrate_trebek_ini(
    ini_path: String)
  ?
  =>
    let ipath = FilePath(_auth, ini_path)
    match OpenFile(ipath)
    | let file: File =>
      let parsed = IniParse(file.lines())?
      for (_, val_s) in parsed("clues")?.pairs() do
        let parts: Array[String] val = val_s.split("|")
        if parts.size() >= 4 then
          let cat = parts(0)?.clone()
          cat.strip()
          let val_s2 = parts(1)?.clone()
          val_s2.strip()
          let q = parts(2)?.clone()
          q.strip()
          let a = parts(3)?.clone()
          a.strip()
          let val_i = val_s2.i64()?
          let cat_v: String val = consume cat
          let q_v: String val = consume q
          let a_v: String val = consume a
          let sql: String =
            "INSERT INTO game_trebek (category, value, question, answer) " +
            "VALUES (" + _q(cat_v) + ", " + val_i.string() + ", " +
            _q(q_v) + ", " + _q(a_v) + ")"
          _db.query(sql, this)
        end
      end
      file.dispose()
      ipath.remove()
    end

  fun ref _migrate_duckhunt_json(json_path: String) =>
    let jpath = FilePath(_auth, json_path)
    match OpenFile(jpath)
    | let file: File =>
      let raw: String val = file.read_string(file.size())
      file.dispose()

      // Create table if not exists
      let create_sql: String =
        "CREATE TABLE IF NOT EXISTS game_duckhunt_config (" +
        "id SERIAL PRIMARY KEY, " +
        "name TEXT NOT NULL UNIQUE, " +
        "intro TEXT NOT NULL, " +
        "quack TEXT NOT NULL, " +
        "hit TEXT NOT NULL, " +
        "befriend TEXT NOT NULL, " +
        "miss TEXT NOT NULL, " +
        "early TEXT NOT NULL, " +
        "points BIGINT NOT NULL DEFAULT 15);"
      _db.query(create_sql, this)

      // Insert scenarios
      let sql: String =
        "INSERT INTO game_duckhunt_config (name, intro, quack, hit, " +
        "befriend, miss, early, points) " +
        "SELECT " +
        "  elem->>'name', " +
        "  elem->>'intro', " +
        "  elem->>'quack', " +
        "  elem->>'hit', " +
        "  elem->>'befriend', " +
        "  elem->>'miss', " +
        "  elem->>'early', " +
        "  COALESCE(NULLIF(regexp_replace(COALESCE(elem->>'points', ''), " +
        "'[^0-9]', '', 'g'), '')::bigint, 15) " +
        "FROM jsonb_array_elements(" + _q(raw) +
        "::jsonb->'scenarios') AS elem " +
        "WHERE elem->>'name' IS NOT NULL " +
        "ON CONFLICT (name) DO UPDATE SET " +
        "  intro = EXCLUDED.intro, " +
        "  quack = EXCLUDED.quack, " +
        "  hit = EXCLUDED.hit, " +
        "  befriend = EXCLUDED.befriend, " +
        "  miss = EXCLUDED.miss, " +
        "  early = EXCLUDED.early, " +
        "  points = EXCLUDED.points"
      _db.query(sql, this)
      jpath.remove()
    end

  // SQL string literal: single-quote and escape embedded quotes by doubling.
  // aslasql/ponypq has no bind parameters, so user-supplied values must be
  // escaped at the call site (documented in aslasql's scope note).
  fun box _q(s: String val): String =>
    let t = s.clone()
    t.replace("'", "''")
    "'" + consume t
