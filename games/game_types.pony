use "collections"
use "files"
use "time"

class val GameQuestion
  let prompt: String
  let answer: String
  new val create(prompt': String, answer': String) =>
    prompt = prompt'
    answer = answer'

class val TwistRound
  let letters: String
  let words: Array[String] val
  new val create(letters': String, words': Array[String] val) =>
    letters = letters'
    words = words'

class val KaosRound
  let topic: String
  let answers: Array[String] val
  new val create(topic': String, answers': Array[String] val) =>
    topic = topic'
    answers = answers'

class val GameData
  let timeout_secs: U64
  let questions: Array[GameQuestion] val
  let twists: Array[TwistRound] val
  let kaos: Array[KaosRound] val

  new val create(
    timeout': U64,
    questions': Array[GameQuestion] val,
    twists': Array[TwistRound] val,
    kaos': Array[KaosRound] val)
  =>
    timeout_secs = timeout'
    questions = questions'
    twists = twists'
    kaos = kaos'

primitive GameLoader
  """
  Provides default fallback game data when PostgreSQL is unavailable.
  """
  fun load(auth: FileAuth, dir: String = "games"): GameData =>
    var timeout: U64 = 25
    let q_list = recover iso Array[GameQuestion] end
    let t_list = recover iso Array[TwistRound] end
    let k_list = recover iso Array[KaosRound] end

    // Default fallback data
    q_list.push(GameQuestion("What is the capital of the Philippines?", "Manila"))
    q_list.push(GameQuestion("What is the highest mountain in the Philippines?", "Mount Apo"))
    q_list.push(GameQuestion("How many islands are in the Philippines?", "7641"))

    let def_w = recover val ["GINAMOS"; "MANGO"; "SING"; "SONG"; "GAIN"] end
    t_list.push(TwistRound("S O M A N I G", def_w))

    let def_k =
      recover val ["Banana"; "Mango"; "Durian"; "Lansones"; "Guava"] end
    k_list.push(KaosRound("Fruits of the Philippines", def_k))

    GameData(timeout, consume q_list, consume t_list, consume k_list)

interface tag ChatSink
  be say(target: String, msg: String)

interface tag TimeoutReceiver
  be on_timeout(round_id: U64)

class RoundTimeoutNotify is TimerNotify
  let _target: TimeoutReceiver
  let _round_id: U64

  new iso create(target: TimeoutReceiver, round_id: U64) =>
    _target = target
    _round_id = round_id

  fun ref apply(timer: Timer, count: U64): Bool =>
    _target.on_timeout(_round_id)
    false
