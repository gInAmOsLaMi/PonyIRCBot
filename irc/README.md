# `irc/` Package — Silent TCP Connection & IRC Protocol Actor

This package manages the TCP socket lifecycle, incoming byte framing, backpressure send queuing, dual-channel auto-joining (`channel` and `admin_channel`), live `commands.ini` auto-reload, and clean shutdown for **PonyIRCBot**.

## Files in This Package

| File | Purpose |
| :--- | :--- |
| **`irc.pony`** | Package-level module docstring required by `pony-lint`. |
| **`ircclient.pony`** | Defines the silent `IrcClient` actor that manages networking, sessions, and admin channel logging. |

## How `IrcClient` Works

`IrcClient` is a Pony **actor** implementing `(TCPConnectionActor & ClientLifecycleEventReceiver)`. All socket reads, writes, send queues, and session sets (`_authed_owners`, `_authed_users`) execute sequentially inside the actor's message queue without locks. Terminal stdout/stderr logging is intentionally silent so the bot runs cleanly in the background.

### 1. Connection & Dual-Channel Join
1. **`_on_connected()`**: Sends `NICK <cfg.nick>` and `USER <cfg.ident> 0 * :<cfg.realname>`.
2. **Server Welcome (`001`)**: Joins both `cfg.channel` and `cfg.admin_channel` (when configured).
3. **End of `/NAMES` (`366`)**:
   * Sends `cfg.welcome_msg` to `cfg.channel`.
   * Sends `[ADMIN] Online na ang admin monitor.` to `cfg.admin_channel`.

### 2. Backpressure-Aware Outgoing Queue (`_send_raw`)
* Tracks socket congestion via `_on_throttled()` and `_on_unthrottled()`.
* When throttled, outgoing IRC lines are buffered in `_send_queue` (up to `_max_queue = 100`) and flushed automatically once the socket unthrottles.

### 3. Auto-Reload & Admin Channel Audit Logs (`_on_received`)
* **`PING` / `PONG`**: Responds immediately to server keep-alive checks.
* **Automatic `commands.ini` Reload (`_check_auto_reload`)**: Checks `FileInfo.modified_time` on incoming messages and silently reloads `commands.ini` whenever the file changes on disk.
* **Admin Channel Audit Logs**: Reports `!login`, `!adduser`, `!deluser`, `!reload`, and `!quit` events to `cfg.admin_channel` without exposing passwords.

### 4. Graceful Shutdown (`quit` behaviour)
`be quit(reason: String = "")` sends `QUIT :<reason>\r\n`, clears `_send_queue`, closes `_conn`, disposes `_input`, and disposes all registered `SignalHandler` actors so the runtime exits cleanly.
