# `commands/commands.pony` — Command Router, Parser & User Store

This package parses incoming IRC `PRIVMSG` and CTCP lines, loads dynamic trigger-to-reply mappings from `commands.ini`, persists user accounts to `users.ini`, and returns `BotAction` instructions for `IrcClient`.

## Architecture & Flow

```text
commands.ini ──► CommandLoader.load() ──► CommandMap (Map[String, String] val)
users.ini    ──► UserStore.load()/save() ► UserMap (Map[String, String] ref)
                                                      │
Raw IRC Line ──► IrcParser.privmsg() ──► BotCommands.handle_parsed(...)
                                                      │
                     ┌────────────────────────────────┼────────────────────────────────┐
                     ▼                                ▼                                ▼
              BotReply(raw_irc)                BotReload(...)                   BotQuit(reason)
         (Sends NOTICE / PRIVMSG)       (Reloads commands.ini live)        (Sends QUIT & shuts down)
```

## Public Types & Primitives

| Name | Kind | Description |
| :--- | :--- | :--- |
| **`CommandMap`** | `type` | Alias for `Map[String, String] val` — immutable map of command triggers to reply templates. |
| **`UserMap`** | `type` | Alias for `Map[String, String] ref` — mutable in-memory map of `username -> password`. |
| **`BotReply`** | `class val` | Wraps a raw IRC protocol line (`raw_irc`) ending in `\r\n`. |
| **`BotQuit`** | `class val` | Instructs `IrcClient` to send `QUIT :<reason>` and disconnect. |
| **`BotReload`** | `class val` | Instructs `IrcClient` to re-read `commands.ini` from disk. |
| **`BotAction`** | `type` | Union type `(BotReply \| BotQuit \| BotReload \| None)`. |
| **`CommandLoader`** | `primitive` | Reads `[replies]` from `commands.ini` and builds an immutable `CommandMap`. |
| **`UserStore`** | `primitive` | Loads and saves `[users]` entries in `users.ini`. |
| **`IrcParser`** | `primitive` | Extracts `sender_nick` and `(sender, target, text)` from raw IRC lines. |
| **`BotCommands`** | `primitive` | Evaluates CTCP requests, authentication, user management, and `commands.ini` triggers. |

## Built-in Commands

| Trigger | Access Level | Context | Description |
| :--- | :--- | :--- | :--- |
| `\x01VERSION\x01` | Anyone | CTCP PM | Replies via `NOTICE` with `cfg.version`. |
| `!help [cmd]` | Anyone | Channel / PM | Lists all commands, or shows detailed usage for a specific command (e.g., `!help login`, `!help adduser`). |
| `!login` | Anyone | PM only | Displays `!login` syntax and usage instructions. |
| `!login <owner_pass>` | Owner | PM only | Authenticates the sender's current IRC nick as an owner. |
| `!login <user> <pass>` | Registered User | PM only | Authenticates the sender's current IRC nick as a registered user. |
| `!logout` | Authenticated | Channel / PM | Removes the sender's active owner/user session. |
| `!adduser <user> <pass>` | Owner only | Channel / PM | Adds or updates a user account and saves to `users.ini`. |
| `!deluser <user>` | Owner only | Channel / PM | Deletes a user account and updates `users.ini`. |
| `!users` | Owner only | Channel / PM | Lists all registered usernames stored in `users.ini`. |
| `!reload` | Owner / User | Channel / PM | Manually reloads `commands.ini` from disk. |
| `!quit` | Owner / User | Channel / PM | Sends `QUIT :<cfg.quit_msg>` and terminates the bot cleanly. |

## Dynamic Commands (`commands.ini`)

Add or edit text commands inside `commands.ini` under `[replies]`:

```ini
[replies]
!ping = {sender}: pong! 🏓
!hello = Maayong adlaw {sender}, kumusta ang tambay sa {channel}?
!rules = Walay awayay diri sa {channel}, chill lang tanan!
!owner = Ang naghimo nako kay si {owner}.
```

| Placeholder | Replaced With |
| :--- | :--- |
| **`{sender}`** | Nickname of the user who triggered the command. |
| **`{channel}`** | Target channel name (or sender's nick if triggered via PM). |
| **`{owner}`** | Configured `owner` display string from `bot.ini`. |
