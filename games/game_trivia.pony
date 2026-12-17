use "random"

class TriviaGame
  """
  Manages Trivia round state and answer checking.
  """
  var active: Bool = false
  var _cur_q: (GameQuestion | None) = None

  fun ref start(data: GameData, rand: Rand): (String, U64) ? =>
    let idx = rand.int(data.questions.size().u64()).usize()
    let q = data.questions(idx)?
    _cur_q = q
    active = true
    ("❓ [TRIVIA] " + q.prompt + " (" + data.timeout_secs.string() + "s)",
      data.timeout_secs)

  fun ref on_chat(sender: String, text: String): (Bool, U64, String) =>
    match _cur_q
    | let q: GameQuestion =>
      if text.lower() == q.answer.lower() then
        active = false
        return (true, 10, "🎉 CORRECT " + sender + "! Answer: " + q.answer)
      end
    end
    (false, 0, "")

  fun ref on_timeout(): String =>
    active = false
    match _cur_q
    | let q: GameQuestion => "⏰ Time's up! The answer was -> " + q.answer + " <-"
    else
      "⏰ Time's up in Trivia!"
    end

  fun ref reset() =>
    active = false
    _cur_q = None
