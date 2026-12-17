use "collections"
use "random"

class UnoCard
  let color: String
  let value: String
  new create(c: String, v: String) =>
    color = c
    value = v
  fun string(): String => "[" + color + " " + value + "]"

class UnoGame
  """
  Manages multiplayer UNO card game state and turns.
  """
  var active: Bool = false
  let _players: Array[String] = Array[String]
  let _hands: Map[String, Array[UnoCard]] = Map[String, Array[UnoCard]]
  var _top: UnoCard = UnoCard("RED", "5")
  var _turn: USize = 0
  var _started: Bool = false

  fun ref init(host: String): String =>
    reset()
    active = true
    _players.push(host)
    "🃏 [UNO] Started by " + host +
      "! Type !join to join, then !startuno when ready."

  fun ref on_pm(sender: String, text: String, sink: (ChatSink | None)) =>
    if active and _started and (text == "!hand") then
      _send_hand(sender, sink)
    end

  fun ref on_chat(
    sender: String,
    text: String,
    rand: Rand,
    sink: (ChatSink | None))
    : (Bool, U64, String)
  =>
    if not _started then
      if text == "!join" then
        for p in _players.values() do
          if p == sender then return (false, 0, "") end
        end
        _players.push(sender)
        return (false, 0, "🃏 " + sender + " joined UNO! (" +
          _players.size().string() + " players)")
      elseif text == "!startuno" then
        if _players.size() < 2 then
          return (false, 0, "🃏 Need at least 2 players for UNO.")
        end
        _started = true
        _turn = 0
        _top = _draw(rand)
        for p in _players.values() do
          let hand = Array[UnoCard]
          var i: USize = 0
          while i < 5 do
            hand.push(_draw(rand))
            i = i + 1
          end
          _hands(p) = hand
          _send_hand(p, sink)
        end
        return (false, 0, _turn_msg())
      end
      return (false, 0, "")
    end

    try
      let cur = _players(_turn)?
      if sender != cur then return (false, 0, "") end

      if text == "!draw" then
        _hands(sender)?.push(_draw(rand))
        _send_hand(sender, sink)
        _turn = (_turn + 1) % _players.size()
        return (false, 0, "🃏 " + sender + " drew a card. " + _turn_msg())
      elseif text.at("!play ", 0) then
        let parts: Array[String] val = text.substring(6).upper().split(" ")
        if parts.size() != 2 then
          return (false, 0, "🃏 Usage: !play <COLOR> <VALUE> (e.g. !play RED 5)")
        end
        let c_in = parts(0)?
        let v_in = parts(1)?
        let hand = _hands(sender)?

        var found_idx: (USize | None) = None
        for (idx, card) in hand.pairs() do
          if (card.color == c_in) and (card.value == v_in) then
            if (card.color == _top.color) or (card.value == _top.value) or
              (card.color == "WILD")
            then
              found_idx = idx
              break
            end
          end
        end

        match found_idx
        | let idx: USize =>
          _top = hand.delete(idx)?
          if hand.size() == 0 then
            reset()
            return (true, 30, "🎉 UNO WINNER: " + sender + "! (+30 pts)")
          end
          let uno_alert =
            if hand.size() == 1 then
              "🔥 UNO! " + sender + " has 1 card left! "
            else
              ""
            end
          _send_hand(sender, sink)
          _turn = (_turn + 1) % _players.size()
          return (false, 0, uno_alert + _turn_msg())
        else
          return (false, 0, "🃏 Cannot play that card on " + _top.string())
        end
      end
    end
    (false, 0, "")

  fun ref _draw(rand: Rand): UnoCard =>
    let colors = ["RED"; "BLUE"; "GREEN"; "YELLOW"]
    let values = ["0"; "1"; "2"; "3"; "4"; "5"; "6"; "7"; "8"; "9"; "SKIP"; "REVERSE"; "+2"]
    try
      UnoCard(colors(rand.int(4).usize())?, values(rand.int(13).usize())?)
    else
      UnoCard("RED", "0")
    end

  fun _send_hand(player: String, sink: (ChatSink | None)) =>
    try
      let hand = _hands(player)?
      let out = recover iso String(64) end
      out.append("🃏 Your UNO cards: ")
      for card in hand.values() do
        out.append(card.string())
        out.append(" ")
      end
      out.append("| Top card: ")
      out.append(_top.string())
      match sink
      | let s: ChatSink => s.say(player, consume out)
      end
    end

  fun _turn_msg(): String =>
    try
      let p = _players(_turn)?
      "🃏 Top card: " + _top.string() + " | Turn: " + p +
        " (!play <color> <val> or !draw | PM !hand)"
    else
      ""
    end

  fun ref reset() =>
    active = false
    _players.clear()
    _hands.clear()
    _started = false
    _turn = 0
