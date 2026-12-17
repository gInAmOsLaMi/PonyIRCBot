# `config/botconfig.pony` — Immutable Bot Configuration

This package defines `BotConfig`, an immutable (`val`) configuration model, and `ConfigLoader`, which strictly parses `bot.ini` at startup.

## Why `class val` Instead of `struct`?

* **`struct`** is reserved strictly for C Foreign Function Interface (C-FFI) memory layouts and lacks runtime type descriptors.
* **`class val`** is the standard Pony way to build read-only data models. Because it is marked `val` (immutable), `Main`, `IrcClient`, and `BotCommands` can read it concurrently with **zero memory copying** and **zero thread locks**.

## Package Dependency Direction

`config/botconfig.pony` only imports `"files"` and `"ini"` from the standard library. Higher-level packages import `config/`:

```text
           config/botconfig.pony
             ▲       ▲       ▲
             │       │       │
   ┌─────────┘       │       └─────────┐
   │                 │                 │
main.pony     irc/ircclient.pony   commands/commands.pony
(use "./config") (use "../config")    (use "../config")
```

## Fields Reference

| Field | Type | Description |
| :--- | :--- | :--- |
| **`host`** | `String` | IRC server hostname (e.g., `"irc.undernet.org"`). |
| **`port`** | `String` | IRC server TCP port (e.g., `"6667"`). |
| **`nick`** | `String` | Primary IRC nickname of the bot (e.g., `"PonyIRCBot"`). |
| **`ident`** | `String` | Username/ident shown in `~ident@host` on `/whois`. |
| **`realname`** | `String` | GECOS / Real Name displayed in `/whois` output. |
| **`channel`** | `String` | Main public channel to auto-join after `001` welcome (e.g., `"#Cybergates"`). |
| **`admin_channel`** | `String` | Private/staff channel for real-time admin activity logs (e.g., `"#Cybergates-admin"`). |
| **`owner`** | `String` | Display name of the bot owner used in `{owner}` template placeholders. |
| **`owner_pass`** | `String` | Master password used via PM `!login <owner_pass>` to gain owner privileges. |
| **`welcome_msg`** | `String` | Greeting message sent to `channel` right after joining (`366` numeric). |
| **`quit_msg`** | `String` | Default reason sent in the `QUIT :...` packet when shutting down. |
| **`version`** | `String` | Reply string sent when a user runs `/ctcp <nick> VERSION`. |
| **`debug`** | `Bool` | Configuration flag stored from `bot.ini`. |

## Loader Usage (`main.pony`)

```pony
use "files"
use "./config"

let file_auth = FileAuth(env.root)
let cfg = ConfigLoader.load(file_auth, "bot.ini")?
```
