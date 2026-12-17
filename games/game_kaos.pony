use "collections"
use "random"

class KaosGame
  """
  Manages KAOS rapid-fire category trivia rounds.
  """
  var active: Bool = false
  var _cur: (KaosRound | None) = None
  let _found: Set[String] = Set[String]

  fun ref start(data: GameData, rand: Rand): (String, U64) ? =>
    let idx = rand.int(data.kaos.size().u64()).usize()
    let k = data.kaos(idx)?
    _cur = k
    _found.clear()
    active = true
    let secs = data.timeout_secs + 15
    ("🌪️ [KAOS] Category: " + k.topic + " (" + k.answers.size().string() +
      " answers) — Type fast!", secs)

  fun ref on_chat(sender: String, text: String): (Bool, U64, String) =>
    match _cur
    | let k: KaosRound =>
      let guess: String val = text.lower()
      if _found.contains(guess) then return (false, 0, "") end

      for ans in k.answers.values() do
        if guess == ans.lower() then
          _found.set(guess)
          let done = _found.size() == k.answers.size()
          if done then active = false end
          var msg: String =
            "⚡ " + sender + ": " + ans + " (+5 pts | " +
            _found.size().string() + "/" + k.answers.size().string() + ")"
          if done then
            msg = msg + " — 🏆 All answers found in KAOS!"
          end
          return (done, 5, msg)
        end
      end
    end
    (false, 0, "")

  fun ref on_timeout(): String =>
    active = false
    match _cur
    | let k: KaosRound =>
      "⏰ Time's up in KAOS (" + k.topic + ")! Found: " +
        _found.size().string() + "/" + k.answers.size().string()
    else
      "⏰ Time's up in KAOS!"
    end

  fun ref reset() =>
    active = false
    _cur = None
    _found.clear()
