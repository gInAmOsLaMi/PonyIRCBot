use "../db"

primitive WebHtml
  """
  Renders dark-mode HTML pages for the public LiveView scoreboard, admin
  login screen, and PostgreSQL 18 game editor.
  """
  fun layout(title: String, nav_btn: String, body: String): String =>
    "<!DOCTYPE html><html><head><meta charset='utf-8'>" +
    "<meta name='viewport' content='width=device-width,initial-scale=1'>" +
    "<title>" + WebForm.esc(title) + "</title>" +
    "<style>" +
    "body{font-family:system-ui,-apple-system,sans-serif;background:#020617;color:#e2e8f0;margin:0;padding:24px;}" +
    ".wrap{max-width:960px;margin:0 auto;}" +
    ".top{display:flex;justify-content:space-between;align-items:center;border-bottom:1px solid #1e293b;padding-bottom:16px;margin-bottom:24px;}" +
    ".btn{background:#2563eb;color:#fff;text-decoration:none;padding:8px 14px;border-radius:6px;border:none;cursor:pointer;font-weight:600;}" +
    ".btn-red{background:#dc2626;color:#fff;padding:5px 10px;border-radius:5px;border:none;cursor:pointer;}" +
    ".card{background:#0f172a;border:1px solid #1e293b;border-radius:10px;padding:18px;margin-bottom:20px;}" +
    "input{background:#1e293b;color:#f8fafc;border:1px solid #334155;padding:8px 10px;border-radius:6px;margin:4px 4px 4px 0;}" +
    "table{width:100%;border-collapse:collapse;margin-top:12px;}th,td{padding:8px;border-bottom:1px solid #1e293b;text-align:left;}" +
    ".tabs a{display:inline-block;padding:8px 14px;margin-right:6px;background:#1e293b;color:#cbd5e1;text-decoration:none;border-radius:6px;}" +
    ".tabs a.act{background:#2563eb;color:#fff;font-weight:600;}" +
    "</style></head><body><div class='wrap'>" +
    "<div class='top'><h2 style='margin:0;color:#38bdf8;'>🐎 PonyIRCBot Portal</h2>" +
    nav_btn + "</div>" + body + "</div></body></html>"

  fun public_home(live_ws_port: String): String =>
    let body =
      "<div class='card'>" +
      "<p style='color:#94a3b8;margin-top:0;'>Public Real-Time Leaderboard (PostgreSQL 18 JSONB + Livery LiveView)</p>" +
      "<div id='lv-root' data-ws-port='" + WebForm.esc(live_ws_port) + "'>" +
      "<p style='color:#64748b;'>Connecting to LiveView WebSocket on port " + WebForm.esc(live_ws_port) + "...</p>" +
      "</div></div>" +
      "<div class='card'><h3 style='margin-top:0;'>🎮 Available IRC Games</h3>" +
      "<p style='color:#cbd5e1;'>Type <code>!games</code> in IRC to start: " +
      "<b>!trivia</b>, <b>!trebek</b>, <b>!duckhunt</b>, <b>!texttwist</b>, " +
      "<b>!kaos</b>, <b>!uno</b>, <b>!monopoly</b>.</p></div>" +
      "<script>" +
      "(function(){var el=document.getElementById('lv-root');" +
      "var ws=new WebSocket('ws://'+location.hostname+':'+el.dataset.wsPort+'/live');" +
      "ws.onmessage=function(e){try{var d=JSON.parse(e.data);if(d.html)el.innerHTML=d.html;else el.innerHTML=e.data;}catch(_){el.innerHTML=e.data;}};" +
      "el.addEventListener('click',function(e){var t=e.target.closest('[lv-click]');if(t&&ws.readyState===1){ws.send(JSON.stringify({event:t.getAttribute('lv-click')}));}});" +
      "})();</script>"
    layout(
      "PonyIRCBot — Live Scoreboard",
      "<a class='btn' href='/login'>🔐 Admin Login</a>",
      consume body)

  fun login_page(error_msg: String = ""): String =>
    let err_html =
      if error_msg.size() > 0 then
        "<p style='color:#f87171;font-weight:600;'>" + WebForm.esc(error_msg) + "</p>"
      else
        ""
      end
    let body =
      "<div class='card' style='max-width:400px;margin:40px auto;'>" +
      "<h3 style='margin-top:0;'>🔐 Admin Login</h3>" + err_html +
      "<form method='POST' action='/login'>" +
      "<input type='password' name='password' placeholder='Owner Password' style='width:92%;' required><br><br>" +
      "<button class='btn' type='submit' style='width:100%;'>Login to Game Manager</button>" +
      "</form></div>"
    layout("Admin Login — PonyIRCBot", "<a class='btn' href='/'>← Public Scores</a>", consume body)
  fun admin_page(tab: String, snap: AdminSnapshot, flash: String = ""): String =>
    let flash_html =
      if flash.size() > 0 then
        "<div style='background:#064e3b;color:#6ee7b7;padding:10px 14px;border-radius:6px;margin-bottom:16px;'>✅ " +
        WebForm.esc(flash) + "</div>"
      else
        ""
      end

    let tabs =
      "<div class='tabs' style='margin-bottom:18px;'>" +
      _tab_link("trivia", "❓ Trivia", tab) +
      _tab_link("trebek", "📺 Trebek", tab) +
      _tab_link("twist", "🔤 Text Twist", tab) +
      _tab_link("kaos", "🌪️ KAOS", tab) +
      _tab_link("monopoly", "🎲 Monopoly", tab) +
      _tab_link("uno", "🃏 UNO Rules", tab) +
      "</div>"

    let content =
      if tab == "trebek" then _render_trebek(snap)
      elseif tab == "twist" then _render_twist(snap)
      elseif tab == "kaos" then _render_kaos(snap)
      elseif tab == "monopoly" then _render_monopoly(snap)
      elseif tab == "uno" then _render_uno(snap)
      else _render_trivia(snap)
      end

    layout(
      "Admin Game Editor — PonyIRCBot",
      "<div><a class='btn' href='/' style='background:#334155;margin-right:8px;'>Public View</a>" +
      "<a class='btn' href='/logout' style='background:#991b1b;'>Logout</a></div>",
      consume flash_html + consume tabs + "<div class='card'>" + consume content + "</div>")

  fun _tab_link(id: String, label: String, active: String): String =>
    let cls = if id == active then " class='act'" else "" end
    "<a" + cls + " href='/admin?tab=" + id + "'>" + label + "</a>"

  fun _render_trivia(snap: AdminSnapshot): String =>
    let out = recover iso String(2048) end
    out.append(
      "<h3 style='margin-top:0;'>❓ Add / Update Trivia Question</h3>" +
      "<form method='POST' action='/admin/save'>" +
      "<input type='hidden' name='type' value='trivia'>" +
      "<input type='text' name='q' placeholder='Question' style='width:52%;' required>" +
      "<input type='text' name='a' placeholder='Answer' style='width:30%;' required>" +
      "<button class='btn' type='submit'>Save</button></form>" +
      "<table><thead><tr><th>Question</th><th>Answer</th><th>Action</th></tr></thead><tbody>")
    for (q, a) in snap.trivia.values() do
      out.append(
        "<tr><td>" + WebForm.esc(q) + "</td><td><b>" + WebForm.esc(a) + "</b></td><td>" +
        "<form method='POST' action='/admin/delete' style='margin:0;'>" +
        "<input type='hidden' name='type' value='trivia'>" +
        "<input type='hidden' name='key' value='" + WebForm.esc(q) + "'>" +
        "<button class='btn-red' type='submit'>Delete</button></form></td></tr>")
    end
    out.append("</tbody></table>")
    consume out

  fun _render_trebek(snap: AdminSnapshot): String =>
    let out = recover iso String(2048) end
    out.append(
      "<h3 style='margin-top:0;'>📺 Add / Update Trebek Clue</h3>" +
      "<form method='POST' action='/admin/save_trebek'>" +
      "<input type='hidden' name='type' value='trebek'>" +
      "<input type='text' name='category' placeholder='Category (e.g. CEBU HISTORY)' style='width:22%;' required>" +
      "<input type='number' name='value' placeholder='Value (200,400,600...)' style='width:14%;' required>" +
      "<input type='text' name='question' placeholder='Question' style='width:36%;' required>" +
      "<input type='text' name='answer' placeholder='Answer' style='width:20%;' required>" +
      "<button class='btn' type='submit'>Save</button></form>" +
      "<table><thead><tr><th>Category</th><th>Value</th><th>Question</th><th>Answer</th><th>Action</th></tr></thead><tbody>")
    for tup in snap.trebek.values() do
      let cat = tup._1
      let value = tup._2
      let q = tup._3
      let a = tup._4
      out.append(
        "<tr><td><b>" + WebForm.esc(cat) + "</b></td><td>$" + WebForm.esc(value) + "</td><td>" + WebForm.esc(q) + "</td><td><b>" + WebForm.esc(a) + "</b></td><td>" +
        "<form method='POST' action='/admin/delete_trebek' style='margin:0;'>" +
        "<input type='hidden' name='type' value='trebek'>" +
        "<input type='hidden' name='key' value='" + WebForm.esc(cat) + "|" + WebForm.esc(value) + "|" + WebForm.esc(q) + "'>" +
        "<button class='btn-red' type='submit'>Delete</button></form></td></tr>")
    end
    out.append("</tbody></table>")
    consume out

  fun _render_twist(snap: AdminSnapshot): String =>
    let out = recover iso String(2048) end
    out.append(
      "<h3 style='margin-top:0;'>🔤 Add / Update Text Twist Set</h3>" +
      "<form method='POST' action='/admin/save'>" +
      "<input type='hidden' name='type' value='twist'>" +
      "<input type='text' name='letters' placeholder='Letters (e.g. SOMANIG)' style='width:28%;' required>" +
      "<input type='text' name='words' placeholder='Valid words CSV (GINAMOS,MANGO,SING)' style='width:54%;' required>" +
      "<button class='btn' type='submit'>Save</button></form>" +
      "<table><thead><tr><th>Letters</th><th>Valid Words</th><th>Action</th></tr></thead><tbody>")
    for (l, w) in snap.twist.values() do
      out.append(
        "<tr><td><b>" + WebForm.esc(l) + "</b></td><td>" + WebForm.esc(w) + "</td><td>" +
        "<form method='POST' action='/admin/delete' style='margin:0;'>" +
        "<input type='hidden' name='type' value='twist'>" +
        "<input type='hidden' name='key' value='" + WebForm.esc(l) + "'>" +
        "<button class='btn-red' type='submit'>Delete</button></form></td></tr>")
    end
    out.append("</tbody></table>")
    consume out

  fun _render_kaos(snap: AdminSnapshot): String =>
    let out = recover iso String(2048) end
    out.append(
      "<h3 style='margin-top:0;'>🌪️ Add / Update KAOS Category</h3>" +
      "<form method='POST' action='/admin/save'>" +
      "<input type='hidden' name='type' value='kaos'>" +
      "<input type='text' name='topic' placeholder='Category (e.g. Fruits of the Philippines)' style='width:32%;' required>" +
      "<input type='text' name='answers' placeholder='Answers CSV (BANANA,MANGO,DURIAN)' style='width:50%;' required>" +
      "<button class='btn' type='submit'>Save</button></form>" +
      "<table><thead><tr><th>Topic</th><th>Answers</th><th>Action</th></tr></thead><tbody>")
    for (t, a) in snap.kaos.values() do
      out.append(
        "<tr><td><b>" + WebForm.esc(t) + "</b></td><td>" + WebForm.esc(a) + "</td><td>" +
        "<form method='POST' action='/admin/delete' style='margin:0;'>" +
        "<input type='hidden' name='type' value='kaos'>" +
        "<input type='hidden' name='key' value='" + WebForm.esc(t) + "'>" +
        "<button class='btn-red' type='submit'>Delete</button></form></td></tr>")
    end
    out.append("</tbody></table>")
    consume out

  fun _render_monopoly(snap: AdminSnapshot): String =>
    let out = recover iso String(2048) end
    out.append(
      "<h3 style='margin-top:0;'>🎲 Add / Update Monopoly Board Tile</h3>" +
      "<form method='POST' action='/admin/save'>" +
      "<input type='hidden' name='type' value='monopoly'>" +
      "<input type='number' name='pos' placeholder='Pos (0-9)' style='width:12%;' required>" +
      "<input type='text' name='name' placeholder='Property Name (e.g. IT Park)' style='width:34%;' required>" +
      "<input type='number' name='price' placeholder='Price' style='width:16%;' required>" +
      "<input type='number' name='rent' placeholder='Rent' style='width:16%;' required>" +
      "<button class='btn' type='submit'>Save</button></form>" +
      "<table><thead><tr><th>Pos</th><th>Property</th><th>Price</th><th>Rent</th><th>Action</th></tr></thead><tbody>")
    for (pos, nm, pr, rn) in snap.monopoly.values() do
      out.append(
        "<tr><td>" + WebForm.esc(pos) + "</td><td><b>" + WebForm.esc(nm) + "</b></td>" +
        "<td>₱" + WebForm.esc(pr) + "</td><td>₱" + WebForm.esc(rn) + "</td><td>" +
        "<form method='POST' action='/admin/delete' style='margin:0;'>" +
        "<input type='hidden' name='type' value='monopoly'>" +
        "<input type='hidden' name='key' value='" + WebForm.esc(pos) + "'>" +
        "<button class='btn-red' type='submit'>Delete</button></form></td></tr>")
    end
    out.append("</tbody></table>")
    out.append(
      "<h3 style='margin-top:20px;'>🎲 Monopoly Winner Points Config</h3>" +
      "<form method='POST' action='/admin/save'>" +
      "<input type='hidden' name='type' value='monopoly_config'>" +
      "<label>Winner Bonus Points:</label><br>" +
      "<input type='number' name='win_points' value='" + WebForm.esc(snap.monopoly_win_points) + "' style='width:30%;' required><br><br>" +
      "<button class='btn' type='submit'>Save Monopoly Config</button></form>")
    consume out

  fun _render_uno(snap: AdminSnapshot): String =>
    let out = recover iso String(2048) end
    out.append(
      "<h3 style='margin-top:0;'>🃏 UNO Game Configuration (PostgreSQL 18)</h3>" +
      "<form method='POST' action='/admin/save'>" +
      "<input type='hidden' name='type' value='uno'>" +
      "<label>Starting Cards per Player:</label><br>" +
      "<input type='number' name='cards' value='" + WebForm.esc(snap.uno_cards) + "' style='width:30%;' required><br><br>" +
      "<label>Winner Bonus Points:</label><br>" +
      "<input type='number' name='pts' value='" + WebForm.esc(snap.uno_pts) + "' style='width:30%;' required><br><br>" +
      "<label>Deck Colors (CSV):</label><br>" +
      "<input type='text' name='colors' value='" + WebForm.esc(snap.uno_colors) + "' style='width:80%;' required><br><br>" +
      "<label>Card Values (CSV):</label><br>" +
      "<input type='text' name='values' value='" + WebForm.esc(snap.uno_values) + "' style='width:80%;' required><br><br>" +
      "<button class='btn' type='submit'>Save UNO Rules</button></form>")
    consume out
