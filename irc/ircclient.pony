use "collections"
use "files"
use "net"
use "signals"
use "../commands"
use "../config"
use "../db"
use "../games"

actor IrcClient is
  (TCPConnectionActor & ClientLifecycleEventReceiver & ChatSink)
  """
  Manages the IRC TCP socket, backpressure queue, framing, and commands.
  """
  var _conn: TCPConnection = TCPConnection.none()
  let _out: OutStream
  let _input: InputStream
  let _cfg: BotConfig
  let _file_auth: FileAuth
  let _cmds_path: String
  var _cmds: CommandMap
  var _cmds_mod: (I64, I64) = (0, 0)
  let _game: GameEngine
  let _db: DbStore
  let _sig_auth: SignalAuth
  let _sig_handlers: Array[SignalHandler] = Array[SignalHandler]
  let _users: UserMap
  let _authed_owners: Set[String] = Set[String]
  let _authed_users: Set[String] = Set[String]
  var _buf: String ref = String(256)

  var _throttled: Bool = false
  let _send_queue: Array[String] = Array[String]
  let _max_queue: USize = 100

  new create(
    auth: TCPConnectAuth,
    sig_auth: SignalAuth,
    file_auth: FileAuth,
    out: OutStream,
    input: InputStream,
    cfg: BotConfig,
    cmds: CommandMap,
    users: Map[String, String] val,
    game: GameEngine,
    db: DbStore,
    cmds_path: String = "commands.ini")
  =>
    _sig_auth = sig_auth
    _file_auth = file_auth
    _out = out
    _input = input
    _cfg = cfg
    _cmds = cmds
    _users = Map[String, String]
    for (k, v) in users.pairs() do
      _users(k) = v
    end
    _game = game
    _db = db
    _cmds_path = cmds_path
    try
      _cmds_mod = FileInfo(FilePath(_file_auth, _cmds_path))?.modified_time
    end
    _conn = TCPConnection.client(auth, _cfg.host, _cfg.port, "", this, this)

  be register_signal_handler(handler: SignalHandler) =>
    _sig_handlers.push(handler)

  be say(target: String, msg: String) =>
    _send_raw("PRIVMSG " + target + " :" + msg + "\r\n")

  be join_channel(chan: String) =>
    _send_raw("JOIN " + chan + "\r\n")

  be part_channel(chan: String) =>
    _send_raw("PART " + chan + "\r\n")

  be send_raw_cmd(raw: String) =>
    _send_raw(raw + "\r\n")

  fun ref _connection(): TCPConnection => _conn

  fun _log(msg: String) =>
    None

  fun ref _send_raw(raw: String) =>
    if _throttled then
      if _send_queue.size() < _max_queue then
        _send_queue.push(raw)
      end
    else
      _conn.send(raw)
    end

  fun ref _on_throttled() =>
    _throttled = true

  fun ref _on_unthrottled() =>
    _throttled = false
    while (not _throttled) and (_send_queue.size() > 0) do
      try
        let next = _send_queue.shift()?
        _conn.send(next)
      end
    end

  fun ref _on_connected() =>
    _send_raw("NICK " + _cfg.nick + "\r\n")
    _send_raw("USER " + _cfg.ident + " 0 * :" + _cfg.realname + "\r\n")

  fun ref _on_connection_failure(reason: ConnectionFailureReason) =>
    match \exhaustive\ reason
    | ConnectionFailedDNS =>
      _out.print("[IRC] DNS resolution failed for " + _cfg.host + ":" + _cfg.port)
    | ConnectionFailedTCP =>
      _out.print("[IRC] TCP connection failed to " + _cfg.host + ":" + _cfg.port)
    | ConnectionFailedSSL =>
      _out.print("[IRC] SSL handshake failed to " + _cfg.host + ":" + _cfg.port)
    | ConnectionFailedTimeout =>
      _out.print("[IRC] connection timed out to " + _cfg.host + ":" + _cfg.port)
    | ConnectionFailedTimerError =>
      _out.print("[IRC] connect timer error to " + _cfg.host + ":" + _cfg.port)
    end

  be quit(reason: String = "") =>
    let msg = if reason.size() > 0 then reason else _cfg.quit_msg end
    _game.shutdown()
    _db.close()
    _conn.send("QUIT :" + msg + "\r\n")
    _send_queue.clear()
    _conn.close()
    _input.dispose()

    for h in _sig_handlers.values() do
      h.dispose(_sig_auth)
    end
    _sig_handlers.clear()

  fun ref _on_received(data: Array[U8] iso): ReadAction =>
    _buf.append(String.from_iso_array(consume data))
    try
      while true do
        let idx = _buf.find("\r\n")?
        let line: String val = _buf.substring(0, idx)
        _buf.trim_in_place((idx + 2).usize())

        if line.at("PING ", 0) then
          _send_raw("PONG " + line.substring(5) + "\r\n")
        elseif line.contains(" 001 " + _cfg.nick) then
          _send_raw("JOIN " + _cfg.channel + "\r\n")
          if _cfg.admin_channel.size() > 0 then
            _send_raw("JOIN " + _cfg.admin_channel + "\r\n")
          end
        elseif line.contains(" 366 " + _cfg.nick + " " + _cfg.channel) then
          _send_raw(
            "PRIVMSG " + _cfg.channel + " :" + _cfg.welcome_msg + "\r\n")
        elseif
          (_cfg.admin_channel.size() > 0) and
          line.contains(" 366 " + _cfg.nick + " " + _cfg.admin_channel)
        then
          _send_raw(
            "PRIVMSG " + _cfg.admin_channel +
            " :[ADMIN] Online na ang admin monitor.\r\n")
        else
          try
            (let sender, let target, let text) = IrcParser.privmsg(line)?
            _check_auto_reload()
            _game.on_chat(sender, target, text)

            match
              BotCommands.handle_parsed(
                _cfg,
                _cmds,
                _users,
                _authed_owners,
                _authed_users,
                _file_auth,
                sender,
                target,
                text)
            | let reply: BotReply =>
              _send_raw(reply.raw_irc)
              _sync_db_users(text)
              if
                (_cfg.admin_channel.size() > 0) and
                (text.at("!login ", 0) or text.at("!adduser ", 0) or
                text.at("!deluser ", 0))
              then
                let cmd_name = try text.split(" ")(0)? else text end
                _send_raw(
                  "PRIVMSG " + _cfg.admin_channel + " :[LOG] " + sender +
                  " migamit og " + cmd_name + "\r\n")
              end
            | let q: BotQuit =>
              if _cfg.admin_channel.size() > 0 then
                _send_raw(
                  "PRIVMSG " + _cfg.admin_channel + " :[LOG] " + sender +
                  " nipalong sa bot (!quit).\r\n")
              end
              quit(q.reason)
            | let rel: BotReload =>
              if _cfg.admin_channel.size() > 0 then
                _send_raw(
                  "PRIVMSG " + _cfg.admin_channel + " :[LOG] " + sender +
                  " ni-reload sa commands.ini.\r\n")
              end
              _reload_commands(rel.reply_to, rel.sender)
            end
          end
        end
      end
    end
    if _buf.size() == 0 then
      _buf = String(256)
    end
    KeepReading

  fun _sync_db_users(text: String) =>
    try
      if text.at("!adduser ", 0) then
        let parts: Array[String] val = text.substring(9).split(" ")
        if parts.size() == 2 then
          let u = parts(0)?
          if _users.contains(u) then
            _db.save_user(u, _users(u)?)
          end
        end
      elseif text.at("!deluser ", 0) then
        let u: String = text.substring(9)
        if not _users.contains(u) then
          _db.delete_user(u)
        end
      end
    end

  fun ref _check_auto_reload() =>
    try
      let current_mod = FileInfo(FilePath(_file_auth, _cmds_path))?.modified_time
      if (current_mod._1 != _cmds_mod._1) or (current_mod._2 != _cmds_mod._2) then
        _cmds = CommandLoader.load(_file_auth, _cmds_path)?
        _cmds_mod = current_mod
      end
    end

  fun ref _reload_commands(reply_to: String, sender: String) =>
    try
      _cmds = CommandLoader.load(_file_auth, _cmds_path)?
      try
        _cmds_mod = FileInfo(FilePath(_file_auth, _cmds_path))?.modified_time
      end
      _send_raw(
        "PRIVMSG " + reply_to + " :" + sender + ": Na-reload na ang " +
        _cmds_path + "! ✅\r\n")
    else
      _send_raw(
        "PRIVMSG " + reply_to + " :" + sender + ": Sayop ang " +
        _cmds_path + "! ❌\r\n")
    end

  fun ref _on_closed() =>
    _out.print("[IRC] connection closed")
