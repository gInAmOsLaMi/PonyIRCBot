use "collections"
use "net"
use aslasql = "aslasql"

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
    trebek':
      Array[(String, String, String, String)] val =
      recover val Array[(String, String, String, String)] end)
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

actor DbAdmin is (aslasql.ConnectNotify & aslasql.RowsNotify)
  """
  Dedicated PostgreSQL actor for the web dashboard: serves live scoreboards
  and executes CRUD operations on trivia, texttwist, kaos, monopoly, and uno.

  Rewritten over aslasql/ponypq (replaces pg.Session + PreparedQuery).
  aslasql has no bind parameters, so user-supplied values are SQL-escaped at
  the call site (documented in aslasql's scope note).
  """
  var _db: (aslasql.Database | None) = None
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
    out: OutStream,
    db_host: String,
    db_port: String,
    db_name: String,
    db_user: String,
    db_pass: String)
  =>
    // libpq key=value conninfo. host=/var/run/postgresql gives unix-socket
    // connections; host=127.0.0.1 gives TCP. The concatenation produces
    // String iso which becomes String val for aslasql.Database.connect.
    let conninfo: String val =
      "host=" + db_host +
      " port=" + db_port +
      " dbname=" + db_name +
      " user=" + db_user +
      " password=" + db_pass

    _db = aslasql.Database(out)
    match _db
    | let d: aslasql.Database =>
      d.connect(conninfo, this)
    end

  // ConnectNotify — called once when the connection succeeds or fails.
  be on_connect(success: Bool, message: String) =>
    _ready = success

  be fetch_scoreboard(rx: WebScoreReceiver) =>
    if not _ready then
      rx.on_scoreboard_ready(recover val Array[(String, String, String)] end)
      return
    end
    match _db
    | let d: aslasql.Database =>
      _mode = 1
      _score_rx = rx
      let sql: String =
        "SELECT player, points, COALESCE((SELECT string_agg(" +
        "key || ': ' || value, ',' ORDER BY value::bigint DESC) " +
        "FROM jsonb_each_text(breakdown)), '—') " +
        "FROM game_scores ORDER BY points DESC LIMIT 25"
      d.query(sql, this)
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
    match _db
    | let d: aslasql.Database =>
      _mode = 2
      _step = 1
      _admin_rx = rx
      _tmp_trivia = recover iso Array[(String, String)] end
      _tmp_twist = recover iso Array[(String, String)] end
      _tmp_kaos = recover iso Array[(String, String)] end
      _tmp_mono = recover iso Array[(String, String, String, String)] end
      _tmp_trebek = recover iso Array[(String, String, String, String)] end
      d.query(
        "SELECT question, answer FROM game_trivia ORDER BY " +
        "question ASC LIMIT 100",
        this)
    end

  be save_trivia(q: String, a: String, rx: WebAdminReceiver) =>
    _exec_write(
      "INSERT INTO game_trivia (question, answer) VALUES (" +
      _q(q) + ", " + _q(a) +
      ") ON CONFLICT (question) DO UPDATE SET answer=" + _q(a),
      rx)

  be delete_trivia(q: String, rx: WebAdminReceiver) =>
    _exec_write(
      "DELETE FROM game_trivia WHERE question = " + _q(q),
      rx)

  be save_twist(letters: String, words_csv: String, rx: WebAdminReceiver) =>
    _exec_write(
      "INSERT INTO game_texttwist (letters, words_csv) VALUES (" +
      _q(letters.upper()) + ", " + _q(words_csv.upper()) +
      ") ON CONFLICT (letters) DO UPDATE SET " +
      "words_csv=" + _q(words_csv.upper()),
      rx)

  be delete_twist(letters: String, rx: WebAdminReceiver) =>
    _exec_write(
      "DELETE FROM game_texttwist WHERE letters = " + _q(letters),
      rx)

  be save_kaos(topic: String, answers_csv: String, rx: WebAdminReceiver) =>
    _exec_write(
      "INSERT INTO game_kaos (topic, answers_csv) VALUES (" +
      _q(topic) + ", " + _q(answers_csv) +
      ") ON CONFLICT (topic) DO UPDATE SET answers_csv=" + _q(answers_csv),
      rx)

  be delete_kaos(topic: String, rx: WebAdminReceiver) =>
    _exec_write(
      "DELETE FROM game_kaos WHERE topic = " + _q(topic),
      rx)

  be save_monopoly(
    pos: I32,
    name: String,
    price: I64,
    rent: I64,
    rx: WebAdminReceiver)
  =>
    _exec_write(
      "INSERT INTO game_monopoly (pos, name, price, rent) VALUES (" +
      pos.string() + ", " + _q(name) + ", " + price.string() + ", " +
      rent.string() + ") " +
      "ON CONFLICT (pos) DO UPDATE SET name=" + _q(name) + ", price=" +
      price.string() + ", rent=" + rent.string(),
      rx)

  be delete_monopoly(pos: I32, rx: WebAdminReceiver) =>
    _exec_write(
      "DELETE FROM game_monopoly WHERE pos = " + pos.string(),
      rx)

  be save_uno(
    cards: I64,
    pts: I64,
    colors: String,
    values: String,
    rx: WebAdminReceiver)
  =>
    _exec_write(
      "INSERT INTO game_uno (id, start_cards, win_points, colors_csv, " +
      "values_csv) " +
      "VALUES (1, " + cards.string() + ", " + pts.string() + ", " +
      _q(colors.upper()) + ", " + _q(values.upper()) +
      ") ON CONFLICT (id) DO UPDATE SET " +
      "start_cards = " + cards.string() + ", win_points = " + pts.string() +
      ", colors_csv=" + _q(colors.upper()) + ", values_csv=" +
      _q(values.upper()),
      rx)

  be save_monopoly_config(
    win_points: I64,
    rx: WebAdminReceiver)
  =>
    _exec_write(
      "INSERT INTO game_monopoly_config (id, win_points) VALUES (1, " +
      win_points.string() + ") " +
      "ON CONFLICT (id) DO UPDATE SET win_points=" + win_points.string(),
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
      "VALUES (" + _q(category) + ", " + value.string() + ", " +
      _q(question) + ", " + _q(answer) + ")",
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
          "DELETE FROM game_trebek WHERE category = " + _q(cat) +
          " AND value = " + val_s.string() +
          " AND question = " + _q(q),
          rx)
      end
    end

  fun ref _exec_write(
    sql: String,
    rx: WebAdminReceiver)
  =>
    match _db
    | let d: aslasql.Database =>
      _mode = 3
      _admin_rx = rx
      d.query(sql, this)
    end

  // RowsNotify — delivers every successful query result.
  be on_rows(rows: aslasql.Rows val) =>
    if _mode == 1 then
      _mode = 0
      let out = recover iso Array[(String, String, String)] end
      match \exhaustive\ rows.rows()
      | let rs: Array[aslasql.Row] val =>
        for row in rs.values() do
            let pl = _cell_str(row, 0)
            let pts = _cell_str(row, 1)
            let bd = _cell_str(row, 2)
            out.push((pl, pts, bd))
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
      _handle_admin_step(rows)
    end

  // RowsNotify error — any query failure lands here.
  be on_query_error(message: String) =>
    _mode = 0

  fun ref _handle_admin_step(rows: aslasql.Rows val) =>
    if _step == 1 then
      match \exhaustive\ rows.rows()
      | let rs: Array[aslasql.Row] val =>
        for row in rs.values() do
          _tmp_trivia.push((_cell_str(row, 0), _cell_str(row, 1)))
        end
      end
      _step = 2
      match _db
      | let d: aslasql.Database =>
        d.query(
          "SELECT letters, words_csv FROM game_texttwist ORDER BY letters ASC",
          this)
      end
    elseif _step == 2 then
      match \exhaustive\ rows.rows()
      | let rs: Array[aslasql.Row] val =>
        for row in rs.values() do
          _tmp_twist.push((_cell_str(row, 0), _cell_str(row, 1)))
        end
      end
      _step = 3
      match _db
      | let d: aslasql.Database =>
        d.query(
          "SELECT topic, answers_csv FROM game_kaos ORDER BY topic ASC",
          this)
      end
    elseif _step == 3 then
      match \exhaustive\ rows.rows()
      | let rs: Array[aslasql.Row] val =>
        for row in rs.values() do
          _tmp_kaos.push((_cell_str(row, 0), _cell_str(row, 1)))
        end
      end
      _step = 4
      match _db
      | let d: aslasql.Database =>
        d.query(
          "SELECT pos, name, price, rent FROM game_monopoly ORDER BY pos ASC",
          this)
      end
    elseif _step == 4 then
      match \exhaustive\ rows.rows()
      | let rs: Array[aslasql.Row] val =>
        for row in rs.values() do
          let pos_s = _cell_str(row, 0)
          let nm = _cell_str(row, 1)
          let pr_s = _cell_str(row, 2)
          let rn_s = _cell_str(row, 3)
          _tmp_mono.push((pos_s, nm, pr_s, rn_s))
        end
      end
      _step = 5
      match _db
      | let d: aslasql.Database =>
        d.query(
          "SELECT win_points FROM game_monopoly_config WHERE id = 1",
          this)
      end
    elseif _step == 5 then
      match \exhaustive\ rows.rows()
      | let rs: Array[aslasql.Row] val =>
        if rs.size() > 0 then
          try
            let row = rs(0)?
            _monopoly_win_points = _cell_str(row, 0)
          end
        end
      end
      _step = 6
      match _db
      | let d: aslasql.Database =>
        d.query(
          "SELECT start_cards, win_points, colors_csv, values_csv " +
          "FROM game_uno WHERE id = 1",
          this)
      end
    elseif _step == 6 then
      match \exhaustive\ rows.rows()
      | let rs: Array[aslasql.Row] val =>
        try
          let row = rs(0)?
          _uno_cards = _cell_str(row, 0)
          _uno_pts = _cell_str(row, 1)
          _uno_colors = _cell_str(row, 2)
          _uno_values = _cell_str(row, 3)
        end
      end
      _step = 7
      match _db
      | let d: aslasql.Database =>
        d.query(
          "SELECT category, value, question, answer FROM game_trebek ORDER BY " +
          "category ASC, value ASC LIMIT 100",
          this)
      end
    elseif _step == 7 then
      match \exhaustive\ rows.rows()
      | let rs: Array[aslasql.Row] val =>
        for row in rs.values() do
          let cat = _cell_str(row, 0)
          let val_s = _cell_str(row, 1)
          let q = _cell_str(row, 2)
          let a = _cell_str(row, 3)
          _tmp_trebek.push((cat, val_s, q, a))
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
            tr, tw, ka, mo, _monopoly_win_points, _uno_cards, _uno_pts,
            _uno_colors, _uno_values, tb))
      end
    end

  be close() =>
    None

  // Extract a String from an aslasql.Row cell. cell() returns (String box |
  // None); None becomes "". String box is recovered to a mutable String.
  fun box _cell_str(row: aslasql.Row, idx: USize): String =>
    recover
      match \exhaustive\ row.cell(idx)
      | let s: String box => s
      | None => ""
      end
    end

  // SQL string literal: single-quote and escape embedded quotes by doubling.
  // aslasql/ponypq has no bind parameters, so user-supplied values must be
  // escaped at the call site (documented in aslasql's scope note).
  fun box _q(s: String val): String =>
    let t = s.clone()
    t.replace("'", "''")
    "'" + consume t
