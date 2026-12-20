use "collections"
use "files"
use "ini"
use "net"
use "signals"
use "./commands"
use "./config"
use "./db"
use "./games"
use "./irc"
use "./web"

use @chmod[I32](path: Pointer[U8] tag, mode: U32)

actor Main is DbReadyReceiver
  """
  Entry point for PonyIRCBot with automatic ~/.pgpass creation (0600),
  PostgreSQL 18 migration, multi-bot IRC game engine, and Web Portal.
  """
  let _env: Env
  let _file_auth: FileAuth
  let _ini_path: String
  let _cmds_path: String
  let _games_path: String
  let _db_host: String
  let _db_port: String
  let _db_name: String
  let _db_user: String
  let _db_pass: String
  var _db: (DbStore | None) = None
  var _admin_db: (DbAdmin | None) = None

  new create(env: Env) =>
    _env = env
    let ini_p = try env.args(1)? else "bot.ini" end
    _ini_path = ini_p
    _cmds_path = try env.args(2)? else "commands.ini" end
    _games_path = try env.args(3)? else "games" end
    let f_auth = FileAuth(env.root)
    _file_auth = f_auth

    let vars = _parse_vars(env.vars)
    let home = try vars("HOME")? else "" end

    _bootstrap_pgpass(f_auth, ini_p, home)

    (_db_host, _db_port, _db_name, _db_user, _db_pass) =
      _read_pgpass(f_auth, home)
    _env.out.print(
      "Connecting DB -> " + _db_host + ":" + _db_port +
      " db=" + _db_name + " user=" + _db_user)

    _db =
      DbStore(
        TCPConnectAuth(env.root),
        f_auth,
        _db_host,
        _db_port,
        _db_name,
        _db_user,
        _db_pass,
        this,
        ini_p,
        _cmds_path,
        _games_path)

  fun tag _bootstrap_pgpass(f_auth: FileAuth, ini_p: String, home: String) =>
    if home.size() == 0 then return end
    try
      match OpenFile(FilePath(f_auth, ini_p))
      | let ini_file: File =>
        let parsed = IniParse(ini_file.lines())?
        let pg_sec = parsed("postgres")?
        let h = pg_sec("host")?
        let po = pg_sec("port")?
        let d = pg_sec("dbname")?
        let u = pg_sec("user")?
        let pw = pg_sec("password")?

        let pgpass_str: String = home + "/.pgpass"
        match CreateFile(FilePath(f_auth, pgpass_str))
        | let out_file: File =>
          out_file.set_length(0)
          out_file.print(h + ":" + po + ":" + d + ":" + u + ":" + pw)
          out_file.dispose()
          @chmod(pgpass_str.cstring(), 0x180)
        end
      end
    end

  fun tag _read_pgpass(
    f_auth: FileAuth,
    home: String)
    : (String, String, String, String, String)
  =>
    try
      if home.size() == 0 then error end
      let pgpass_str: String = home + "/.pgpass"
      match OpenFile(FilePath(f_auth, pgpass_str))
      | let file: File =>
        for line in file.lines() do
          let clean: String val = consume line
          if (clean.size() == 0) or clean.at("#", 0) then continue end
          let parts: Array[String] val = clean.split(":")
          if parts.size() >= 5 then
            return (parts(0)?, parts(1)?, parts(2)?, parts(3)?, parts(4)?)
          end
        end
      end
    end
    ("127.0.0.1", "5436", "ponyircbot_test", "ponyircbot", "ponyircbot_test")

  be on_db_ready(
    cfg: BotConfig,
    cmds: CommandMap,
    users: Map[String, String] val,
    game_data: GameData,
    trebek_clues: Array[TrebekClue] val,
    monopoly_win_points: U64)
  =>
    match _db
    | let db: DbStore =>
      let net_auth = TCPConnectAuth(_env.root)
      let listen_auth = TCPListenAuth(_env.root)

      let admin_db =
        DbAdmin(net_auth, _db_host, _db_port, _db_name, _db_user, _db_pass)
      _admin_db = admin_db

      let web = WebPortal(listen_auth, _env.out, cfg, admin_db, cfg.web_http_port, cfg.web_live_port)

      let game = GameEngine(cfg, net_auth, _file_auth, game_data, _games_path)
      game.set_trebek_clues(trebek_clues)
      game.attach_db(db)
      db.attach_game_data_receiver(game)
      game.attach_score_observer(web)
      game.set_monopoly_win_points(monopoly_win_points)

      let sig_auth = SignalAuth(_env.root)
      let bot =
        IrcClient(
          net_auth,
          sig_auth,
          _file_auth,
          _env.out,
          _env.input,
          cfg,
          cmds,
          users,
          game,
          db,
          _cmds_path)
      game.attach_sink(bot)
      Lifecycle(sig_auth, bot, _env.out, _env.err)
    end

  be on_db_error(msg: String) =>
    _env.out.print("DB ERROR: " + msg)
    match _db
    | let d: DbStore => d.close()
    end
    match _admin_db
    | let d: DbAdmin => d.close()
    end

  fun tag _parse_vars(vars: Array[String] val): Map[String, String] =>
    let out = Map[String, String]
    for entry in vars.values() do
      try
        let eqpos = entry.find("=")?
        let k: String = entry.substring(0, eqpos)
        let v: String = entry.substring(eqpos + 1)
        out(k) = v
      end
    end
    out
