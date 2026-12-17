use "collections"
use "random"

class TextTwistGame
  """
  Manages Text Twist scrambled letters and valid word tracking.
  """
  var active: Bool = false
  var _cur: (TwistRound | None) = None
  let _found: Set[String] = Set[String]

  fun ref start(data: GameData, rand: Rand): (String, U64) ? =>
    let idx = rand.int(data.twists.size().u64()).usize()
    let t = data.twists(idx)?
    _cur = t
    _found.clear()
    active = true
    let secs = data.timeout_secs + 15
    ("🔤 [TEXT TWIST] Form words from: [ " + t.letters +
      " ] (" + t.words.size().string() + " words)", secs)

  fun ref on_chat(sender: String, text: String): (Bool, U64, String) =>
    match _cur
    | let t: TwistRound =>
      let guess: String val = text.upper()
      if _found.contains(guess) then return (false, 0, "") end

      for w in t.words.values() do
        if guess == w.upper() then
          _found.set(guess)
          let pts = guess.size().u64() * 2
          let done = _found.size() == t.words.size()
          if done then active = false end
          var msg: String =
            "✅ " + sender + " found '" + guess + "' (+" + pts.string() +
            " pts | " + _found.size().string() + "/" + t.words.size().string() + ")"
          if done then
            msg = msg + " — 🏆 All words found in Text Twist!"
          end
          return (done, pts, msg)
        end
      end
    end
    (false, 0, "")

  fun ref on_timeout(): String =>
    active = false
    match _cur
    | let t: TwistRound =>
      "⏰ Time's up in Text Twist! Found: " + _found.size().string() + "/" +
        t.words.size().string() + " words."
    else
      "⏰ Time's up in Text Twist!"
    end

  fun ref reset() =>
    active = false
    _cur = None
    _found.clear()
