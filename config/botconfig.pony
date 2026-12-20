"""
Immutable configuration model and strict INI file loader for PonyIRCBot.
"""

use "files"
use "ini"

class val BotConfig
  """
  Read-only bot configuration loaded strictly from an INI file.
  """
  let host: String
  let port: String
  let nick: String
  let ident: String
  let realname: String
  let channel: String
  let admin_channel: String
  let owner: String
  let owner_pass: String
  let welcome_msg: String
  let quit_msg: String
  let version: String
  let debug: Bool
  // Web portal ports (optional [web] ini section; defaults 8080/8081).
  let web_http_port: String
  let web_live_port: String

  new val create(
    host': String,
    port': String,
    nick': String,
    ident': String,
    realname': String,
    channel': String,
    admin_channel': String,
    owner': String,
    owner_pass': String,
    welcome_msg': String,
    quit_msg': String,
    version': String,
    debug': Bool,
    web_http_port': String = "8080",
    web_live_port': String = "8081")
  =>
    host = host'
    port = port'
    nick = nick'
    ident = ident'
    realname = realname'
    channel = channel'
    admin_channel = admin_channel'
    owner = owner'
    owner_pass = owner_pass'
    welcome_msg = welcome_msg'
    quit_msg = quit_msg'
    version = version'
    debug = debug'
    web_http_port = web_http_port'
    web_live_port = web_live_port'

primitive ConfigLoader
  """
  Strictly loads all required fields from an INI file.
  """
  fun load(auth: FileAuth, path_str: String): BotConfig ? =>
    let path = FilePath(auth, path_str)
    match OpenFile(path)
    | let file: File =>
      let map = IniParse(file.lines())?
      let srv = map("server")?
      let bot = map("bot")?

      let web_http =
        try
          map("web")?("http_port")?
        else
          "8080"
        end
      let web_live =
        try
          map("web")?("live_port")?
        else
          "8081"
        end

      BotConfig(
        where host' = srv("host")?,
        port' = srv("port")?,
        nick' = bot("nick")?,
        ident' = bot("ident")?,
        realname' = bot("realname")?,
        channel' = bot("channel")?,
        admin_channel' = bot("admin_channel")?,
        owner' = bot("owner")?,
        owner_pass' = bot("owner_pass")?,
        welcome_msg' = bot("welcome_msg")?,
        quit_msg' = bot("quit_msg")?,
        version' = bot("version")?,
        debug' = bot("debug")? == "true",
        web_http_port' = web_http,
        web_live_port' = web_live
      )
    else
      error
    end
