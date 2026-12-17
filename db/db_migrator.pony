use "files"
use "ini"
use "json"
use pg = "postgres"
use "../commands"
use "../config"

primitive DbMigrator
  """
  Migrates bot.ini, commands.ini, users.ini, games/*.ini, and Trebek JSON
  files into PostgreSQL on first run, then removes them from disk.
  """
  fun run(
    session: pg.Session,
    receiver: pg.ResultReceiver tag,
    auth: FileAuth,
    ini_path: String,
    cmds_path: String,
    games_dir: String)
  =>
    _migrate_config(session, receiver, auth, ini_path)
    _migrate_commands(session, receiver, auth, cmds_path)
    _migrate_users(session, receiver, auth)
    _migrate_trivia_json(session, receiver, auth, games_dir + "/data/trivia.json")
    _migrate_twist_json(session, receiver, auth, games_dir + "/data/texttwist.json")
    _migrate_kaos_json(session, receiver, auth, games_dir + "/data/kaos.json")
    _migrate_monopoly_json(session, receiver, auth, games_dir + "/data/monopoly.json")
    _migrate_uno_json(session, receiver, auth, games_dir + "/data/uno.json")
    _migrate_trebek_json(session, receiver, auth, games_dir + "/data/some.json")
    _migrate_trebek_json(session, receiver, auth, games_dir + "/data/all.json")
    _migrate_duckhunt_json(session, receiver, auth, games_dir + "/data/duckhunt.json")

  fun _migrate_config(
    session: pg.Session,
    receiver: pg.ResultReceiver tag,
    auth: FileAuth,
    ini_path: String)
  =>
    try
      let cfg = ConfigLoader.load(auth, ini_path)?
      let sql: String =
        "INSERT INTO bot_config (id, host, port, nick, ident, realname, " +
        "channel, admin_channel, owner, owner_pass, welcome_msg, quit_msg, " +
        "version, debug) VALUES (1, $1, $2, $3, $4, $5, $6, $7, $8, $9, " +
        "$10, $11, $12, $13) ON CONFLICT (id) DO UPDATE SET " +
        "host=$1, port=$2, nick=$3, ident=$4, realname=$5, channel=$6, " +
        "admin_channel=$7, owner=$8, owner_pass=$9, welcome_msg=$10, " +
        "quit_msg=$11, version=$12, debug=$13"
      let params: Array[pg.FieldDataTypes] val =
        recover val
          [ as pg.FieldDataTypes:
            cfg.host; cfg.port; cfg.nick; cfg.ident; cfg.realname
            cfg.channel; cfg.admin_channel; cfg.owner; cfg.owner_pass
            cfg.welcome_msg; cfg.quit_msg; cfg.version; cfg.debug
          ]
        end
      session.execute(pg.PreparedQuery(sql, params), receiver)
      FilePath(auth, ini_path).remove()
    end
  fun _migrate_commands(
    session: pg.Session,
    receiver: pg.ResultReceiver tag,
    auth: FileAuth,
    cmds_path: String)
  =>
    try
      let cmds = CommandLoader.load(auth, cmds_path)?
      for (k, v) in cmds.pairs() do
        let p: Array[pg.FieldDataTypes] val =
          recover val [ as pg.FieldDataTypes: k; v ] end
        session.execute(
          pg.PreparedQuery(
            "INSERT INTO bot_commands (trigger, reply) VALUES ($1, $2) " +
            "ON CONFLICT (trigger) DO UPDATE SET reply=$2",
            p),
          receiver)
      end
      FilePath(auth, cmds_path).remove()
    end

  fun _migrate_users(
    session: pg.Session,
    receiver: pg.ResultReceiver tag,
    auth: FileAuth)
  =>
    let upath = FilePath(auth, "users.ini")
    if upath.exists() then
      let users = UserStore.load(auth, "users.ini")
      for (u, pw) in users.pairs() do
        let p: Array[pg.FieldDataTypes] val =
          recover val [ as pg.FieldDataTypes: u; pw ] end
        session.execute(
          pg.PreparedQuery(
            "INSERT INTO bot_users (username, password) VALUES ($1, $2) " +
            "ON CONFLICT (username) DO UPDATE SET password=$2",
            p),
          receiver)
      end
      upath.remove()
    end

  fun _migrate_trivia_json(
    session: pg.Session,
    receiver: pg.ResultReceiver tag,
    auth: FileAuth,
    json_path: String)
  =>
    let jpath = FilePath(auth, json_path)
    match OpenFile(jpath)
    | let file: File =>
      let raw: String val = file.read_string(file.size())
      file.dispose()

      let sql: String =
        "INSERT INTO game_trivia (question, answer) " +
        "SELECT " +
        "  elem->>'question', " +
        "  elem->>'answer' " +
        "FROM jsonb_array_elements($1::jsonb->'questions') AS elem " +
        "WHERE elem->>'question' IS NOT NULL AND elem->>'answer' IS NOT NULL"

      let p: Array[pg.FieldDataTypes] val =
        recover val [ as pg.FieldDataTypes: raw ] end
      session.execute(pg.PreparedQuery(sql, p), receiver)
      jpath.remove()
    end

  fun _migrate_twist_json(
    session: pg.Session,
    receiver: pg.ResultReceiver tag,
    auth: FileAuth,
    json_path: String)
  =>
    let jpath = FilePath(auth, json_path)
    match OpenFile(jpath)
    | let file: File =>
      let raw: String val = file.read_string(file.size())
      file.dispose()

      let sql: String =
        "INSERT INTO game_texttwist (letters, words_csv) " +
        "SELECT " +
        "  elem->>'letters', " +
        "  (SELECT string_agg(word, ',' ORDER BY word) FROM jsonb_array_elements_text(elem->'words') AS word) " +
        "FROM jsonb_array_elements($1::jsonb->'rounds') AS elem " +
        "WHERE elem->>'letters' IS NOT NULL AND elem->>'words' IS NOT NULL"

      let p: Array[pg.FieldDataTypes] val =
        recover val [ as pg.FieldDataTypes: raw ] end
      session.execute(pg.PreparedQuery(sql, p), receiver)
      jpath.remove()
    end

  fun _migrate_kaos_json(
    session: pg.Session,
    receiver: pg.ResultReceiver tag,
    auth: FileAuth,
    json_path: String)
  =>
    let jpath = FilePath(auth, json_path)
    match OpenFile(jpath)
    | let file: File =>
      let raw: String val = file.read_string(file.size())
      file.dispose()

      let sql: String =
        "INSERT INTO game_kaos (topic, answers_csv) " +
        "SELECT " +
        "  elem->>'topic', " +
        "  (SELECT string_agg(answer, ',' ORDER BY answer) FROM jsonb_array_elements_text(elem->'answers') AS answer) " +
        "FROM jsonb_array_elements($1::jsonb->'categories') AS elem " +
        "WHERE elem->>'topic' IS NOT NULL AND elem->>'answers' IS NOT NULL"

      let p: Array[pg.FieldDataTypes] val =
        recover val [ as pg.FieldDataTypes: raw ] end
      session.execute(pg.PreparedQuery(sql, p), receiver)
      jpath.remove()
    end

  fun _migrate_monopoly_json(
    session: pg.Session,
    receiver: pg.ResultReceiver tag,
    auth: FileAuth,
    json_path: String)
  =>
    let jpath = FilePath(auth, json_path)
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
        "FROM jsonb_array_elements($1::jsonb->'board') AS elem " +
        "WHERE elem->>'pos' IS NOT NULL AND elem->>'name' IS NOT NULL " +
        "ON CONFLICT (pos) DO UPDATE SET " +
        "  name = EXCLUDED.name, " +
        "  price = EXCLUDED.price, " +
        "  rent = EXCLUDED.rent"

      let p: Array[pg.FieldDataTypes] val =
        recover val [ as pg.FieldDataTypes: raw ] end
      session.execute(pg.PreparedQuery(board_sql, p), receiver)

      // Migrate config
      let config_sql: String =
        "INSERT INTO game_monopoly_config (id, win_points) " +
        "SELECT 1, COALESCE((elem->>'win_points')::bigint, 30) " +
        "FROM jsonb_array_elements($1::jsonb->'config') AS elem " +
        "ON CONFLICT (id) DO UPDATE SET win_points = EXCLUDED.win_points"

      session.execute(pg.PreparedQuery(config_sql, p), receiver)
      jpath.remove()
    end

  fun _migrate_uno_json(
    session: pg.Session,
    receiver: pg.ResultReceiver tag,
    auth: FileAuth,
    json_path: String)
  =>
    let jpath = FilePath(auth, json_path)
    match OpenFile(jpath)
    | let file: File =>
      let raw: String val = file.read_string(file.size())
      file.dispose()

      let sql: String =
        "INSERT INTO game_uno (id, start_cards, win_points, colors_csv, values_csv) " +
        "SELECT " +
        "  1, " +
        "  COALESCE((elem->>'start_cards')::bigint, 5), " +
        "  COALESCE((elem->>'win_points')::bigint, 30), " +
        "  (SELECT string_agg(color, ',' ORDER BY color) FROM jsonb_array_elements_text(elem->'colors') AS color), " +
        "  (SELECT string_agg(value, ',' ORDER BY value) FROM jsonb_array_elements_text(elem->'values') AS value) " +
        "FROM jsonb_array_elements($1::jsonb->'config') AS elem " +
        "ON CONFLICT (id) DO UPDATE SET " +
        "  start_cards = EXCLUDED.start_cards, " +
        "  win_points = EXCLUDED.win_points, " +
        "  colors_csv = EXCLUDED.colors_csv, " +
        "  values_csv = EXCLUDED.values_csv"

      let p: Array[pg.FieldDataTypes] val =
        recover val [ as pg.FieldDataTypes: raw ] end
      session.execute(pg.PreparedQuery(sql, p), receiver)
      jpath.remove()
    end

  fun _migrate_trebek_json(
    session: pg.Session,
    receiver: pg.ResultReceiver tag,
    auth: FileAuth,
    json_path: String)
  =>
    let jpath = FilePath(auth, json_path)
    match OpenFile(jpath)
    | let file: File =>
      let raw: String val = file.read_string(file.size())
      file.dispose()

      let sql: String =
        "INSERT INTO game_trebek (category, value, question, answer) " +
        "SELECT " +
        "  COALESCE(elem->>'category', 'GENERAL'), " +
        "  COALESCE(NULLIF(regexp_replace(COALESCE(elem->>'value', ''), '[^0-9]', '', 'g'), '')::bigint, 200), " +
        "  elem->>'question', " +
        "  elem->>'answer' " +
        "FROM jsonb_array_elements($1::jsonb) AS elem " +
        "WHERE elem->>'question' IS NOT NULL AND elem->>'answer' IS NOT NULL"

      let p: Array[pg.FieldDataTypes] val =
        recover val [ as pg.FieldDataTypes: raw ] end
      session.execute(pg.PreparedQuery(sql, p), receiver)
      jpath.remove()
    end

  fun _migrate_trebek_ini(
    session: pg.Session,
    receiver: pg.ResultReceiver tag,
    auth: FileAuth,
    ini_path: String)
  ?
  =>
    let ipath = FilePath(auth, ini_path)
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
          let p: Array[pg.FieldDataTypes] val =
            recover val
              [ as pg.FieldDataTypes: cat_v; val_i; q_v; a_v ]
            end
          session.execute(
            pg.PreparedQuery(
              "INSERT INTO game_trebek (category, value, question, answer) " +
              "VALUES ($1, $2, $3, $4)",
              p),
            receiver)
        end
      end
      file.dispose()
      ipath.remove()
    end

  fun _migrate_duckhunt_json(
    session: pg.Session,
    receiver: pg.ResultReceiver tag,
    auth: FileAuth,
    json_path: String)
  =>
    let jpath = FilePath(auth, json_path)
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
        "points BIGINT NOT NULL);"
      session.execute(pg.SimpleQuery(create_sql), receiver)

      // Insert scenarios
      let sql: String =
        "INSERT INTO game_duckhunt_config (name, intro, quack, hit, befriend, miss, early, points) " +
        "SELECT " +
        "  elem->>'name', " +
        "  elem->>'intro', " +
        "  elem->>'quack', " +
        "  elem->>'hit', " +
        "  elem->>'befriend', " +
        "  elem->>'miss', " +
        "  elem->>'early', " +
        "  COALESCE(NULLIF(regexp_replace(COALESCE(elem->>'points', ''), '[^0-9]', '', 'g'), '')::bigint, 15) " +
        "FROM jsonb_array_elements($1::jsonb->'scenarios') AS elem " +
        "WHERE elem->>'name' IS NOT NULL " +
        "ON CONFLICT (name) DO UPDATE SET " +
        "  intro = EXCLUDED.intro, " +
        "  quack = EXCLUDED.quack, " +
        "  hit = EXCLUDED.hit, " +
        "  befriend = EXCLUDED.befriend, " +
        "  miss = EXCLUDED.miss, " +
        "  early = EXCLUDED.early, " +
        "  points = EXCLUDED.points"

      let p: Array[pg.FieldDataTypes] val =
        recover val [ as pg.FieldDataTypes: raw ] end
      session.execute(pg.PreparedQuery(sql, p), receiver)
      jpath.remove()
    end