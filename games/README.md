# `games/` Package — Modular Multi-Game IRC Engine

This package implements an isolated, asynchronous multi-game engine (`GameEngine`) supporting **Trivia**, **Duck Hunt**, **Text Twist**, **KAOS**, **UNO**, and **Monopoly**, driven by separate `.ini` datasets inside `games/`.

## Package Structure

```text
games/
├── games.pony          # Package docstring required by pony-lint
├── game_types.pony     # Data models, GameLoader, ChatSink, TimeoutReceiver, RoundTimeoutNotify
├── game_engine.pony    # Main coordinator actor: routes commands, manages timers & player scores
├── game_trivia.pony    # Trivia round state and answer matching
├── game_duckhunt.pony  # Duck Hunt spawn delay, !bang, and !bef logic
├── game_twist.pony     # Text Twist scrambled letter word-finding game
├── game_kaos.pony      # KAOS rapid-fire category guessing game
├── game_uno.pony       # Multiplayer UNO card game with PM hand delivery
├── game_monopoly.pony  # Cebu-themed multiplayer Monopoly board game
├── trivia.ini          # Trivia timeout & Q&A pairs ([settings], [questions])
├── texttwist.ini       # Scrambled letter sets & valid words ([texttwist])
├── kaos.ini            # Categories & accepted answers ([kaos])
├── monopoly.ini        # Board tile names, prices, and rents ([board])
└── README.md           # Documentation for games/
```

## Architecture & Message Flow

```text
IrcClient ──► GameEngine.on_chat(sender, target, text)
                   │
                   ├──► Global Commands: !games, !stopgame, !score, !reloadgames
                   │
                   ├──► Idle (_has_active_game() == false)
                   │      └──► Starts !trivia, !duckhunt, !texttwist, !kaos, !uno, or !monopoly
                   │
                   └──► Active Game
                          ├──► TriviaGame / DuckHuntGame / TextTwistGame / KaosGame
                          ├──► UnoGame / MonopolyGame
                          └──► ChatSink.say(target, msg) ──► IrcClient
```

## Channel & PM Commands

| Command | Context | Description |
| :--- | :--- | :--- |
| **`!games`** | Channel | Lists all 6 available games and utility commands. |
| **`!stopgame`** | Channel | Immediately stops and resets whichever game is currently running. |
| **`!score`** | Channel | Displays the sender's current accumulated game points. |
| **`!reloadgames`** | Channel | Reloads `trivia.ini`, `texttwist.ini`, and `kaos.ini` from disk without restarting. |

### 1. Trivia (`!trivia`)
* **How to play:** Bot posts a question from `games/trivia.ini`. Type the answer directly in the channel before the timer expires.
* **Scoring:** **+10 points** to the first player with the exact answer.

### 2. Duck Hunt (`!duckhunt`)
* **How to play:** Bot announces a duck is nearby, then after a random 3–7 second delay posts `QUACK!`. Type **`!bang`** (shoot) or **`!bef`** (befriend) first. Firing early triggers a misfire warning.
* **Scoring:** **+15 points** to the fastest player.

### 3. Text Twist (`!texttwist`)
* **How to play:** Bot displays scrambled letters from `games/texttwist.ini`. Type valid words formed from those letters directly in the channel.
* **Scoring:** **+2 points per letter** for each unique word discovered.

### 4. KAOS (`!kaos`)
* **How to play:** Bot announces a category from `games/kaos.ini` (e.g., *Prutas sa Pilipinas*). Players race to type as many matching items as possible before time runs out.
* **Scoring:** **+5 points** per valid answer found.

### 5. UNO (`!uno`)
* **Setup:** Host runs `!uno`, other players type **`!join`**, and the host starts with **`!startuno`** (minimum 2 players).
* **Gameplay:** Bot PMs each player's 5-card hand. On your turn, play a matching color/value card with **`!play <COLOR> <VALUE>`** (e.g., `!play RED 5`) or draw a card with **`!draw`**. Check your cards anytime via PM **`!hand`**.
* **Scoring:** **+30 points** to the first player to empty their hand.

### 6. Monopoly (`!monopoly`)
* **Setup:** Host runs `!monopoly`, other players type **`!join`**, and the host starts with **`!startmono`** (minimum 2 players, ₱1,000 starting cash each).
* **Gameplay:** On your turn, type **`!roll`** to move around the Cebu-themed board (`GO`, `Colon Street`, `Fuente Osmena`, `IT Park`, `Ayala Center`, `SM Seaside`, `Mactan Airport`, `Liloan Beach`). Use **`!buy`** to purchase unowned properties and **`!cash`** to check your balance.
