# PonyIRCBot — Listahan sa mga Games & Player Guide 🎮

Welcome sa **PonyIRCBot Game Lounge**! Naa tay **7 ka interactive games** nga pwede dulaon sa `#Cybergates`. Matag duwa mag-spawn og kaugalingon nga host bot (`PonyTrivia`, `PonyTrebek`, `PonyDuckHunt`, `PonyTwist`, `PonyKaos`, `PonyUno`, `PonyMonopoly`) ug ang tanang puntos live nga naka-save sa **PostgreSQL 18** (`JSONB` per-game breakdown).

---

## Global Commands (Main `PonyIRCBot`)

| Command | Unsay Gamit |
| :--- | :--- |
| **`!games`** | Ipakita ang listahan sa tanang 7 ka games ug rules sa pairing. |
| **`!score`** | Tan-awa ang imong total points ug breakdown matag game gikan sa PostgreSQL. |
| **`!top`** | Ipakita ang Top 5 Players leaderboard. |
| **`!stop <game>`** | Undanga ang usa ka active game (e.g., `!stop trebek`, `!stop duckhunt`). |
| **`!stopgame`** | Undanga ang tanang active games. |

---

## Dual-Game Pairing Rules & 3-Strike Auto-Off

* **Max 2 ka Dula Magdungan:** Pwede ipares ang **1 Plain-Text Game** (`!trivia`, `!trebek`, `!texttwist`, `!kaos`) **+** **1 Command Game** (`!duckhunt`, `!uno`, `!monopoly`), o **2 Command Games** (`!duckhunt` + `!uno`).
* **3-Strike Idle Auto-Off:** Kung **3 ka sunod-sunod nga rounds** sa usa ka game ang walay motubag o molihok, awtomatikong mo-undang ang maong game ug mo-disconnect (`QUIT`) sa channel ang iyang `Pony<Gamename>` bot.

---

## Ang 7 ka Games

1. **`!trivia` (`PonyTrivia`)** — General & Pinoy trivia questions (**+10 pts**).
2. **`!trebek` (`PonyTrebek`)** — Continuous Jeopardy-style trivia (`$200–$1000+`), naay progressive hints ug **`!next`** skip command.
3. **`!duckhunt` (`PonyDuckHunt`)** — Hulata ang `QUACK!` dayon paspasay og **`!bang`** o **`!bef`** (**+15 pts**).
4. **`!texttwist` (`PonyTwist`)** — Pormaha ang mga pulong gikan sa scrambled letters (**+2 pts/letter**).
5. **`!kaos` (`PonyKaos`)** — Lumba og type sa tanang tubag sa category (**+5 pts/item**).
6. **`!uno` (`PonyUno`)** — Multiplayer UNO (`!join`, `!startuno`, `!play <COLOR> <VAL>`, `!draw`, PM `!hand`) (**+30 pts**).
7. **`!monopoly` (`PonyMonopoly`)** — Multiplayer Cebu Monopoly (`!join`, `!startmono`, `!roll`, `!buy`, `!cash`).
