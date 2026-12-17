use "constrained_types"
use "signals"
use "./irc"

class ShutdownLogNotify is SignalNotify
  """
  Logs incoming OS termination/interrupt signals silently.
  """
  let _out: OutStream
  let _name: String

  new iso create(out: OutStream, name: String) =>
    _out = out
    _name = name

  fun ref apply(count: U32): Bool =>
    true

class ShutdownCleanupNotify is SignalNotify
  """
  Triggers a clean IRC QUIT and disposes resources on shutdown.
  """
  let _client: IrcClient
  let _out: OutStream
  let _err: OutStream

  new iso create(client: IrcClient, out: OutStream, err: OutStream) =>
    _client = client
    _out = out
    _err = err

  fun ref apply(count: U32): Bool =>
    _client.quit("Napalong na si bot (Lifecycle). Babay!")
    false

  fun ref disposed() =>
    None

  fun ref registration_failed(reason: SignalRegistrationError) =>
    None

primitive Lifecycle
  """
  Attaches SIGINT and SIGTERM hooks for graceful bot termination.
  """
  fun apply(auth: SignalAuth, bot: IrcClient, out: OutStream, err: OutStream) =>
    let signals = [(Sig.int(), "SIGINT"); (Sig.term(), "SIGTERM")]

    for (raw_sig, name) in signals.values() do
      match \exhaustive\ MakeHandleableSignal(raw_sig)
      | let sig: HandleableSignal =>
        let log_h = SignalHandler(auth, ShutdownLogNotify(out, name), sig)
        bot.register_signal_handler(log_h)

        let clean_notify = ShutdownCleanupNotify(bot, out, err)
        let clean_h =
          SignalHandler(auth, consume clean_notify, sig where wait = true)
        bot.register_signal_handler(clean_h)
      | let _: ValidationFailure =>
        None
      end
    end
