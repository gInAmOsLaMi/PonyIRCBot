use "net"
use "../config"

actor GameBotClient is
  (TCPConnectionActor & ClientLifecycleEventReceiver & ChatSink)
  """
  Dedicated lightweight IRC client spawned per active game with nickname
  Pony<GameName> (e.g., PonyTrivia, PonyTrebek, PonyUno).
  """
  var _conn: TCPConnection = TCPConnection.none()
  let _cfg: BotConfig
  let _bot_nick: String
  var _buf: String ref = String(256)
  let _pending: Array[String] = Array[String]
  var _joined: Bool = false

  new create(auth: TCPConnectAuth, cfg: BotConfig, game_name: String) =>
    _cfg = cfg
    _bot_nick = "Pony" + game_name
    _conn = TCPConnection.client(auth, _cfg.host, _cfg.port, "", this, this)

  be say(target: String, msg: String) =>
    let raw: String = "PRIVMSG " + target + " :" + msg + "\r\n"
    if _joined then
      _conn.send(raw)
    else
      _pending.push(raw)
    end

  be stop(reason: String = "Nahuman na ang duwa! Babay!") =>
    _joined = false
    _pending.clear()
    _conn.send("QUIT :" + reason + "\r\n")
    _conn.close()

  fun ref _connection(): TCPConnection => _conn

  fun ref _on_connected() =>
    _conn.send("NICK " + _bot_nick + "\r\n")
    _conn.send(
      "USER ponygame 0 * :" + _bot_nick + " Game Host\r\n")

  fun ref _on_received(data: Array[U8] iso): ReadAction =>
    _buf.append(String.from_iso_array(consume data))
    try
      while true do
        let idx = _buf.find("\r\n")?
        let line: String val = _buf.substring(0, idx)
        _buf.trim_in_place((idx + 2).usize())

        if line.at("PING ", 0) then
          _conn.send("PONG " + line.substring(5) + "\r\n")
        elseif line.contains(" 001 " + _bot_nick) then
          _conn.send("JOIN " + _cfg.channel + "\r\n")
        elseif line.contains(" 366 " + _bot_nick + " " + _cfg.channel) then
          _joined = true
          while _pending.size() > 0 do
            try _conn.send(_pending.shift()?) end
          end
        end
      end
    end
    if _buf.size() == 0 then
      _buf = String(256)
    end
    KeepReading

  fun ref _on_connection_failure(reason: ConnectionFailureReason) =>
    None

  fun ref _on_closed() =>
    _joined = false
