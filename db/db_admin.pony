use "collections"
use "net"
use pg = "postgres"

class val AdminSnapshot
  let trivia: Array[(String, String)] val
  let twist: Array[(String, String)] val
  let kaos: Array[(String, String)] val
  let monopoly: Array[(String, String, String, String)] val
  let monopoly_win_points: String
  let uno_cards: String
  let uno_pts: String
  let uno_colors: String
  let uno_values: String
  let trebek: Array[(String, String, String, String)] val

  new val create(
    trivia': Array[(String, String)] val,
    twist': Array[(String, String)] val,
    kaos': Array[(String, String)] val,
    monopoly': Array[(String, String, String, String)] val,
    monopoly_win_points': String = "30",
    uno_cards': String = "5",
    uno_pts': String = "30",
    uno_colors': String = "RED,BLUE,GREEN,YELLOW",
    uno_values': String = "0,1,2,3,4,5,6,7,8,9,SKIP,REVERSE,+2",
    trebek': Array[(String, String, String, String)] val = recover val Array[(String, String, String, String)] end)
  =>
    trivia = trivia'
    twist = twist'
    kaos = kaos'
    monopoly = monopoly'
    monopoly_win_points = monopoly_win_points'
    uno_cards = uno_cards'
    uno_pts = uno_pts'
    uno_colors = uno_colors'
    uno_values = uno_values'
    trebek = trebek'

interface tag WebScoreReceiver
  be on_scoreboard_ready(rows: Array[(String, String, String)] val)

interface tag WebAdminReceiver
  be on_admin_snapshot_ready(snap: AdminSnapshot)
  be on_admin_saved(msg: String)

actor DbAdmin is (pg.SessionStatusNotify & pg.ResultReceiver)
  """
  Dedicated PostgreSQL actor for the web dashboard: serves live scoreboards
  and executes CRUD operations on trivia, texttwist, kaos, monopoly, and uno.
  """
  var _session: (pg.Session | None) = None
  var _ready: Bool = false

  var _mode: USize = 0
  var _step: USize = 0
  var _score_rx: (WebScoreReceiver | None) = None
  var _admin_rx: (WebAdminReceiver | None) = None

  var _tmp_trivia: Array[(String, String)] iso =
    recover iso Array[(String, String)] end
  var _tmp_twist: Array[(String, String)] iso =
    recover iso Array[(String, String)] end
  var _tmp_kaos: Array[(String, String)] iso =
    recover iso Array[(String, String)] end
  var _tmp_mono: Array[(String, String, String, String)] iso =
    recover iso Array[(String, String, String, String)] end
  var _tmp_trebek: Array[(String, String, String, String)] iso =
    recover iso Array[(String, String, String, String)] end
  var _monopoly_win_points: String = "30"
  var _uno_cards: String = "5"
  var _uno_pts: String = "30"
  var _uno_colors: String = "RED,BLUE,GREEN,YELLOW"
  var _uno_values: String = "0,1,2,3,4,5,6,7,8,9,SKIP,REVERSE,+2"

  new create(
    net_auth: TCPConnectAuth,
    db_host: String,
    db_port: String,
    db_name: String,
    db_user: String,
    db_pass: String)
  =>
    let s_info =
      pg.ServerConnectInfo(
        net_auth, db_host, db_port where auth_requirement' = pg.AllowAnyAuth)

    let d_info = pg.DatabaseConnectInfo(db_name, db_user, db_pass)
    _session = pg.Session(s_info, d_info, this)

  be pg_session_authenticated(session: pg.Session) =>
    _ready = true

  be pg_session_connection_failed(
    session: pg.Session,
    reason: pg.ConnectionFailureReason)
  =>
    _ready = false

  be fetch_scoreboard(rx: WebScoreReceiver) =>
    if not _ready then
      rx.on_scoreboard_ready(recover val Array[(String, String, String)] end)
      return
    end
    match _session
    | let s: pg.Session =>
      _mode = 1
      _score_rx = rx
      let sql: String =
        "SELECT player, points, COALESCE((SELECT string_agg(key || ': ' || value, ', ' " +
        "ORDER BY value::bigint DESC) FROM jsonb_each_text(breakdown)), '—') " +
        "FROM game_scores ORDER BY points DESC LIMIT 25"
      s.execute(pg.SimpleQuery(sql), this)
    end

  be fetch_admin_data(rx: WebAdminReceiver) =>
    if not _ready then
      rx.on_admin_snapshot_ready(
        AdminSnapshot(
          recover val Array[(String, String)] end,
          recover val Array[(String, String)] end,
          recover val Array[(String, String)] end,
          recover val Array[(String, String, String, String)] end,
          "30",
          "5",
          "30",
          "RED,BLUE,GREEN,YELLOW",
          "0,1,2,3,4,5,6,7,8,9,SKIP,REVERSE,+2",
          recover val Array[(String, String, String, String)] end))
      return
    end
    match _session
    | let s: pg.Session =>
      _mode = 2
      _step = 1
      _admin_rx = rx
      _tmp_trivia = recover iso Array[(String, String)] end
      _tmp_twist = recover iso Array[(String, String)] end
      _tmp_kaos = recover iso Array[(String, String)] end
      _tmp_mono = recover iso Array[(String, String, String, String)] end
      _tmp_trebek = recover iso Array[(String, String, String, String)] end
      s.execute(
        pg.SimpleQuery(
          "SELECT question, answer FROM game_trivia ORDER BY question ASC LIMIT 100"),
        this)
    end
  be save_trivia(q: String, a: String, rx: WebAdminReceiver) =>
    _exec_write(
      "INSERT INTO game_trivia (question, answer) VALUES ($1, $2) " +
      "ON CONFLICT (question) DO UPDATE SET answer = $2",
      recover val [ as pg.FieldDataTypes: q; a ] end,
      rx)

  be delete_trivia(q: String, rx: WebAdminReceiver) =>
    _exec_write(
      "DELETE FROM game_trivia WHERE question = $1",
      recover val [ as pg.FieldDataTypes: q ] end,
      rx)

  be save_twist(letters: String, words_csv: String, rx: WebAdminReceiver) =>
    _exec_write(
      "INSERT INTO game_texttwist (letters, words_csv) VALUES ($1, $2) " +
      "ON CONFLICT (letters) DO UPDATE SET words_csv = $2",
      recover val [ as pg.FieldDataTypes: letters.upper(); words_csv.upper() ] end,
      rx)

  be delete_twist(letters: String, rx: WebAdminReceiver) =>
    _exec_write(
      "DELETE FROM game_texttwist WHERE letters = $1",
      recover val [ as pg.FieldDataTypes: letters ] end,
      rx)

  be save_kaos(topic: String, answers_csv: String, rx: WebAdminReceiver) =>
    _exec_write(
      "INSERT INTO game_kaos (topic, answers_csv) VALUES ($1, $2) " +
      "ON CONFLICT (topic) DO UPDATE SET answers_csv = $2",
      recover val [ as pg.FieldDataTypes: topic; answers_csv ] end,
      rx)

  be delete_kaos(topic: String, rx: WebAdminReceiver) =>
    _exec_write(
      "DELETE FROM game_kaos WHERE topic = $1",
      recover val [ as pg.FieldDataTypes: topic ] end,
      rx)

  be save_monopoly(
    pos: I32,
    name: String,
    price: I64,
    rent: I64,
    rx: WebAdminReceiver)
  =>
    _exec_write(
      "INSERT INTO game_monopoly (pos, name, price, rent) VALUES ($1, $2, $3, $4) " +
      "ON CONFLICT (pos) DO UPDATE SET name = $2, price = $3, rent = $4",
      recover val [ as pg.FieldDataTypes: pos; name; price; rent ] end,
      rx)

  be delete_monopoly(pos: I32, rx: WebAdminReceiver) =>
    _exec_write(
      "DELETE FROM game_monopoly WHERE pos = $1",
      recover val [ as pg.FieldDataTypes: pos ] end,
      rx)

  be save_uno(
    cards: I64,
    pts: I64,
    colors: String,
    values: String,
    rx: WebAdminReceiver)
  =>
    _exec_write(
      "INSERT INTO game_uno (id, start_cards, win_points, colors_csv, values_csv) " +
      "VALUES (1, $1, $2, $3, $4) ON CONFLICT (id) DO UPDATE SET " +
      "start_cards = $1, win_points = $2, colors_csv = $3, values_csv = $4",
      recover val [ as pg.FieldDataTypes: cards; pts; colors.upper(); values.upper() ] end,
      rx)

  be save_monopoly_config(
    win_points: I64,
    rx: WebAdminReceiver)
  =>
    _exec_write(
      "INSERT INTO game_monopoly_config (id, win_points) VALUES (1, $1) " +
      "ON CONFLICT (id) DO UPDATE SET win_points = $1",
      recover val [ as pg.FieldDataTypes: win_points ] end,
      rx)

  be save_trebek(
    category: String,
    value: I64,
    question: String,
    answer: String,
    rx: WebAdminReceiver)
  =>
    _exec_write(
      "INSERT INTO game_trebek (category, value, question, answer) " +
      "VALUES ($1, $2, $3, $4)",
      recover val [ as pg.FieldDataTypes: category; value; question; answer ] end,
      rx)

  be delete_trebek(key: String, rx: WebAdminReceiver) =>
    // key format: category|value|question
    let parts: Array[String] val = key.split("|")
    if parts.size() >= 3 then
      try
        let cat = parts(0)?
        let val_s = parts(1)?.i64()?
        let q = parts(2)?
        _exec_write(
          "DELETE FROM game_trebek WHERE category = $1 AND value = $2 AND question = $3",
          recover val [ as pg.FieldDataTypes: cat; val_s; q ] end,
          rx)
      end
    end

  fun ref _exec_write(
    sql: String,
    params: Array[pg.FieldDataTypes] val,
    rx: WebAdminReceiver)
  =>
    match _session
    | let s: pg.Session =>
      _mode = 3
      _admin_rx = rx
      s.execute(pg.PreparedQuery(sql, params), this)
    end
  be pg_query_result(session: pg.Session, result: pg.Result) =>
    if _mode == 1 then
      _mode = 0
      let out = recover iso Array[(String, String, String)] end
      match result
      | let rs: pg.ResultSet =>
        for row in rs.rows().values() do
          try
            let pl = row.fields(0)?.value as String
            let pts = (row.fields(1)?.value as I64).string()
            let bd = row.fields(2)?.value as String
            out.push((pl, pts, bd))
          end
        end
      end
      match _score_rx
      | let rx: WebScoreReceiver => rx.on_scoreboard_ready(consume out)
      end
      return
    elseif _mode == 3 then
      _mode = 0
      match _admin_rx
      | let rx: WebAdminReceiver => rx.on_admin_saved("Saved to PostgreSQL 18!")
      end
      return
    elseif _mode == 2 then
      _handle_admin_step(session, result)
    end

  fun ref _handle_admin_step(session: pg.Session, result: pg.Result) =>
    if _step == 1 then
      match result
      | let rs: pg.ResultSet =>
        for row in rs.rows().values() do
          try
            _tmp_trivia.push(
              (row.fields(0)?.value as String, row.fields(1)?.value as String))
          end
        end
      end
      _step = 2
      session.execute(
        pg.SimpleQuery(
          "SELECT letters, words_csv FROM game_texttwist ORDER BY letters ASC"),
        this)
    elseif _step == 2 then
      match result
      | let rs: pg.ResultSet =>
        for row in rs.rows().values() do
          try
            _tmp_twist.push(
              (row.fields(0)?.value as String, row.fields(1)?.value as String))
          end
        end
      end
      _step = 3
      session.execute(
        pg.SimpleQuery(
          "SELECT topic, answers_csv FROM game_kaos ORDER BY topic ASC"),
        this)
    elseif _step == 3 then
      match result
      | let rs: pg.ResultSet =>
        for row in rs.rows().values() do
          try
            _tmp_kaos.push(
              (row.fields(0)?.value as String, row.fields(1)?.value as String))
          end
        end
      end
      _step = 4
      session.execute(
        pg.SimpleQuery(
          "SELECT pos, name, price, rent FROM game_monopoly ORDER BY pos ASC"),
        this)
    elseif _step == 4 then
      match result
      | let rs: pg.ResultSet =>
        for row in rs.rows().values() do
          try
            let pos_s = (row.fields(0)?.value as I32).string()
            let nm = row.fields(1)?.value as String
            let pr_s = (row.fields(2)?.value as I64).string()
            let rn_s = (row.fields(3)?.value as I64).string()
            _tmp_mono.push((pos_s, nm, pr_s, rn_s))
          end
        end
      end
      _step = 5
      session.execute(
        pg.SimpleQuery(
          "SELECT win_points FROM game_monopoly_config WHERE id = 1"),
        this)
    elseif _step == 5 then
      match result
      | let rs: pg.ResultSet =>
        if rs.rows().size() > 0 then
          try
            let row = rs.rows()(0)?
            _monopoly_win_points = (row.fields(0)?.value as I64).string()
          end
        end
      end
      _step = 6
      session.execute(
        pg.SimpleQuery(
          "SELECT start_cards, win_points, colors_csv, values_csv " +
          "FROM game_uno WHERE id = 1"),
        this)
    elseif _step == 6 then
      match result
      | let rs: pg.ResultSet =>
        try
          let row = rs.rows()(0)?
          _uno_cards = (row.fields(0)?.value as I64).string()
          _uno_pts = (row.fields(1)?.value as I64).string()
          _uno_colors = row.fields(2)?.value as String
          _uno_values = row.fields(3)?.value as String
        end
      end
      _step = 7
      session.execute(
        pg.SimpleQuery(
          "SELECT category, value, question, answer FROM game_trebek ORDER BY category ASC, value ASC LIMIT 100"),
        this)
    elseif _step == 7 then
      match result
      | let rs: pg.ResultSet =>
        for row in rs.rows().values() do
          try
            let cat = row.fields(0)?.value as String
            let val_s = (row.fields(1)?.value as I64).string()
            let q = row.fields(2)?.value as String
            let a = row.fields(3)?.value as String
            _tmp_trebek.push((cat, val_s, q, a))
          end
        end
      end
      _mode = 0
      let tr: Array[(String, String)] val =
        _tmp_trivia = recover iso Array[(String, String)] end
      let tw: Array[(String, String)] val =
        _tmp_twist = recover iso Array[(String, String)] end
      let ka: Array[(String, String)] val =
        _tmp_kaos = recover iso Array[(String, String)] end
      let mo: Array[(String, String, String, String)] val =
        _tmp_mono = recover iso Array[(String, String, String, String)] end
      let tb: Array[(String, String, String, String)] val =
        _tmp_trebek = recover iso Array[(String, String, String, String)] end
      match _admin_rx
      | let rx: WebAdminReceiver =>
        rx.on_admin_snapshot_ready(
          AdminSnapshot(
            tr, tw, ka, mo, _monopoly_win_points, _uno_cards, _uno_pts, _uno_colors, _uno_values, tb))
      end
    end

  be pg_query_failed(
    session: pg.Session,
    query: pg.Query,
    failure: (pg.ErrorResponseMessage | pg.ClientQueryError))
  =>
    _mode = 0

  be close() =>
    match _session
    | let s: pg.Session => s.close()
    end
