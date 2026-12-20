use "collections"
use "files"
use "net"
use aslasql = "aslasql"
use "../commands"
use "../config"
use "../games"

actor DbStore is (
  aslasql.ConnectNotify & aslasql.RowsNotify & MigrationReceiver)
  """
  Manages the PostgreSQL session via aslasql/ponypq, runs atomic DDL + default
  seed on startup, loads runtime state, and handles JSONB live score updates.

  Replaces the pg.Session/SessionNotify machinery (ponylang/postgres 0.16.0)
  whose _query_state.pony has _Unreachable() arms and an empty-queue desync on
  fresh-DB bootstrap. aslasql/ponypq (libpq-based) is proven against the exact
  target server: connected via unix socket, ran DDL, created roles/dbs — zero
  errors.

  Connection uses libpq key=value conninfo:
    "host=<host> port=<port> dbname=<db> user=<user> password=<pass>"
  This gains unix-socket support free (host=/var/run/postgresql).

  Behaviour is identical to the pg-based version:
  - sequential single-statement bootstrap (split DbSchema.ddl() on ';' + seed
    INSERT, _send_next_ddl chain),
  - idempotency (IF NOT EXISTS / ON CONFLICT),
  - on_db_error reporting,
  - _step state machine semantics,
  - DbAdmin/db_migrator interplay (migrated to aslasql too).
  """
  let _out: OutStream
  let _file_auth: FileAuth
  let _ini_path: String
  let _cmds_path: String
  let _games_dir: String
  let _receiver: DbReadyReceiver
  var _db: (aslasql.Database | None) = None
  var _migrator: (DbMigrator | None) = None

  var _step: USize = 0
  var _query_mode: USize = 0
  var _reload_step: USize = 0
  // Fresh-DB bootstrap: sequential single-statement queries. Each statement is
  // sent via Database.query and we wait for on_rows (success) before sending
  // the next. IF NOT EXISTS + ON CONFLICT keep this idempotent.
  var _ddl_statements: Array[String] val = recover val Array[String] end
  var _ddl_index: USize = 0
  var _pending_player: String = ""
  var _pending_sink: (ChatSink | None) = None
  var _pending_chan: String = ""

  var _loaded_cfg: (BotConfig | None) = None
  var _loaded_cmds: Map[String, String] iso =
    recover iso Map[String, String] end
  var _loaded_users: Map[String, String] iso =
    recover iso Map[String, String] end
  var _loaded_q: Array[GameQuestion] iso =
    recover iso Array[GameQuestion] end
  var _loaded_t: Array[TwistRound] iso =
    recover iso Array[TwistRound] end
  var _loaded_k: Array[KaosRound] iso =
    recover iso Array[KaosRound] end
  var _loaded_trebek: Array[TrebekClue] iso =
    recover iso Array[TrebekClue] end
  var _monopoly_win_points: U64 = 30
  var _game_data_receiver: (GameDataReceiver | None) = None
  new create(
    out: OutStream,
    file_auth: FileAuth,
    db_host: String,
    db_port: String,
    db_name: String,
    db_user: String,
    db_pass: String,
    receiver: DbReadyReceiver,
    ini_path: String = "bot.ini",
    cmds_path: String = "commands.ini",
    games_dir: String = "games")
  =>
    _out = out
    _file_auth = file_auth
    _ini_path = ini_path
    _cmds_path = cmds_path
    _games_dir = games_dir
    _receiver = receiver

    // libpq key=value conninfo. host=/var/run/postgresql gives unix-socket
    // connections; host=127.0.0.1 gives TCP. The concatenation produces
    // String iso which becomes String val for aslasql.Database.connect.
    let conninfo: String val =
      "host=" + db_host +
      " port=" + db_port +
      " dbname=" + db_name +
      " user=" + db_user +
      " password=" + db_pass

    _db = aslasql.Database(_out)
    match _db
    | let d: aslasql.Database =>
      d.connect(conninfo, this)
    end

  // ConnectNotify — called once when the connection succeeds or fails.
  be on_connect(success: Bool, message: String) =>
    if not success then
      _receiver.on_db_error("PostgreSQL connection failed: " + message)
      return
    end
    _step = 1
    _query_mode = 0
    _ddl_index = 0
    let seed_cfg: String =
      "INSERT INTO botconfig (" +
      "id, host, port, nick, ident, realname, channel, " +
      "admin_channel, owner, owner_pass, welcome_msg, quit_msg, version, debug" +
      ") VALUES (" +
      "1, 'irc.underx.org', '6667', 'PonyIRCBot', 'ponybot', " +
      "'Pony IRC Bot', '#Cybergates', '#Cybergates-admin', 'gInAmOs', " +
      "'changeme123', 'Maayong adlaw! Type !games o !help', " +
      "'Salamat sa pagduwa!', '1.0.0', false" +
      ") ON CONFLICT (id) DO NOTHING;"
    // Split the DDL into individual single-statement queries and seed
    // botconfig as the final statement. Idempotent (IF NOT EXISTS / ON
    // CONFLICT DO NOTHING), matching the old single DO-block behavior.
    // Each part is stripped so whitespace-only fragments (newlines between
    // DDL statements) never become queries — libpq answers those with an
    // EmptyQueryResponse, which desynced the old postgres queue.
    _ddl_statements = recover val
      let arr = Array[String]
      for part in DbSchema.ddl().split(";").values() do
        let stmt = part.clone()
        stmt.strip()
        if stmt.size() > 0 then arr.push(consume stmt) end
      end
      arr.push(seed_cfg)
      arr
    end
    _send_next_ddl()

  // MigrationReceiver — called when DbMigrator finishes seeding ini/json.
  be on_migration_done() =>
    _step = 2
    _load_botconfig()

  // RowsNotify — delivers every successful query result.
  be on_rows(rows: aslasql.Rows val) =>
    if _query_mode == 1 then
      _query_mode = 0
      _handle_score_result(rows)
      return
    elseif _query_mode == 2 then
      _query_mode = 0
      _handle_top_result(rows)
      return
    elseif _query_mode == 10 then
      _query_mode = 0
      _handle_reload_game_data(rows)
      return
    end

    if _step == 1 then
      // Fresh-DB bootstrap: one DDL/seed statement completed successfully.
      _handle_ddl_result(rows)
      return
    elseif _step == 2 then
      _handle_botconfig_result(rows)
      return
    elseif _step == 3 then
      _handle_commands_result(rows)
      return
    elseif _step == 4 then
      _handle_users_result(rows)
      return
    elseif _step == 5 then
      _handle_trivia_result(rows)
      return
    elseif _step == 6 then
      _handle_texttwist_result(rows)
      return
    elseif _step == 7 then
      _handle_kaos_result(rows)
      return
    elseif _step == 8 then
      _handle_trebek_result(rows)
      return
    elseif _step == 9 then
      _handle_monopoly_result(rows)
      return
    end

  // RowsNotify error — any query failure lands here.
  be on_query_error(message: String) =>
    _query_mode = 0
    _receiver.on_db_error("PostgreSQL query error: " + message)

  // Fresh-DB bootstrap: apply one DDL/seed statement at a time. Each statement
  // is a plain single-statement query. Any error goes to on_query_error;
  // there are no crash (_Unreachable) paths here.
  fun ref _handle_ddl_result(rows: aslasql.Rows val) =>
    _ddl_index = _ddl_index + 1
    if _ddl_index < _ddl_statements.size() then
      _send_next_ddl()
    else
      // All DDL + seed statements applied. Migrate ini/json seed data, then
      // load botconfig — the same work the old single DO-block step did.
      _run_migration()
    end

  fun ref _send_next_ddl() =>
    match _db
    | let d: aslasql.Database =>
      try
        let stmt = _ddl_statements(_ddl_index)?
        d.query(stmt, this)
      else
        _receiver.on_db_error("PostgreSQL query error.")
      end
    end

  fun ref _run_migration() =>
    match _db
    | let d: aslasql.Database =>
      _migrator = DbMigrator(d, this, _file_auth, _ini_path, _cmds_path,
        _games_dir)
    end

  fun ref _load_botconfig() =>
    match _db
    | let d: aslasql.Database =>
      d.query(
        "SELECT host, port, nick, ident, realname, channel, " +
        "admin_channel, owner, owner_pass, welcome_msg, quit_msg, " +
        "version, debug FROM botconfig WHERE id = 1",
        this)
    end

  fun ref _handle_botconfig_result(rows: aslasql.Rows val) =>
    match \exhaustive\ rows.rows()
    | let rs: Array[aslasql.Row] val =>
      if rs.size() > 0 then
        try
          let row = rs(0)?
          _loaded_cfg =
            BotConfig(
              where host' = _cell_str(row, 0),
              port' = _cell_str(row, 1),
              nick' = _cell_str(row, 2),
              ident' = _cell_str(row, 3),
              realname' = _cell_str(row, 4),
              channel' = _cell_str(row, 5),
              admin_channel' = _cell_str(row, 6),
              owner' = _cell_str(row, 7),
              owner_pass' = _cell_str(row, 8),
              welcome_msg' = _cell_str(row, 9),
              quit_msg' = _cell_str(row, 10),
              version' = _cell_str(row, 11),
              debug' = _cell_bool(row, 12),
              web_http_port' = "8080",
              web_live_port' = "8081")
        end
      else
        _receiver.on_db_error("Walay config sulod sa botconfig table.")
        return
      end
    end
    _step = 3
    _load_commands()

  fun ref _load_commands() =>
    match _db
    | let d: aslasql.Database =>
      d.query("SELECT trigger, reply FROM bot_commands", this)
    end

  fun ref _handle_commands_result(rows: aslasql.Rows val) =>
    match \exhaustive\ rows.rows()
    | let rs: Array[aslasql.Row] val =>
      for row in rs.values() do
        _loaded_cmds(_cell_str(row, 0)) = _cell_str(row, 1)
      end
    end
    _step = 4
    _load_users()

  fun ref _load_users() =>
    match _db
    | let d: aslasql.Database =>
      d.query("SELECT username, password FROM bot_users", this)
    end

  fun ref _handle_users_result(rows: aslasql.Rows val) =>
    match \exhaustive\ rows.rows()
    | let rs: Array[aslasql.Row] val =>
      for row in rs.values() do
        _loaded_users(_cell_str(row, 0)) = _cell_str(row, 1)
      end
    end
    _step = 5
    _load_trivia()

  fun ref _load_trivia() =>
    match _db
    | let d: aslasql.Database =>
      d.query("SELECT question, answer FROM game_trivia", this)
    end

  fun ref _handle_trivia_result(rows: aslasql.Rows val) =>
    match \exhaustive\ rows.rows()
    | let rs: Array[aslasql.Row] val =>
      for row in rs.values() do
        _loaded_q.push(
          GameQuestion(
            _cell_str(row, 0),
            _cell_str(row, 1)))
      end
    end
    _step = 6
    _load_texttwist()

  fun ref _load_texttwist() =>
    match _db
    | let d: aslasql.Database =>
      d.query("SELECT letters, words_csv FROM game_texttwist", this)
    end

  fun ref _handle_texttwist_result(rows: aslasql.Rows val) =>
    match \exhaustive\ rows.rows()
    | let rs: Array[aslasql.Row] val =>
      for row in rs.values() do
        let words = _split_csv(_cell_str(row, 1))
        if words.size() > 0 then
          _loaded_t.push(
            TwistRound(_cell_str(row, 0), words))
        end
      end
    end
    _step = 7
    _load_kaos()

  fun ref _load_kaos() =>
    match _db
    | let d: aslasql.Database =>
      d.query("SELECT topic, answers_csv FROM game_kaos", this)
    end

  fun ref _handle_kaos_result(rows: aslasql.Rows val) =>
    match \exhaustive\ rows.rows()
    | let rs: Array[aslasql.Row] val =>
      for row in rs.values() do
        let ans = _split_csv(_cell_str(row, 1))
        if ans.size() > 0 then
          _loaded_k.push(
            KaosRound(_cell_str(row, 0), ans))
        end
      end
    end
    _step = 8
    _load_trebek()

  fun ref _load_trebek() =>
    match _db
    | let d: aslasql.Database =>
      d.query(
        "SELECT category, value, question, answer FROM game_trebek " +
        "ORDER BY RANDOM() LIMIT 5000",
        this)
    end

  fun ref _handle_trebek_result(rows: aslasql.Rows val) =>
    match \exhaustive\ rows.rows()
    | let rs: Array[aslasql.Row] val =>
      for row in rs.values() do
        let cat = _cell_str(row, 0)
        let val_u = _cell_u64(row, 1)
        let q = _cell_str(row, 2)
        let a = _cell_str(row, 3)
        _loaded_trebek.push(TrebekClue(cat, val_u, q, a))
      end
    end
    _step = 9
    _load_monopoly()

  fun ref _load_monopoly() =>
    match _db
    | let d: aslasql.Database =>
      d.query("SELECT win_points FROM game_monopoly_config WHERE id = 1",
        this)
    end

  fun ref _handle_monopoly_result(rows: aslasql.Rows val) =>
    match \exhaustive\ rows.rows()
    | let rs: Array[aslasql.Row] val =>
      if rs.size() > 0 then
        try
          let row = rs(0)?
          let wp = _cell_u64(row, 0)
          _monopoly_win_points = wp
        end
      end
    end
    _finish_boot()

  fun ref _finish_boot() =>
    match _loaded_cfg
    | let cfg: BotConfig =>
      let cmds: CommandMap = _loaded_cmds = recover iso Map[String, String] end
      let users_val: Map[String, String] val =
        _loaded_users = recover iso Map[String, String] end
      let q_val: Array[GameQuestion] val =
        _loaded_q = recover iso Array[GameQuestion] end
      let t_val: Array[TwistRound] val =
        _loaded_t = recover iso Array[TwistRound] end
      let k_val: Array[KaosRound] val =
        _loaded_k = recover iso Array[KaosRound] end
      let tr_val: Array[TrebekClue] val =
        _loaded_trebek = recover iso Array[TrebekClue] end
      _receiver.on_db_ready(
        cfg, cmds, users_val, GameData(25, q_val, t_val, k_val), tr_val,
        _monopoly_win_points)
    end

  be save_user(username: String, password: String) =>
    match _db
    | let d: aslasql.Database =>
      let sql: String =
        "INSERT INTO bot_users (username, password) VALUES (" +
        _q(username) + ", " + _q(password) +
        ") ON CONFLICT (username) DO UPDATE SET password=" + _q(password)
      d.query(sql, this)
    end

  be delete_user(username: String) =>
    match _db
    | let d: aslasql.Database =>
      let sql: String =
        "DELETE FROM bot_users WHERE username = " + _q(username)
      d.query(sql, this)
    end

  be add_score_json(player: String, game_name: String, pts: U64) =>
    match _db
    | let d: aslasql.Database =>
      let safe_player = player.clone()
      safe_player.replace("\"", "")
      let safe_game = game_name.clone()
      safe_game.replace("\"", "")

      let json_payload: String =
        "{\"player\":\"" + (consume safe_player) +
        "\",\"game\":\"" + (consume safe_game) +
        "\",\"delta\":" + pts.string() + "}"

      let sql: String =
        "WITH payload AS (SELECT " + _q(json_payload) + "::jsonb AS j) " +
        "INSERT INTO game_scores (player, points, breakdown, updated_at) " +
        "SELECT j->>'player', (j->>'delta')::bigint, " +
        "jsonb_build_object(j->>'game', (j->>'delta')::bigint), NOW() " +
        "FROM payload " +
        "ON CONFLICT (player) DO UPDATE SET " +
        "points = game_scores.points + EXCLUDED.points, " +
        "breakdown = jsonb_set(game_scores.breakdown, " +
        "ARRAY[(SELECT j->>'game' FROM payload)], " +
        "to_jsonb(COALESCE((game_scores.breakdown->>" +
        "((SELECT j->>'game' FROM payload)))::bigint, 0) + " +
        "EXCLUDED.points), true), " +
        "updated_at = NOW()"
      d.query(sql, this)
    end

  be query_score(player: String, chan: String, sink: ChatSink) =>
    match _db
    | let d: aslasql.Database =>
      _query_mode = 1
      _pending_player = player
      _pending_chan = chan
      _pending_sink = sink
      let sql: String =
        "SELECT points, COALESCE((SELECT string_agg(key || ': ' || value, " +
        "',' ORDER BY value::bigint DESC) FROM jsonb_each_text(breakdown)), " +
        "'none') " +
        "FROM game_scores WHERE player = " + _q(player)
      d.query(sql, this)
    end

  be query_top(chan: String, sink: ChatSink) =>
    match _db
    | let d: aslasql.Database =>
      _query_mode = 2
      _pending_chan = chan
      _pending_sink = sink
      d.query(
        "SELECT player, points FROM game_scores " +
        "ORDER BY points DESC LIMIT 5",
        this)
    end

  be attach_game_data_receiver(receiver: GameDataReceiver) =>
    _game_data_receiver = receiver

  be reload_game_data() =>
    _reload_step = 1
    match _db
    | let d: aslasql.Database =>
      _query_mode = 10
      d.query("SELECT question, answer FROM game_trivia", this)
    end

  fun _handle_score_result(rows: aslasql.Rows val) =>
    match _pending_sink
    | let sink: ChatSink =>
      match \exhaustive\ rows.rows()
      | let rs: Array[aslasql.Row] val =>
        if rs.size() > 0 then
          try
            let row = rs(0)?
            let pts = _cell_str(row, 0)
            let bd = _cell_str(row, 1)
            sink.say(
              _pending_chan,
              "🏆 " + _pending_player + " — Total: " + pts +
              " pts | Breakdown: " + bd)
            return
          else
            sink.say(
              _pending_chan,
              "🏆 " + _pending_player +
              " — Wala pa kay puntos sa database. Duwa na gamit ang !games!")
            return
          end
        end
        sink.say(
          _pending_chan,
          "🏆 " + _pending_player +
          " — Wala pa kay puntos sa database. Duwa na gamit ang !games!")
    end
  end

  fun _handle_top_result(rows: aslasql.Rows val) =>
    match _pending_sink
    | let sink: ChatSink =>
      match \exhaustive\ rows.rows()
      | let rs: Array[aslasql.Row] val =>
        if rs.size() > 0 then
          let out = recover iso String(128) end
          out.append("🥇 Top 5 Players: ")
          var rank: USize = 1
          for row in rs.values() do
            if rank > 1 then out.append(" | ") end
            let pl = _cell_str(row, 0)
            let pts = _cell_str(row, 1)
            out.append("#" + rank.string() + " " + pl + " (" + pts + " pts)")
            rank = rank + 1
          end
          sink.say(_pending_chan, consume out)
          return
        end
      end
      sink.say(_pending_chan, "🥇 Wala pay nakalista sa Top 5 Players.")
    end

  fun _split_csv(csv: String): Array[String] val =>
    let raw_parts: Array[String] val = csv.split(",")
    recover val
      let arr = Array[String]
      for p in raw_parts.values() do
        let clean = p.clone()
        clean.strip()
        if clean.size() > 0 then arr.push(consume clean) end
      end
      arr
    end

  fun ref _handle_reload_game_data(rows: aslasql.Rows val) =>
    if _reload_step == 1 then
      match \exhaustive\ rows.rows()
      | let rs: Array[aslasql.Row] val =>
        _loaded_q = recover iso Array[GameQuestion] end
        for row in rs.values() do
          _loaded_q.push(
            GameQuestion(
              _cell_str(row, 0),
              _cell_str(row, 1)))
        end
      end
      _reload_step = 2
      match _db
      | let d: aslasql.Database =>
        d.query("SELECT letters, words_csv FROM game_texttwist", this)
      end
    elseif _reload_step == 2 then
      match \exhaustive\ rows.rows()
      | let rs: Array[aslasql.Row] val =>
        _loaded_t = recover iso Array[TwistRound] end
        for row in rs.values() do
          let words = _split_csv(_cell_str(row, 1))
          if words.size() > 0 then
            _loaded_t.push(
              TwistRound(_cell_str(row, 0), words))
          end
        end
      end
      _reload_step = 3
      match _db
      | let d: aslasql.Database =>
        d.query("SELECT topic, answers_csv FROM game_kaos", this)
      end
    elseif _reload_step == 3 then
      match \exhaustive\ rows.rows()
      | let rs: Array[aslasql.Row] val =>
        _loaded_k = recover iso Array[KaosRound] end
        for row in rs.values() do
          let ans = _split_csv(_cell_str(row, 1))
          if ans.size() > 0 then
            _loaded_k.push(
              KaosRound(_cell_str(row, 0), ans))
          end
        end
      end
      _reload_step = 0
      match _game_data_receiver
      | let receiver: GameDataReceiver =>
        let q_val: Array[GameQuestion] val =
          _loaded_q = recover iso Array[GameQuestion] end
        let t_val: Array[TwistRound] val =
          _loaded_t = recover iso Array[TwistRound] end
        let k_val: Array[KaosRound] val =
          _loaded_k = recover iso Array[KaosRound] end
        receiver.on_game_data_reloaded(GameData(25, q_val, t_val, k_val))
      end
    end

  be close() =>
    None

  // Extract a String from an aslasql.Row cell. cell() returns (String box |
  // None); None becomes "". String box is converted via concatenation which
  // produces String iso^ that becomes String ref.
  fun box _cell_str(row: aslasql.Row, idx: USize): String =>
    match \exhaustive\ try row.cell(idx)? else None end
    | let s: String box => "" + s
    | None => ""
    end

  // Extract a Bool from a "true"/"false" cell.
  fun box _cell_bool(row: aslasql.Row, idx: USize): Bool =>
    _cell_str(row, idx) == "true"

  // Extract a U64 from a numeric cell, defaulting to 0 on error.
  fun box _cell_u64(row: aslasql.Row, idx: USize): U64 =>
    try _cell_str(row, idx).i64()?.u64() else 0 end

  // SQL string literal: single-quote and escape embedded quotes by doubling.
  // aslasql/ponypq has no bind parameters, so user-supplied values must be
  // escaped at the call site (documented in aslasql's scope note).
  fun box _q(s: String val): String =>
    let t = s.clone()
    t.replace("'", "''")
    "'" + consume t
