use "./irc"

class ConsoleNotify is InputNotify
  """
  Reads terminal keyboard input (stdin) to control the IRC bot live.
  """
  let _bot: IrcClient
  let _out: OutStream
  let _default_chan: String
  var _buf: String ref = String

  new iso create(bot: IrcClient, out: OutStream, default_chan: String) =>
    _bot = bot
    _out = out
    _default_chan = default_chan

  fun ref apply(data: Array[U8] iso) =>
    _buf.append(String.from_iso_array(consume data))
    try
      while true do
        let idx = _buf.find("\n")?
        let raw_line: String val = _buf.substring(0, idx)
        _buf.trim_in_place((idx + 1).usize())

        let line: String val =
          recover val
            raw_line.clone() .> strip("\r\n ")
          end

        if line.size() > 0 then
          _handle_command(line)
        end
      end
    end

  fun _handle_command(line: String) =>
    if line.at("/join ", 0) then
      let chan: String = line.substring(6)
      _bot.join_channel(chan)
    elseif line.at("/part ", 0) then
      let chan: String = line.substring(6)
      _bot.part_channel(chan)
    elseif line.at("/say ", 0) then
      try
        let rest: String = line.substring(5)
        let sp = rest.find(" ")?
        let target: String = rest.substring(0, sp)
        let msg: String = rest.substring(sp + 1)
        _bot.say(target, msg)
      else
        _out.print("[CONSOLE] Gamita: /say <#channel|nick> <mensahe>")
      end
    elseif line.at("/raw ", 0) then
      let raw: String = line.substring(5)
      _bot.send_raw_cmd(raw)
    elseif line == "/quit" then
      _bot.quit("")
    elseif line.at("/quit ", 0) then
      let reason: String = line.substring(6)
      _bot.quit(reason)
    elseif line == "/help" then
      _out.print(
        "[CONSOLE] Commands: /join #chan | /part #chan | /say #chan msg | " +
        "/raw CMD | /quit [reason]")
    else
      _bot.say(_default_chan, line)
    end

  fun ref dispose() =>
    _out.print("[STATUS] Terminal console closed")

primitive ConsoleInput
  """
  Attaches ConsoleNotify to env.input so stdin can command the bot.
  """
  fun apply(
    input: InputStream,
    bot: IrcClient,
    out: OutStream,
    default_chan: String)
  =>
    out.print("[CONSOLE] Ready! Type /help para sa terminal commands.")
    input(ConsoleNotify(bot, out, default_chan))
