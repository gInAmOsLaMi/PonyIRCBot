use "collections"
use "random"

class val TrebekClue
  let category: String
  let value: U64
  let question: String
  let answer: String

  new val create(
    category': String,
    value': U64,
    question': String,
    answer': String)
  =>
    category = category'
    value = value'
    question = question'
    answer = answer'

class TrebekGame
  """
  Pony port of epitron/trebek: continuous Jeopardy-style trivia with
  categories, dollar values, !next skip, and progressive hints.
  """
  var active: Bool = false
  var _clues: Array[TrebekClue] val = recover val Array[TrebekClue] end
  var _cur: (TrebekClue | None) = None
  var _stage: USize = 0

  fun ref set_clues(clues: Array[TrebekClue] val) =>
    if clues.size() > 0 then
      _clues = clues
    else
      // Fallback clues - will be replaced by JSON migration on first run
      _clues =
        recover val
          [ TrebekClue("GENERAL", 200, "Waiting for JSON data to load...", "Please wait")
          ]
        end
    end

  fun ref start(rand: Rand): (String, U64) =>
    active = true
    _next_clue(rand)

  fun ref _next_clue(rand: Rand): (String, U64) =>
    _stage = 0
    try
      let idx = rand.int(_clues.size().u64()).usize()
      let c = _clues(idx)?
      _cur = c
      ("📺 [JEOPARDY | " + c.category + " — $" + c.value.string() + "] " +
        c.question, 15)
    else
      active = false
      ("📺 Walay available Jeopardy clues.", 0)
    end

  fun ref on_chat(sender: String, text: String, rand: Rand): (Bool, U64, String, U64) =>
    // Returns: (schedule_next_timer, pts_won, message, next_secs)
    if text == "!next" then
      match _cur
      | let c: TrebekClue =>
        (let next_msg, let secs) = _next_clue(rand)
        return (true, 0, "⏭️ Skipped by " + sender + "! Answer: " + c.answer +
          " | " + next_msg, secs)
      end
    end

    match _cur
    | let c: TrebekClue =>
      if _matches(text, c.answer) then
        let pts = c.value
        (let next_msg, let secs) = _next_clue(rand)
        return (true, pts, "🎉 CORRECT " + sender + "! '" + c.answer +
          "' (+$" + pts.string() + ") | " + next_msg, secs)
      end
    end
    (false, 0, "", 0)

  fun ref on_timeout(rand: Rand): (Bool, String, U64) =>
    match _cur
    | let c: TrebekClue =>
      if _stage == 0 then
        _stage = 1
        return (true, "💡 Hint: " + _make_hint(c.answer, false), 15)
      elseif _stage == 1 then
        _stage = 2
        return (true, "💡 Last Hint: " + _make_hint(c.answer, true), 10)
      else
        (let next_msg, let secs) = _next_clue(rand)
        return (true, "⏰ Time's up! The answer was: " + c.answer + " | " +
          next_msg, secs)
      end
    end
    active = false
    (false, "", 0)

  fun _matches(guess_raw: String, ans_raw: String): Bool =>
    let g: String val = guess_raw.lower()
    let a: String val = ans_raw.lower()
    if g == a then return true end
    // Support Jeopardy "What is X?" / "What's X?" or "Who is X?" / "Who's X?" phrasing
    if g.at("what is ", 0) and (g.substring(8) == a) then return true end
    if g.at("what's ", 0) and (g.substring(6) == a) then return true end
    if g.at("who is ", 0) and (g.substring(7) == a) then return true end
    if g.at("who's ", 0) and (g.substring(5) == a) then return true end
    false

  fun _make_hint(ans: String, reveal_half: Bool): String =>
    let out = recover iso String(ans.size()) end
    var i: USize = 0
    for ch in ans.values() do
      if ch == ' ' then
        out.push(' ')
      elseif (i == 0) or (reveal_half and ((i % 2) == 0)) then
        out.push(ch)
      else
        out.push('_')
      end
      i = i + 1
    end
    consume out

  fun ref reset() =>
    active = false
    _cur = None
    _stage = 0
