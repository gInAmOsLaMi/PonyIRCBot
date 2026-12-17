use "random"

class DuckHuntGame
  """
  Manages Duck Hunt timing, shooting (!bang), and befriending (!bef).
  """
  var active: Bool = false
  var _flying: Bool = false

  fun ref start(rand: Rand): (String, U64) =>
    active = true
    _flying = false
    let delay = rand.int(5) + 3
    ("🌲 [DUCK HUNT] Watch the forest... a duck is coming!", delay)

  fun ref on_chat(sender: String, text: String): (Bool, U64, String) =>
    if not _flying then
      if (text == "!bang") or (text == "!bef") then
        return (false, 0, "💥 " + sender + " fired too early! No duck yet!")
      end
      return (false, 0, "")
    end

    if text == "!bang" then
      active = false
      return (true, 15, "🔫 BANG! " + sender + " hit the duck!")
    elseif text == "!bef" then
      active = false
      return (true, 15, "💖 " + sender + " befriended the duck!")
    end
    (false, 0, "")

  fun ref on_timeout(): (Bool, String, U64) =>
    if not _flying then
      _flying = true
      (true, "🦆 QUACK! The duck flew out! Type !bang (shoot) or !bef (befriend)!", 15)
    else
      active = false
      (false, "🦆 The duck flew away! No one hit it.", 0)
    end

  fun ref reset() =>
    active = false
    _flying = false
