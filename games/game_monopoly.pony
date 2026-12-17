use "collections"
use "random"

class MonoTile
  let name: String
  let price: I64
  let rent: I64
  var owner: String = ""
  new create(n: String, p: I64, r: I64) =>
    name = n
    price = p
    rent = r

class MonopolyGame
  """
  Manages Cebu-themed multiplayer Monopoly board state and turns.
  """
  var active: Bool = false
  let _players: Array[String] = Array[String]
  let _cash: Map[String, I64] = Map[String, I64]
  let _pos: Map[String, USize] = Map[String, USize]
  let _board: Array[MonoTile] = Array[MonoTile]
  var _turn: USize = 0
  var _started: Bool = false
  var _win_points: U64 = 30

  new create() =>
    _board.push(MonoTile("GO (Start)", 0, 0))
    _board.push(MonoTile("Colon Street", 100, 25))
    _board.push(MonoTile("Fuente Osmena", 140, 35))
    _board.push(MonoTile("IT Park", 200, 50))
    _board.push(MonoTile("Ayala Center", 240, 60))
    _board.push(MonoTile("SM Seaside", 280, 70))
    _board.push(MonoTile("Mactan Airport", 320, 80))
    _board.push(MonoTile("Liloan Beach", 360, 90))

  fun ref set_win_points(pts: U64) =>
    _win_points = pts

  fun ref init(host: String): String =>
    reset()
    for tile in _board.values() do
      tile.owner = ""
    end
    active = true
    _players.push(host)
    "🎲 [MONOPOLY] Started by " + host +
      "! Type !join to join, then !startmono when ready."

  fun ref on_chat(sender: String, text: String, rand: Rand): (Bool, U64, String) =>
    if not _started then
      if text == "!join" then
        for p in _players.values() do
          if p == sender then return (false, 0, "") end
        end
        _players.push(sender)
        return (false, 0, "🎲 " + sender + " joined Monopoly!")
      elseif text == "!startmono" then
        if _players.size() < 2 then
          return (false, 0, "🎲 Need at least 2 players for Monopoly.")
        end
        _started = true
        _turn = 0
        for p in _players.values() do
          _cash(p) = 1000
          _pos(p) = 0
        end
        return (false, 0, _turn_msg())
      end
      return (false, 0, "")
    end

    try
      let cur = _players(_turn)?
      if sender != cur then return (false, 0, "") end

      if text == "!cash" then
        let c = _cash(sender)?
        return (false, 0, "💵 " + sender + " has ₱" + c.string())
      elseif text == "!buy" then
        let pos = _pos(sender)?
        let tile = _board(pos)?
        let cash = _cash(sender)?
        if (tile.price > 0) and (tile.owner == "") and (cash >= tile.price) then
          _cash(sender) = cash - tile.price
          tile.owner = sender
          return (false, 0, "🏠 " + sender + " bought " + tile.name +
            " for ₱" + tile.price.string() + "!")
        else
          return (false, 0, "🎲 Cannot buy that property.")
        end
      elseif text == "!roll" then
        let steps = (rand.int(6) + 1).usize() + (rand.int(6) + 1).usize()
        var pos = _pos(sender)? + steps
        var cash = _cash(sender)?
        var go_note = ""

        if pos >= _board.size() then
          pos = pos % _board.size()
          cash = cash + 200
          go_note = "💰 Passed GO (+₱200)! "
        end
        _pos(sender) = pos
        let tile = _board(pos)?
        var msg =
          go_note + "🎲 " + sender + " rolled " + steps.string() +
          " -> Landed on " + tile.name + "."

        if (tile.owner != "") and (tile.owner != sender) then
          cash = cash - tile.rent
          let owner_cash = try _cash(tile.owner)? else 0 end
          _cash(tile.owner) = owner_cash + tile.rent
          msg = msg + " Paid rent ₱" + tile.rent.string() + " to " + tile.owner + "!"
        elseif (tile.price > 0) and (tile.owner == "") then
          msg = msg + " Vacant! Can buy for ₱" + tile.price.string() + " (!buy)"
        end

        _cash(sender) = cash
        if cash <= 0 then
          // Find winner (player with most cash)
          var winner = sender
          var max_cash = cash
          for p in _players.values() do
            let pc = _cash(p)?
            if pc > max_cash then
              max_cash = pc
              winner = p
            end
          end
          reset()
          return (true, _win_points, msg + " 💸 " + sender + " bankrupt! " + winner + " wins! (+" + _win_points.string() + " pts)")
        end

        _turn = (_turn + 1) % _players.size()
        return (false, 0, msg + " [Cash: ₱" + cash.string() + "] | " + _turn_msg())
      end
    end
    (false, 0, "")

  fun _turn_msg(): String =>
    try
      let p = _players(_turn)?
      "🎲 Turn: " + p + " — Type !roll (or !buy / !cash)"
    else
      ""
    end

  fun ref reset() =>
    active = false
    _players.clear()
    _cash.clear()
    _pos.clear()
    _started = false
    _turn = 0
