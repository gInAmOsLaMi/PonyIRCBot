use "collections"
use "files"
use "net"
use "random"
use "time"
use "../config"
use "../db"

interface tag ScoreObserver
  be notify_score_changed()

actor GameEngine is (TimeoutReceiver & GameDataReceiver)
  """
  Coordinates up to 2 simultaneous non-conflicting IRC games, each with its
  own Pony<GameName> IRC bot, PostgreSQL JSONB scores, and a strict 3-minute
  (180s) inactivity auto-disconnect timer across all 7 games.
  """
  let _cfg: BotConfig
  let _net_auth: TCPConnectAuth
  let _file_auth: FileAuth
  let _ini_path: String
  var _sink: (ChatSink | None) = None
  var _db: (DbStore | None) = None
  var _score_obs: (ScoreObserver | None) = None
  var _data: GameData
  let _timers: Timers = Timers
  let _rand: Rand = Rand(Time.nanos())

  let _bots: Map[String, GameBotClient] = Map[String, GameBotClient]
  let _round_ids: Map[String, U64] = Map[String, U64]
  let _strikes: Map[String, U8] = Map[String, U8]
  let _round_activity: Map[String, Bool] = Map[String, Bool]
  let _players_acted: Map[String, Set[String]] = Map[String, Set[String]]

  let _trivia: TriviaGame = TriviaGame
  let _trebek: TrebekGame = TrebekGame
  let _duckhunt: DuckHuntGame = DuckHuntGame
  let _twist: TextTwistGame = TextTwistGame
  let _kaos: KaosGame = KaosGame
  let _uno: UnoGame = UnoGame
  let _monopoly: MonopolyGame = MonopolyGame

  new create(
    cfg: BotConfig,
    net_auth: TCPConnectAuth,
    file_auth: FileAuth,
    data: GameData,
    ini_path: String = "games")
  =>
    _cfg = cfg
    _net_auth = net_auth
    _file_auth = file_auth
    _data = data
    _ini_path = ini_path

  be attach_sink(sink: ChatSink) =>
    _sink = sink

  be attach_db(db: DbStore) =>
    _db = db

  be attach_score_observer(obs: ScoreObserver) =>
    _score_obs = obs

  be set_trebek_clues(clues: Array[TrebekClue] val) =>
    _trebek.set_clues(clues)

  be set_monopoly_win_points(pts: U64) =>
    _monopoly.set_win_points(pts)

  be on_game_data_reloaded(game_data: GameData) =>
    _data = game_data
    _say_main("✅ Game data reloaded from PostgreSQL!")

  be on_chat(sender: String, target: String, text: String) =>
    if (target == _cfg.nick) or target.at("Pony", 0) then
      try _mark_activity("uno", sender)? end
      _uno.on_pm(sender, text, _bot_sink("uno"))
      return
    end

    if target != _cfg.channel then return end

    let low: String val = text.lower()

    if low == "!games" then
      _say_main(
        "🎮 Games (Max 2 at once | Auto-off after 3 idle rounds): " +
        "Plain-text [!trivia | !trebek | !texttwist | !kaos] + " +
        "Commands [!duckhunt | !uno | !monopoly] | !stop <game> | !stopgame | !score | !top")
      return
    elseif (low == "!stopgame") or (low == "!stop") then
      if _active_count() > 0 then
        _reset_all()
        _say_main("🛑 Stopped all active games.")
      end
      return
    elseif low.at("!stop ", 0) then
      let g: String val = low.substring(6)
      if _stop_single(g) then
        _say_main("🛑 Stopped " + g + ".")
      end
      return
    elseif (low == "!score") or (low == "!scores") then
      match (_db, _sink)
      | (let db: DbStore, let s: ChatSink) =>
        db.query_score(sender, _cfg.channel, s)
      end
      return
    elseif (low == "!top") or (low == "!top5") then
      match (_db, _sink)
      | (let db: DbStore, let s: ChatSink) =>
        db.query_top(_cfg.channel, s)
      end
      return
    elseif low == "!reloadgames" then
      match \exhaustive\ _db
      | let db: DbStore => db.reload_game_data()
      | None => None
      end
      return
    else
      None
    end

    if _try_start_game(sender, low) then return end
    if _active_count() > 0 then _route_active_games(sender, text, low) end
  fun _active_count(): USize =>
    var c: USize = 0
    if _trivia.active then c = c + 1 end
    if _trebek.active then c = c + 1 end
    if _duckhunt.active then c = c + 1 end
    if _twist.active then c = c + 1 end
    if _kaos.active then c = c + 1 end
    if _uno.active then c = c + 1 end
    if _monopoly.active then c = c + 1 end
    c

  fun _has_plaintext_game(): Bool =>
    _trivia.active or _trebek.active or _twist.active or _kaos.active

  fun _has_command_game(): Bool =>
    _duckhunt.active or _uno.active or _monopoly.active

  fun _command_game_count(): USize =>
    var c: USize = 0
    if _duckhunt.active then c = c + 1 end
    if _uno.active then c = c + 1 end
    if _monopoly.active then c = c + 1 end
    c

  fun _is_plaintext_cmd(low: String): Bool =>
    (low == "!trivia") or (low == "!trebek") or
    (low == "!texttwist") or (low == "!kaos")

  fun _is_command_cmd(low: String): Bool =>
    (low == "!duckhunt") or (low == "!uno") or (low == "!monopoly")

  fun _is_game_start_cmd(low: String): Bool =>
    _is_plaintext_cmd(low) or _is_command_cmd(low)

  fun ref _try_start_game(sender: String, low: String): Bool =>
    if not _is_game_start_cmd(low) then return false end

    if _active_count() >= 2 then
      _say_main("⚠️ Max 2 games can run at once! Use !stop <game> first.")
      return true
    end

    if _is_plaintext_cmd(low) and _has_plaintext_game() then
      _say_main(
        "⚠️ A Q&A/word game is already running! Pair it with !duckhunt, !uno, or !monopoly.")
      return true
    end

    if _is_command_cmd(low) and _has_plaintext_game() and (_command_game_count() >= 1) then
      _say_main(
        "⚠️ A Q&A/word game + command game already running! Stop one first.")
      return true
    end

    try
      if (low == "!trivia") and (not _trivia.active) then
        (let msg, let secs) = _trivia.start(_data, _rand)?
        _start_slot("trivia", "Trivia", msg, secs)
      elseif (low == "!trebek") and (not _trebek.active) then
        (let msg, let secs) = _trebek.start(_rand)
        _start_slot("trebek", "Trebek", msg, secs)
      elseif (low == "!duckhunt") and (not _duckhunt.active) then
        (let msg, let secs) = _duckhunt.start(_rand)
        _start_slot("duckhunt", "DuckHunt", msg, secs)
      elseif (low == "!texttwist") and (not _twist.active) then
        (let msg, let secs) = _twist.start(_data, _rand)?
        _start_slot("twist", "Twist", msg, secs)
      elseif (low == "!kaos") and (not _kaos.active) then
        (let msg, let secs) = _kaos.start(_data, _rand)?
        _start_slot("kaos", "Kaos", msg, secs)
      elseif (low == "!uno") and (not _uno.active) then
        _start_slot("uno", "Uno", _uno.init(sender), 45)
      elseif (low == "!monopoly") and (not _monopoly.active) then
        _start_slot("monopoly", "Monopoly", _monopoly.init(sender), 45)
      end
    end
    true

  fun ref _route_active_games(sender: String, text: String, low: String) =>
    if _duckhunt.active and ((low == "!bang") or (low == "!bef")) then
      try _mark_activity("duckhunt", sender)? end
      (let fin, let pts, let msg) = _duckhunt.on_chat(sender, low)
      _handle_step("duckhunt", sender, fin, pts, msg)
      return
    end

    if _uno.active and
      ((low == "!join") or (low == "!startuno") or
      (low == "!draw") or low.at("!play ", 0))
    then
      try _mark_activity("uno", sender)? end
      (let fin, let pts, let msg) =
        _uno.on_chat(sender, text, _rand, _bot_sink("uno"))
      _handle_step("uno", sender, fin, pts, msg)
      return
    end

    if _monopoly.active and
      ((low == "!join") or (low == "!startmono") or
      (low == "!roll") or (low == "!buy") or (low == "!cash"))
    then
      try _mark_activity("monopoly", sender)? end
      (let fin, let pts, let msg) = _monopoly.on_chat(sender, text, _rand)
      _handle_step("monopoly", sender, fin, pts, msg)
      return
    end

    if _trebek.active then
      (let sched, let pts, let msg, let next_secs) =
        _trebek.on_chat(sender, text, _rand)
      if (pts > 0) or (msg.size() > 0) then try _mark_activity("trebek", sender)? end end
      if pts > 0 then _push_score(sender, "trebek", pts) end
      if msg.size() > 0 then _say_slot("trebek", msg) end
      if sched then _bump_timer("trebek", next_secs) end
    elseif _trivia.active then
      (let fin, let pts, let msg) = _trivia.on_chat(sender, text)
      if (pts > 0) or (msg.size() > 0) then try _mark_activity("trivia", sender)? end end
      _handle_step("trivia", sender, fin, pts, msg)
    elseif _twist.active then
      (let fin, let pts, let msg) = _twist.on_chat(sender, text)
      if (pts > 0) or (msg.size() > 0) then try _mark_activity("twist", sender)? end end
      _handle_step("twist", sender, fin, pts, msg)
    elseif _kaos.active then
      (let fin, let pts, let msg) = _kaos.on_chat(sender, text)
      if (pts > 0) or (msg.size() > 0) then try _mark_activity("kaos", sender)? end end
      _handle_step("kaos", sender, fin, pts, msg)
    end
  be on_timeout(round_id: U64) =>
    if _trivia.active and (_get_rid("trivia") == round_id) then
      let msg = _trivia.on_timeout()
      try
        if not _round_activity("trivia")? then
          if _check_strikes("trivia", msg)? then return end
        else
          _strikes("trivia") = 0
        end
        _reset_round_activity("trivia")
        try
          (let next_msg, let secs) = _trivia.start(_data, _rand)?
          _bump_timer("trivia", secs)
          _say_slot("trivia", msg + " | " + next_msg)
        else
          _say_slot("trivia", msg)
          _stop_single("trivia")
        end
      end
    elseif _trebek.active and (_get_rid("trebek") == round_id) then
      (let keep, let msg, let next_secs) = _trebek.on_timeout(_rand)
      try
        if not _round_activity("trebek")? then
          if _check_strikes("trebek", msg)? then return end
        else
          _strikes("trebek") = 0
        end
        _reset_round_activity("trebek")
        if keep and _trebek.active then
          _bump_timer("trebek", next_secs)
          _say_slot("trebek", msg)
        else
          _say_slot("trebek", msg)
          _stop_single("trebek")
        end
      end
    elseif _duckhunt.active and (_get_rid("duckhunt") == round_id) then
      (let keep, let msg, let next_secs) = _duckhunt.on_timeout()
      try
        if not _round_activity("duckhunt")? then
          if _check_strikes("duckhunt", msg)? then return end
        else
          _strikes("duckhunt") = 0
        end
        _reset_round_activity("duckhunt")
        if not keep then
          (let next_msg, let s2) = _duckhunt.start(_rand)
          _bump_timer("duckhunt", s2)
          _say_slot("duckhunt", msg + " | " + next_msg)
        else
          _bump_timer("duckhunt", next_secs)
          _say_slot("duckhunt", msg)
        end
      end
    elseif _twist.active and (_get_rid("twist") == round_id) then
      let msg = _twist.on_timeout()
      try
        if not _round_activity("twist")? then
          if _check_strikes("twist", msg)? then return end
        else
          _strikes("twist") = 0
        end
        _reset_round_activity("twist")
        try
          (let next_msg, let secs) = _twist.start(_data, _rand)?
          _bump_timer("twist", secs)
          _say_slot("twist", msg + " | " + next_msg)
        else
          _say_slot("twist", msg)
          _stop_single("twist")
        end
      end
    elseif _kaos.active and (_get_rid("kaos") == round_id) then
      let msg = _kaos.on_timeout()
      try
        if not _round_activity("kaos")? then
          if _check_strikes("kaos", msg)? then return end
        else
          _strikes("kaos") = 0
        end
        _reset_round_activity("kaos")
        try
          (let next_msg, let secs) = _kaos.start(_data, _rand)?
          _bump_timer("kaos", secs)
          _say_slot("kaos", msg + " | " + next_msg)
        else
          _say_slot("kaos", msg)
          _stop_single("kaos")
        end
      end
    elseif _uno.active and (_get_rid("uno") == round_id) then
      let msg = "⏳ UNO idle..."
      try
        let set = _players_acted("uno")?
        if set.size() == 0 then
          try
            if _check_strikes("uno", msg)? then return end
          end
        else
          _strikes("uno") = 0
        end
      else
        // No players acted yet, treat as empty
        try
          if _check_strikes("uno", msg)? then return end
        end
      end
      _reset_round_activity("uno")
      _bump_timer("uno", 45)
    elseif _monopoly.active and (_get_rid("monopoly") == round_id) then
      let msg = "⏳ Monopoly idle..."
      try
        let set = _players_acted("monopoly")?
        if set.size() == 0 then
          try
            if _check_strikes("monopoly", msg)? then return end
          end
        else
          _strikes("monopoly") = 0
        end
      else
        // No players acted yet, treat as empty
        try
          if _check_strikes("monopoly", msg)? then return end
        end
      end
      _reset_round_activity("monopoly")
      _bump_timer("monopoly", 45)
    end

  be shutdown() =>
    _reset_all()
    _timers.dispose()

  fun ref _handle_step(
    key: String,
    sender: String,
    fin: Bool,
    pts: U64,
    msg: String)
  =>
    if (pts > 0) or (msg.size() > 0) then try _mark_activity(key, sender)? end end
    if pts > 0 then _push_score(sender, key, pts) end
    if msg.size() > 0 then _say_slot(key, msg) end
    if fin then
      _stop_single(key)
    elseif ((key == "uno") or (key == "monopoly")) and (msg.size() > 0) then
      _bump_timer(key, 45)
    end

  fun ref _mark_activity(key: String, sender: String) ? =>
    _round_activity(key) = true
    if (key == "uno") or (key == "monopoly") then
      try
        let set = _players_acted(key)?
        set.add(sender)
      else
        // Create new set if not exists
        _players_acted(key) = Set[String]
        _players_acted(key)?.add(sender)
      end
    end

  fun ref _check_strikes(key: String, last_msg: String): Bool ? =>
    let strikes = (_strikes(key)? + 1)
    _strikes(key) = strikes
    if strikes >= 3 then
      _say_slot(
        key,
        last_msg +
        " | 💤 No answers/activity for 3 rounds — auto-disconnecting. Bye!")
      _stop_single(key)
      return true
    end
    false

  fun ref _reset_round_activity(key: String) =>
    _round_activity(key) = false
    try
      let set = _players_acted(key)?
      set.clear()
    else
      // No set exists yet, nothing to clear
      None
    end

  fun ref _start_slot(
    key: String,
    bot_suffix: String,
    msg: String,
    secs: U64)
  =>
    _reset_round_activity(key)
    _strikes(key) = 0
    _bots(key) = GameBotClient(_net_auth, _cfg, bot_suffix)
    _bump_timer(key, secs)
    _say_slot(key, msg)

  fun ref _stop_single(key: String): Bool =>
    var stopped = false
    if key == "trivia" then
      stopped = _trivia.active
      _trivia.reset()
    elseif key == "trebek" then
      stopped = _trebek.active
      _trebek.reset()
    elseif key == "duckhunt" then
      stopped = _duckhunt.active
      _duckhunt.reset()
    elseif key == "twist" then
      stopped = _twist.active
      _twist.reset()
    elseif key == "kaos" then
      stopped = _kaos.active
      _kaos.reset()
    elseif key == "uno" then
      stopped = _uno.active
      _uno.reset()
    elseif key == "monopoly" then
      stopped = _monopoly.active
      _monopoly.reset()
    end
    _round_ids(key) = _get_rid(key) + 1
    try (_, _) = _strikes.remove(key)? end
    try (_, _) = _round_activity.remove(key)? end
    try (_, _) = _players_acted.remove(key)? end
    try
      (_, let gb) = _bots.remove(key)?
      gb.stop()
    end
    stopped

  fun ref _reset_all() =>
    _stop_single("trivia")
    _stop_single("trebek")
    _stop_single("duckhunt")
    _stop_single("twist")
    _stop_single("kaos")
    _stop_single("uno")
    _stop_single("monopoly")

  fun _get_rid(key: String): U64 =>
    try _round_ids(key)? else 0 end

  fun ref _bump_timer(key: String, secs: U64) =>
    let base: U64 =
      if key == "trivia" then 1_000_000
      elseif key == "trebek" then 2_000_000
      elseif key == "duckhunt" then 3_000_000
      elseif key == "twist" then 4_000_000
      elseif key == "kaos" then 5_000_000
      elseif key == "uno" then 6_000_000
      else 7_000_000
      end
    let cur = _get_rid(key)
    let next = if cur < base then base + 1 else cur + 1 end
    _round_ids(key) = next
    _timers(Timer(RoundTimeoutNotify(this, next), secs * 1_000_000_000, 0))

  fun _bot_sink(key: String): (ChatSink | None) =>
    try _bots(key)? else _sink end

  fun _say_main(msg: String) =>
    match _sink
    | let s: ChatSink => s.say(_cfg.channel, msg)
    end

  fun _say_slot(key: String, msg: String) =>
    match _bot_sink(key)
    | let s: ChatSink => s.say(_cfg.channel, msg)
    end

  fun _push_score(player: String, game_name: String, pts: U64) =>
    match _db
    | let db: DbStore => db.add_score_json(player, game_name, pts)
    end
    match _score_obs
    | let obs: ScoreObserver => obs.notify_score_changed()
    end
