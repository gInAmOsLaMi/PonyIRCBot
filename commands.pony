"""
IRC message parsing, INI-driven command router, and user persistence.
"""

use "collections"
use "files"
use "ini"
use "../config"

type CommandMap is Map[String, String] val
type UserMap is Map[String, String] ref

class val BotReply
  """
  Raw IRC line to send back to the server.
  """
  let raw_irc: String
  new val create(raw_irc': String) => raw_irc = raw_irc'

class val BotQuit
  """
  Signals the client to disconnect cleanly.
  """
  let reason: String
  new val create(reason': String) => reason = reason'

class val BotReload
  """
  Signals the client to reload commands.ini from disk.
  """
  let reply_to: String
  let sender: String
  new val create(reply_to': String, sender': String) =>
    reply_to = reply_to'
    sender = sender'

type BotAction is (BotReply | BotQuit | BotReload | None)

primitive CommandLoader
  """
  Loads dynamic trigger -> reply pairs from commands.ini.
  """
  fun load(auth: FileAuth, path_str: String): CommandMap ? =>
    let path = FilePath(auth, path_str)
    match OpenFile(path)
    | let file: File =>
      let parsed = IniParse(file.lines())?
      let sec = parsed("replies")?
      let out = recover iso Map[String, String] end
      for (k, v) in sec.pairs() do
        out(k) = v
      end
      consume out
    else
      error
    end

primitive UserStore
  """
  Loads and saves registered users (username -> password) in users.ini.
  """
  fun load(auth: FileAuth, path_str: String = "users.ini"): UserMap =>
    let out = Map[String, String]
    try
      let path = FilePath(auth, path_str)
      match OpenFile(path)
      | let file: File =>
        let parsed = IniParse(file.lines())?
        let sec = parsed("users")?
        for (k, v) in sec.pairs() do
          out(k) = v
        end
      end
    end
    out

  fun save(auth: FileAuth, users: UserMap, path_str: String = "users.ini"): Bool =>
    let path = FilePath(auth, path_str)
    match CreateFile(path)
    | let file: File =>
      file.set_length(0)
      file.print("[users]")
      for (u, p) in users.pairs() do
        file.print(u + " = " + p)
      end
      file.dispose()
      true
    else
      false
    end

primitive IrcParser
  """
  Stateless helper for extracting IRC message fields.
  """
  fun sender_nick(line: String): String ? =>
    if not line.at(":", 0) then error end
    let bang = line.find("!")?
    line.substring(1, bang)

  fun privmsg(line: String): (String, String, String) ? =>
    let sender = sender_nick(line)?
    let p_idx = line.find(" PRIVMSG ")?
    let rest: String = line.substring(p_idx + 9)
    let colon = rest.find(" :")?
    let target: String = rest.substring(0, colon)
    let text: String = rest.substring(colon + 2)
    (sender, target, text)
primitive BotCommands
  """
  Routes incoming messages against built-in and INI-loaded commands.
  """
  fun handle_parsed(
    cfg: BotConfig,
    cmds: CommandMap,
    users: UserMap,
    authed_owners: Set[String],
    authed_users: Set[String],
    file_auth: FileAuth,
    sender: String,
    target: String,
    text: String)
    : BotAction
  =>
    try
      let is_pm = target == cfg.nick
      if is_pm and (text == "\x01VERSION\x01") then
        let ver: String =
          "NOTICE " + sender + " :\x01VERSION " + cfg.version + "\x01\r\n"
        return BotReply(ver)
      end

      let reply_to = if is_pm then sender else target end
      let is_owner = authed_owners.contains(sender)
      let is_authed = is_owner or authed_users.contains(sender)

      if (text == "!login") or text.at("!login ", 0) then
        if not is_pm then
          return BotReply(
            "PRIVMSG " + reply_to + " :" + sender +
            ": I-PM ko para mag-login (/msg " + cfg.nick +
            " !login <pass>) aron dili makita imong password.\r\n")
        end
        if text == "!login" then
          return BotReply(
            "PRIVMSG " + sender +
            " :Gamit: !login <owner_pass> o !login <username> <password>\r\n")
        end
        let arg: String = text.substring(7)
        if arg == cfg.owner_pass then
          authed_owners.set(sender)
          return BotReply(
            "PRIVMSG " + sender +
            " :Malampuson ang pag-login! Owner na ka karon.\r\n")
        end

        let parts = arg.split(" ")
        if parts.size() == 2 then
          let uname = parts(0)?
          let upass = parts(1)?
          try
            if users(uname)? == upass then
              authed_users.set(sender)
              return BotReply(
                "PRIVMSG " + sender + " :Welcome " + uname +
                "! Naka-login na ka.\r\n")
            end
          end
        end
        return BotReply(
          "PRIVMSG " + sender + " :Sayop nga username o password.\r\n")

      elseif text == "!logout" then
        if is_authed then
          authed_owners.unset(sender)
          authed_users.unset(sender)
          return BotReply(
            "PRIVMSG " + reply_to + " :Naka-logout na ka, " + sender +
            ".\r\n")
        else
          return BotReply(
            "PRIVMSG " + reply_to + " :Wala ka naka-login.\r\n")
        end

      elseif text.at("!adduser ", 0) then
        if not is_owner then
          return BotReply(
            "PRIVMSG " + reply_to +
            " :Owner ra ang makagamit sa !adduser.\r\n")
        end
        let parts = text.substring(9).split(" ")
        if parts.size() != 2 then
          return BotReply(
            "PRIVMSG " + reply_to +
            " :Gamit: !adduser <username> <password>\r\n")
        end
        let uname = parts(0)?
        let upass = parts(1)?
        if (uname.size() == 0) or (upass.size() == 0) then
          return BotReply(
            "PRIVMSG " + reply_to +
            " :Dili pwede blangko ang username o password.\r\n")
        end
        users(uname) = upass
        if UserStore.save(file_auth, users) then
          return BotReply(
            "PRIVMSG " + reply_to + " :Na-save na si user '" + uname +
            "' sa users.ini! ✅\r\n")
        else
          return BotReply(
            "PRIVMSG " + reply_to +
            " :Na-add sa memory pero napakyas pag-save sa users.ini. ❌\r\n")
        end

      elseif text.at("!deluser ", 0) then
        if not is_owner then
          return BotReply(
            "PRIVMSG " + reply_to +
            " :Owner ra ang makagamit sa !deluser.\r\n")
        end
        let uname: String = text.substring(9)
        if users.contains(uname) then
          try users.remove(uname)? end
          let saved = UserStore.save(file_auth, users)
          let note = if saved then "ug na-update ang users.ini." else "." end
          return BotReply(
            "PRIVMSG " + reply_to + " :Gitangtang na si '" + uname +
            "' " + note + "\r\n")
        else
          return BotReply(
            "PRIVMSG " + reply_to + " :Wala makit-an si '" + uname + "'.\r\n")
        end

      elseif text == "!users" then
        if not is_owner then
          return BotReply(
            "PRIVMSG " + reply_to +
            " :Owner ra ang makatan-aw sa !users.\r\n")
        end
        if users.size() == 0 then
          return BotReply(
            "PRIVMSG " + reply_to + " :Walay naka-save nga users.\r\n")
        end
        let out = recover iso String(64) end
        out.append("Registered users: ")
        var first = true
        for u in users.keys() do
          if not first then out.append(", ") end
          out.append(u)
          first = false
        end
        return BotReply(
          "PRIVMSG " + reply_to + " :" + (consume out) + "\r\n")

      elseif (text == "!help") or text.at("!help ", 0) then
        let topic: String =
          if text.size() > 6 then text.substring(6) else "" end
        return BotReply(
          "PRIVMSG " + reply_to + " :" + _build_help(cmds, topic) + "\r\n")

      elseif text == "!reload" then
        if is_authed then
          return BotReload(reply_to, sender)
        else
          return BotReply(
            "PRIVMSG " + reply_to +
            " :Pag-login una sa PM (/msg " + cfg.nick +
            " !login ...) aron maka-reload.\r\n")
        end

      elseif text == "!quit" then
        if is_authed then
          return BotQuit(cfg.quit_msg)
        else
          return BotReply(
            "PRIVMSG " + reply_to +
            " :Pag-login una sa PM (/msg " + cfg.nick +
            " !login ...) aron makapalong nako.\r\n")
        end
      end

      let raw_reply = cmds(text)?
      let formatted = _format(raw_reply, sender, reply_to, cfg.owner)
      BotReply("PRIVMSG " + reply_to + " :" + formatted + "\r\n")
    else
      None
    end

  fun _format(
    template: String,
    sender: String,
    channel: String,
    owner: String)
    : String
  =>
    if not template.contains("{") then
      return template
    end

    let s1 = template.clone()
    s1.replace("{sender}", sender)
    s1.replace("{channel}", channel)
    s1.replace("{owner}", owner)
    consume s1

  fun _build_help(cmds: CommandMap, topic: String = ""): String =>
    match topic
    | "login" =>
      "Gamit sa PM ra: /msg <bot> !login <owner_pass> (Owner) o " +
      "/msg <bot> !login <username> <password> (User)"
    | "logout" =>
      "Gamit: !logout — I-end ang imong active admin/user session."
    | "adduser" =>
      "Gamit (Owner ra): !adduser <username> <password> — Mo-save sa users.ini."
    | "deluser" =>
      "Gamit (Owner ra): !deluser <username> — Motangtang og user sa users.ini."
    | "users" =>
      "Gamit (Owner ra): !users — Ipakita ang tanang naka-save nga users."
    | "reload" =>
      "Gamit (Logged-in ra): !reload — I-reload ang commands.ini."
    | "quit" =>
      "Gamit (Logged-in ra): !quit — Palongon ang bot."
    else
      let out = recover iso String(64 + (cmds.size() * 12)) end
      out.append(
        "Commands: !help [cmd], !login, !logout, !adduser, !deluser, " +
        "!users, !reload, !quit")
      for trigger in cmds.keys() do
        out.append(", ")
        out.append(trigger)
      end
      consume out
    end