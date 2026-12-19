use "collections"
use "files"
use "net"
use pg = "postgres"
use "../commands"
use "../config"
use "../games"

actor DbStore is (pg.SessionStatusNotify & pg.ResultReceiver)
  """
  Manages the PostgreSQL session, runs atomic DDL + default seed on
  startup, loads runtime state, and handles JSONB live score updates.
  """
  let _file_auth: FileAuth
  let _ini_path: String
  let _cmds_path: String
  let _games_dir: String
  let _receiver: DbReadyReceiver
  var _session: (pg.Session | None) = None

  var _step: USize = 0
  var _query_mode: USize = 0
  var _reload_step: USize = 0
  // Fresh-DB bootstrap: sequential single-statement SimpleQueries. The
  // postgres library's `_SimpleQueryInFlight.on_command_complete`
  // (_query_state.pony:115-154) assumes single-statement semantics (it builds
  // `rows` fresh per message, `rd` is always None for a DO block, and has two
  // `_Unreachable()` arms that SIGILL when CommandComplete/ReadyForQuery
  // arrive with an empty queue). Sending one statement per SimpleQuery and
  // waiting for each result avoids the multi-statement / DO-block response
  // that breaks the library. IF NOT EXISTS + ON CONFLICT keep this idempotent.
  var _ddl_statements: Array[String] val = recover val Array[String] end
  var _ddl_index: USize = 0
  var _pending_player: String = ""
  var _pending_sink: (ChatSink | None) = None
  var _pending_chan: String = ""

  var _loaded_cfg: (BotConfig | None) = None
  var _loaded_cmds: Map[String, String] iso = recover iso Map[String, String] end
  var _loaded_users: Map[String, String] iso = recover iso Map[String, String] end
  var _loaded_q: Array[GameQuestion] iso = recover iso Array[GameQuestion] end
  var _loaded_t: Array[TwistRound] iso = recover iso Array[TwistRound] end
  var _loaded_k: Array[KaosRound] iso = recover iso Array[KaosRound] end
  var _loaded_trebek: Array[TrebekClue] iso = recover iso Array[TrebekClue] end
  var _monopoly_win_points: U64 = 30
  var _game_data_receiver: (GameDataReceiver | None) = None
  new create(
    net_auth: TCPConnectAuth,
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
    _file_auth = file_auth
    _ini_path = ini_path
    _cmds_path = cmds_path
    _games_dir = games_dir
    _receiver = receiver

    let server_info =
      pg.ServerConnectInfo(
        net_auth, db_host, db_port where auth_requirement' = pg.AllowAnyAuth)
    let db_info = pg.DatabaseConnectInfo(db_name, db_user, db_pass)
    _session = pg.Session(server_info, db_info, this)

  be pg_session_authenticated(session: pg.Session) =>
    _step = 1
    _query_mode = 0
    _ddl_index = 0
    let seed_cfg: String =
      "INSERT INTO botconfig (" +
      "id, host, port, nick, ident, realname, channel, " +
      "admin_channel, owner, owner_pass, welcome_msg, quit_msg, version, debug" +
      ") VALUES (" +
      "1, 'irc.underx.org', '6667', 'PonyIRCBot', 'ponybot', 'Pony IRC Bot', " +
      "'#Cybergates', '#Cybergates-admin', 'gInAmOs', 'changeme123', " +
      "'Maayong adlaw! Type !games o !help', 'Salamat sa pagduwa!', '1.0.0', false" +
      ") ON CONFLICT (id) DO NOTHING;"
    // Split the DDL into individual single-statement SimpleQueries and seed
    // botconfig as the final statement. Idempotent (IF NOT EXISTS / ON
    // CONFLICT DO NOTHING), matching the old single DO-block behavior.
    _ddl_statements = recover val
      let arr = Array[String]
      for part in DbSchema.ddl().split(";").values() do
        if part.size() > 0 then arr.push(part) end
      end
      arr.push(seed_cfg)
      arr
    end
    match _session
    | let s: pg.Session =>
      _send_next_ddl(s)
    end

  be pg_session_connection_failed(
    session: pg.Session,
    reason: pg.ConnectionFailureReason)
  =>
    _receiver.on_db_error("PostgreSQL connection failed.")
  be pg_query_result(session: pg.Session, result: pg.Result) =>
    if _query_mode == 1 then
      _query_mode = 0
      _handle_score_result(result)
      return
    elseif _query_mode == 2 then
      _query_mode = 0
      _handle_top_result(result)
      return
    elseif _query_mode == 10 then
      _query_mode = 0
      _handle_reload_game_data(result)
      return
    end

    if _step == 1 then
      // Fresh-DB bootstrap: apply DDL + seed statements one at a time. The
      // migrator + botconfig load run once the last statement completes.
      _handle_ddl_result(result)
      return
    elseif _step == 2 then
      match result
      | let rs: pg.ResultSet =>
        try
          let row = rs.rows()(0)?
          _loaded_cfg =
            BotConfig(
              where host' = row.fields(0)?.value as String,
              port' = row.fields(1)?.value as String,
              nick' = row.fields(2)?.value as String,
              ident' = row.fields(3)?.value as String,
              realname' = row.fields(4)?.value as String,
              channel' = row.fields(5)?.value as String,
              admin_channel' = row.fields(6)?.value as String,
              owner' = row.fields(7)?.value as String,
              owner_pass' = row.fields(8)?.value as String,
              welcome_msg' = row.fields(9)?.value as String,
              quit_msg' = row.fields(10)?.value as String,
              version' = row.fields(11)?.value as String,
              debug' = row.fields(12)?.value as Bool)
        else
          _receiver.on_db_error("Walay config sulod sa botconfig table.")
          return
        end
      end
      _step = 3
      session.execute(
        pg.SimpleQuery("SELECT trigger, reply FROM bot_commands"), this)
    elseif _step == 3 then
      match result
      | let rs: pg.ResultSet =>
        for row in rs.rows().values() do
          try
            _loaded_cmds(row.fields(0)?.value as String) =
              row.fields(1)?.value as String
          end
        end
      end
      _step = 4
      session.execute(
        pg.SimpleQuery("SELECT username, password FROM bot_users"), this)
    elseif _step == 4 then
      match result
      | let rs: pg.ResultSet =>
        for row in rs.rows().values() do
          try
            _loaded_users(row.fields(0)?.value as String) =
              row.fields(1)?.value as String
          end
        end
      end
      _step = 5
      session.execute(
        pg.SimpleQuery("SELECT question, answer FROM game_trivia"), this)
    elseif _step == 5 then
      match result
      | let rs: pg.ResultSet =>
        for row in rs.rows().values() do
          try
            _loaded_q.push(
              GameQuestion(
                row.fields(0)?.value as String,
                row.fields(1)?.value as String))
          end
        end
      end
      _step = 6
      session.execute(
        pg.SimpleQuery("SELECT letters, words_csv FROM game_texttwist"), this)
    elseif _step == 6 then
      match result
      | let rs: pg.ResultSet =>
        for row in rs.rows().values() do
          try
            let words = _split_csv(row.fields(1)?.value as String)
            if words.size() > 0 then
              _loaded_t.push(
                TwistRound(row.fields(0)?.value as String, words))
            end
          end
        end
      end
      _step = 7
      session.execute(
        pg.SimpleQuery("SELECT topic, answers_csv FROM game_kaos"), this)
    elseif _step == 7 then
      match result
      | let rs: pg.ResultSet =>
        for row in rs.rows().values() do
          try
            let ans = _split_csv(row.fields(1)?.value as String)
            if ans.size() > 0 then
              _loaded_k.push(
                KaosRound(row.fields(0)?.value as String, ans))
            end
          end
        end
      end
      _step = 8
      session.execute(
        pg.SimpleQuery(
          "SELECT category, value, question, answer FROM game_trebek " +
          "ORDER BY RANDOM() LIMIT 5000"),
        this)
    elseif _step == 8 then
      match result
      | let rs: pg.ResultSet =>
        for row in rs.rows().values() do
          try
            let cat = row.fields(0)?.value as String
            let val_u = (row.fields(1)?.value as I64).u64()
            let q = row.fields(2)?.value as String
            let a = row.fields(3)?.value as String
            _loaded_trebek.push(TrebekClue(cat, val_u, q, a))
          end
        end
      end
      _step = 9
      session.execute(
        pg.SimpleQuery("SELECT win_points FROM game_monopoly_config WHERE id = 1"),
        this)
    elseif _step == 9 then
      match result
      | let rs: pg.ResultSet =>
        if rs.rows().size() > 0 then
          try
            let row = rs.rows()(0)?
            let wp = (row.fields(0)?.value as I64).u64()
            _monopoly_win_points = wp
          end
        end
      end
      _finish_boot()
    end

  // Fresh-DB bootstrap: apply one DDL/seed statement at a time. Each statement
  // is a plain single-statement SimpleQuery, so the postgres library delivers
  // exactly one CommandComplete (RowModifying) per statement — no DO-block or
  // multi-statement response that trips _query_state.pony:115-154. Any error
  // (pg_query_failed, or an unexpected row-returning result) goes to
  // on_db_error; there are no crash (_Unreachable) paths here.
  //
  // Library limitation (read-only dependency, not edited here):
  // The postgres 0.16.0 client's `_SimpleQueryInFlight` assumes
  // single-statement semantics. Its `on_command_complete` builds `rows` fresh
  // per message, `rd` is always None for statements that return no row
  // description, and it contains `_Unreachable()` arms
  // (postgres/_query_state.pony:109, :150, :153 — Pony `ud2` = SIGILL) that
  // fire when CommandComplete/ReadyForQuery arrive with an empty query queue,
  // plus it can deliver SessionClosed when the server closes the connection
  // mid-bootstrap. Against postgres:17 this manifests intermittently as either
  // a zero-output SIGILL or "DB ERROR: PostgreSQL query error." with zero
  // tables created, while the server logs zero SQL errors from the bot's
  // statements. The single-statement SimpleQuery chain below is the correct
  // bot-side usage (it matches postgres/_test_query.pony's
  // _TestPreparedQueryMixedWithSimple pattern), but the library cannot
  // reliably deliver the per-statement sequence against this server, so the
  // fresh-DB bootstrap remains dependent on a library-side fix.
  //
  // Minimal library-side fix (documented only — _corral/** is read-only):
  // In postgres/_query_state.pony, make `on_command_complete` and
  // `on_ready_for_query` tolerant of an empty queue instead of calling
  // `_Unreachable()` (shift the head if present, otherwise treat the cycle as
  // complete and transition to _QueryReady), and ensure `on_error_response` /
  // `on_closed` do not tear down the session for a single statement's expected
  // response. That would let the sequential SimpleQueries below land reliably.
  fun ref _handle_ddl_result(result: pg.Result) =>
    match result
    | let rs: pg.ResultSet =>
      // DDL statements never return rows; a ResultSet here is unexpected.
      _receiver.on_db_error("PostgreSQL query error.")
      return
    | let _: pg.RowModifying =>
      _ddl_index = _ddl_index + 1
      if _ddl_index < _ddl_statements.size() then
        match _session
        | let s: pg.Session =>
          _send_next_ddl(s)
        end
      else
        // All DDL + seed statements applied. Migrate ini/json seed data, then
        // load botconfig — the same work the old single DO-block step did.
        _step = 2
        match _session
        | let s: pg.Session =>
          DbMigrator.run(
            s, this, _file_auth, _ini_path, _cmds_path, _games_dir)
          s.execute(
            pg.SimpleQuery(
              "SELECT host, port, nick, ident, realname, channel, " +
              "admin_channel, owner, owner_pass, welcome_msg, quit_msg, " +
              "version, debug FROM botconfig WHERE id = 1"),
            this)
        end
      end
    | let _: pg.SimpleResult =>
      _receiver.on_db_error("PostgreSQL query error.")
      return
    end

  fun ref _send_next_ddl(s: pg.Session) =>
    try
      let stmt = _ddl_statements(_ddl_index)?
      s.execute(pg.SimpleQuery(stmt), this)
    else
      _receiver.on_db_error("PostgreSQL query error.")
    end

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
    match _session
    | let s: pg.Session =>
      let p: Array[pg.FieldDataTypes] val =
        recover val [ as pg.FieldDataTypes: username; password ] end
      s.execute(
        pg.PreparedQuery(
          "INSERT INTO bot_users (username, password) VALUES ($1, $2) " +
          "ON CONFLICT (username) DO UPDATE SET password=$2",
          p),
        this)
    end

  be delete_user(username: String) =>
    match _session
    | let s: pg.Session =>
      let p: Array[pg.FieldDataTypes] val =
        recover val [ as pg.FieldDataTypes: username ] end
      s.execute(
        pg.PreparedQuery("DELETE FROM bot_users WHERE username = $1", p),
        this)
    end

  be add_score_json(player: String, game_name: String, pts: U64) =>
    match _session
    | let s: pg.Session =>
      let safe_player = player.clone()
      safe_player.replace("\"", "")
      let safe_game = game_name.clone()
      safe_game.replace("\"", "")

      let json_payload: String =
        "{\"player\":\"" + (consume safe_player) +
        "\",\"game\":\"" + (consume safe_game) +
        "\",\"delta\":" + pts.string() + "}"

      let sql: String =
        "WITH payload AS (SELECT $1::jsonb AS j) " +
        "INSERT INTO game_scores (player, points, breakdown, updated_at) " +
        "SELECT j->>'player', (j->>'delta')::bigint, " +
        "jsonb_build_object(j->>'game', (j->>'delta')::bigint), NOW() " +
        "FROM payload " +
        "ON CONFLICT (player) DO UPDATE SET " +
        "points = game_scores.points + EXCLUDED.points, " +
        "breakdown = jsonb_set(game_scores.breakdown, " +
        "ARRAY[(SELECT j->>'game' FROM payload)], " +
        "to_jsonb(COALESCE((game_scores.breakdown->>((SELECT j->>'game' FROM payload)))::bigint, 0) + EXCLUDED.points), true), " +
        "updated_at = NOW()"

      let p: Array[pg.FieldDataTypes] val =
        recover val [ as pg.FieldDataTypes: json_payload ] end
      s.execute(pg.PreparedQuery(sql, p), this)
    end
  be query_score(player: String, chan: String, sink: ChatSink) =>
    match _session
    | let s: pg.Session =>
      _query_mode = 1
      _pending_player = player
      _pending_chan = chan
      _pending_sink = sink
      let sql: String =
        "SELECT points, COALESCE((SELECT string_agg(key || ': ' || value, ', ' " +
        "ORDER BY value::bigint DESC) FROM jsonb_each_text(breakdown)), 'none') " +
        "FROM game_scores WHERE player = $1"
      let p: Array[pg.FieldDataTypes] val =
        recover val [ as pg.FieldDataTypes: player ] end
      s.execute(pg.PreparedQuery(sql, p), this)
    end

  be query_top(chan: String, sink: ChatSink) =>
    match _session
    | let s: pg.Session =>
      _query_mode = 2
      _pending_chan = chan
      _pending_sink = sink
      s.execute(
        pg.SimpleQuery(
          "SELECT player, points FROM game_scores " +
          "ORDER BY points DESC LIMIT 5"),
        this)
    end

  be attach_game_data_receiver(receiver: GameDataReceiver) =>
    _game_data_receiver = receiver

  be reload_game_data() =>
    _reload_step = 1
    match _session
    | let s: pg.Session =>
      _query_mode = 10
      s.execute(
        pg.SimpleQuery(
          "SELECT question, answer FROM game_trivia"),
        this)
    end

  fun _handle_score_result(result: pg.Result) =>
    match _pending_sink
    | let sink: ChatSink =>
      match result
      | let rs: pg.ResultSet =>
        if rs.rows().size() > 0 then
          try
            let row = rs.rows()(0)?
            let pts = (row.fields(0)?.value as I64).string()
            let bd = row.fields(1)?.value as String
            sink.say(
              _pending_chan,
              "🏆 " + _pending_player + " — Total: " + pts +
              " pts | Breakdown: " + bd)
            return
          end
        end
      end
      sink.say(
        _pending_chan,
        "🏆 " + _pending_player +
        " — Wala pa kay puntos sa database. Duwa na gamit ang !games!")
    end

  fun _handle_top_result(result: pg.Result) =>
    match _pending_sink
    | let sink: ChatSink =>
      match result
      | let rs: pg.ResultSet =>
        if rs.rows().size() > 0 then
          let out = recover iso String(128) end
          out.append("🥇 Top 5 Players: ")
          var rank: USize = 1
          for row in rs.rows().values() do
            try
              if rank > 1 then out.append(" | ") end
              let pl = row.fields(0)?.value as String
              let pts = (row.fields(1)?.value as I64).string()
              out.append("#" + rank.string() + " " + pl + " (" + pts + " pts)")
              rank = rank + 1
            end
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

  fun ref _handle_reload_game_data(result: pg.Result) =>
    if _reload_step == 1 then
      match result
      | let rs: pg.ResultSet =>
        _loaded_q = recover iso Array[GameQuestion] end
        for row in rs.rows().values() do
          try
            _loaded_q.push(
              GameQuestion(
                row.fields(0)?.value as String,
                row.fields(1)?.value as String))
          end
        end
      end
      _reload_step = 2
      match _session
      | let s: pg.Session =>
        s.execute(
          pg.SimpleQuery(
            "SELECT letters, words_csv FROM game_texttwist"),
          this)
      end
    elseif _reload_step == 2 then
      match result
      | let rs: pg.ResultSet =>
        _loaded_t = recover iso Array[TwistRound] end
        for row in rs.rows().values() do
          try
            let words = _split_csv(row.fields(1)?.value as String)
            if words.size() > 0 then
              _loaded_t.push(
                TwistRound(row.fields(0)?.value as String, words))
            end
          end
        end
      end
      _reload_step = 3
      match _session
      | let s: pg.Session =>
        s.execute(
          pg.SimpleQuery(
            "SELECT topic, answers_csv FROM game_kaos"),
          this)
      end
    elseif _reload_step == 3 then
      match result
      | let rs: pg.ResultSet =>
        _loaded_k = recover iso Array[KaosRound] end
        for row in rs.rows().values() do
          try
            let ans = _split_csv(row.fields(1)?.value as String)
            if ans.size() > 0 then
              _loaded_k.push(
                KaosRound(row.fields(0)?.value as String, ans))
            end
          end
        end
      end
      _reload_step = 0
      match _game_data_receiver
      | let receiver: GameDataReceiver =>
        let q_val: Array[GameQuestion] val = _loaded_q = recover iso Array[GameQuestion] end
        let t_val: Array[TwistRound] val = _loaded_t = recover iso Array[TwistRound] end
        let k_val: Array[KaosRound] val = _loaded_k = recover iso Array[KaosRound] end
        receiver.on_game_data_reloaded(GameData(25, q_val, t_val, k_val))
      end
    end

  be pg_query_failed(
    session: pg.Session,
    query: pg.Query,
    failure: (pg.ErrorResponseMessage | pg.ClientQueryError))
  =>
    _query_mode = 0
    _receiver.on_db_error("PostgreSQL query error.")

  be close() =>
    match _session
    | let s: pg.Session => s.close()
    end
