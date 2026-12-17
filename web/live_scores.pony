use json = "json"
use livery = "livery"
use "../db"

class val ScoreBoardMsg
  let html_rows: String

  new val create(html_rows': String) =>
    html_rows = html_rows'

class ScoreboardLiveView is livery.LiveView
  """
  Real-time WebSocket LiveView for the public PonyIRCBot scoreboard.
  Subscribes to the 'scores' PubSub topic so any IRC game point updates
  all open browsers immediately.
  """
  let _admin_db: DbAdmin
  let _pub_sub: livery.PubSub

  new create(admin_db: DbAdmin, pub_sub: livery.PubSub) =>
    _admin_db = admin_db
    _pub_sub = pub_sub

  fun ref mount(socket: livery.Socket ref) =>
    socket.assign(
      "rows",
      "<tr><td colspan='4' style='text-align:center;color:#94a3b8;'>" +
      "Loading live scores from PostgreSQL 18...</td></tr>")
    if socket.connected() then
      socket.subscribe("scores")
      _admin_db.fetch_scoreboard(ScoreSocketBridge(_pub_sub))
    end

  fun ref handle_event(
    event: String val,
    payload: json.JSONValue,
    socket: livery.Socket ref)
  =>
    if event == "refresh" then
      _admin_db.fetch_scoreboard(ScoreSocketBridge(_pub_sub))
    end

  fun ref handle_info(message: Any val, socket: livery.Socket ref) =>
    match message
    | let msg: ScoreBoardMsg =>
      socket.assign("rows", msg.html_rows)
    end

  fun box render(assigns: livery.Assigns box): String ? =>
    let rows = assigns("rows")?.string()?
    "<div>" +
      "<div style='display:flex;justify-content:space-between;align-items:center;margin-bottom:12px;'>" +
        "<span style='color:#38bdf8;font-weight:bold;'>⚡ Real-Time LiveView Scoreboard</span>" +
        "<button lv-click='refresh' style='background:#1e293b;color:#e2e8f0;border:1px solid #334155;padding:6px 12px;border-radius:6px;cursor:pointer;'>↻ Refresh</button>" +
      "</div>" +
      "<table style='width:100%;border-collapse:collapse;background:#0f172a;border-radius:8px;overflow:hidden;'>" +
        "<thead><tr style='background:#1e293b;text-align:left;color:#94a3b8;'>" +
          "<th style='padding:10px;'>Rank</th>" +
          "<th style='padding:10px;'>Player</th>" +
          "<th style='padding:10px;'>Total Points</th>" +
          "<th style='padding:10px;'>Per-Game Breakdown (JSONB)</th>" +
        "</tr></thead>" +
        "<tbody>" + rows + "</tbody>" +
      "</table>" +
    "</div>"

actor ScoreSocketBridge is WebScoreReceiver
  """
  Receives async scoreboard rows from DbAdmin and publishes formatted HTML
  rows to all subscribed LiveView clients via PubSub.
  """
  let _pub_sub: livery.PubSub

  new create(pub_sub: livery.PubSub) =>
    _pub_sub = pub_sub

  be on_scoreboard_ready(rows: Array[(String, String, String)] val) =>
    let html = format_rows(rows)
    _pub_sub.publish("scores", ScoreBoardMsg(html))

  fun format_rows(rows: Array[(String, String, String)] val): String =>
    if rows.size() == 0 then
      return "<tr><td colspan='4' style='text-align:center;color:#94a3b8;padding:16px;'>" +
        "Wala pay scores sa PostgreSQL. Duwa na sa IRC gamit ang !games!</td></tr>"
    end
    let out = recover iso String(512) end
    var rank: USize = 1
    for (player, pts, bd) in rows.values() do
      let medal =
        if rank == 1 then "🥇 #1"
        elseif rank == 2 then "🥈 #2"
        elseif rank == 3 then "🥉 #3"
        else "#" + rank.string()
        end
      out.append(
        "<tr style='border-top:1px solid #1e293b;'>" +
        "<td style='padding:10px;font-weight:bold;'>" + medal + "</td>" +
        "<td style='padding:10px;color:#f8fafc;font-weight:600;'>" + WebForm.esc(player) + "</td>" +
        "<td style='padding:10px;color:#4ade80;font-weight:bold;'>" + WebForm.esc(pts) + " pts</td>" +
        "<td style='padding:10px;color:#cbd5e1;font-size:0.9em;'>" + WebForm.esc(bd) + "</td>" +
        "</tr>")
      rank = rank + 1
    end
    consume out
