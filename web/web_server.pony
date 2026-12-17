use "collections"
use "net"
use hobby = "hobby"
use livery = "livery"
use stallion = "stallion"
use "../config"
use "../db"

actor WebPortal is (hobby.ServerNotify & WebAdminReceiver)
  """
  Starts both the hobby/stallion HTTP server (port 8080) and the livery
  LiveView WebSocket listener (port 8081) for public scores & admin CRUD.
  """
  let _out: OutStream
  let _pub_sub: livery.PubSub
  let _admin_db: DbAdmin

  new create(
    listen_auth: TCPListenAuth,
    out: OutStream,
    cfg: BotConfig,
    admin_db: DbAdmin,
    http_port: String = "8080",
    live_port: String = "8081")
  =>
    _out = out
    _admin_db = admin_db

    // 1. Start Livery LiveView WebSocket Listener on port 8081
    let pub_sub = livery.PubSub
    _pub_sub = pub_sub
    let lv_router = livery.Router
    lv_router.route(
      "/live",
      {(): livery.LiveView ref^ =>
        ScoreboardLiveView(admin_db, pub_sub)
      } val)

    livery.Listener(
      listen_auth, "0.0.0.0", live_port, lv_router.build(), pub_sub, out)

    // 2. Start Hobby + Stallion HTTP Server on port 8080
    let owner_pass: String = cfg.owner_pass
    let app =
      hobby.Application
        .> get(
          "/",
          {(ctx) =>
            let h = hobby.RequestHandler(consume ctx)
            WebRespond.html(h, WebHtml.public_home(live_port))
          } val)
        .> get(
          "/login",
          {(ctx) =>
            let h = hobby.RequestHandler(consume ctx)
            WebRespond.html(h, WebHtml.login_page())
          } val)
        .> post(
          "/login",
          {(ctx) =>
            let h = hobby.RequestHandler(consume ctx)
            let form = WebForm.parse(String.from_array(h.body()))
            let pw = try form("password")? else "" end
            if (pw.size() > 0) and (pw == owner_pass) then
              WebRespond.redirect_with_cookie(
                h, "/admin", "pony_auth=" + owner_pass + "; Path=/; HttpOnly")
            else
              WebRespond.html(
                h, WebHtml.login_page("Sayop nga password! Sulayi pag-usab."))
            end
          } val)
        .> get(
          "/logout",
          {(ctx) =>
            let h = hobby.RequestHandler(consume ctx)
            WebRespond.redirect_with_cookie(
              h, "/", "pony_auth=; Path=/; Max-Age=0")
          } val)
        .> get(
          "/admin",
          {(ctx) =>
            AdminAsyncHandler(consume ctx, admin_db, owner_pass, 0)
          } val)
        .> post(
          "/admin/save",
          {(ctx) =>
            AdminAsyncHandler(consume ctx, admin_db, owner_pass, 1)
          } val)
        .> post(
          "/admin/delete",
          {(ctx) =>
            AdminAsyncHandler(consume ctx, admin_db, owner_pass, 2)
          } val)
        .> post(
          "/admin/save_trebek",
          {(ctx) =>
            AdminAsyncHandler(consume ctx, admin_db, owner_pass, 3)
          } val)
        .> post(
          "/admin/delete_trebek",
          {(ctx) =>
            AdminAsyncHandler(consume ctx, admin_db, owner_pass, 4)
          } val)

    match \exhaustive\ app.build()
    | let built: hobby.BuiltApplication =>
      hobby.Server(
        listen_auth, built, this where host = "0.0.0.0", port = http_port)
    | let err: hobby.ConfigError =>
      _out.print("WebPortal config error: " + err.message)
    end

be notify_score_changed() =>
  _admin_db.fetch_scoreboard(ScoreSocketBridge(_pub_sub))

be on_admin_snapshot_ready(snap: AdminSnapshot) =>
  None

be on_admin_saved(msg: String) =>
  None

be listening(server: hobby.Server, host: String, service: String) =>
  None

be listen_failed(server: hobby.Server, reason: String) =>
  _out.print("WebPortal listen failed: " + reason)
actor AdminAsyncHandler is (hobby.HandlerReceiver & WebAdminReceiver)
  """
  Handles authenticated GET /admin, POST /admin/save, and POST /admin/delete
  requests asynchronously against PostgreSQL 18 via DbAdmin.
  """
  embed _handler: hobby.RequestHandler
  let _admin_db: DbAdmin
  let _owner_pass: String
  let _action: USize // 0=view, 1=save, 2=delete
  var _tab: String = "trivia"
  var _flash: String = ""

  new create(
    ctx: hobby.HandlerContext iso,
    admin_db: DbAdmin,
    owner_pass: String,
    action: USize)
  =>
    _handler = hobby.RequestHandler(consume ctx)
    _admin_db = admin_db
    _owner_pass = owner_pass
    _action = action

    if not _is_authed() then
      WebRespond.redirect(_handler, "/login")
      return
    end

    if _action == 0 then
      _tab = _extract_tab(_handler.request().uri.query)
      _admin_db.fetch_admin_data(this)
    elseif _action == 1 then
      _handle_save()
    elseif _action == 2 then
      _handle_delete()
    elseif _action == 3 then
      _handle_save()
    elseif _action == 4 then
      _handle_delete()
    end

  fun _is_authed(): Bool =>
    match _handler.request().headers.get("Cookie")
    | let cookie: String => cookie.contains("pony_auth=" + _owner_pass)
    else
      false
    end


  fun _extract_tab(query: (String | None)): String =>
    match query
    | let q: String =>
      let params = WebForm.parse(q)
      try params("tab")? else "trivia" end
    else
      "trivia"
    end

  fun ref _handle_save() =>
    let form = WebForm.parse(String.from_array(_handler.body()))
    let kind = try form("type")? else "trivia" end
    _tab = kind
    try
      if kind == "trivia" then
        _admin_db.save_trivia(form("q")?, form("a")?, this)
      elseif kind == "twist" then
        _admin_db.save_twist(form("letters")?, form("words")?, this)
      elseif kind == "kaos" then
        _admin_db.save_kaos(form("topic")?, form("answers")?, this)
      elseif kind == "monopoly" then
        _admin_db.save_monopoly(
          form("pos")?.i32()?,
          form("name")?,
          form("price")?.i64()?,
          form("rent")?.i64()?,
          this)
      elseif kind == "uno" then
        _admin_db.save_uno(
          form("cards")?.i64()?,
          form("pts")?.i64()?,
          form("colors")?,
          form("values")?,
          this)
      elseif kind == "trebek" then
        _admin_db.save_trebek(
          form("category")?,
          form("value")?.i64()?,
          form("question")?,
          form("answer")?,
          this)
      elseif kind == "monopoly_config" then
        _admin_db.save_monopoly_config(form("win_points")?.i64()?, this)
      else
        _admin_db.fetch_admin_data(this)
      end
    else
      _flash = "Sayop ang input values!"
      _admin_db.fetch_admin_data(this)
    end

  fun ref _handle_delete() =>
    let form = WebForm.parse(String.from_array(_handler.body()))
    let kind = try form("type")? else "trivia" end
    _tab = kind
    try
      let key = form("key")?
      if kind == "trivia" then
        _admin_db.delete_trivia(key, this)
      elseif kind == "twist" then
        _admin_db.delete_twist(key, this)
      elseif kind == "kaos" then
        _admin_db.delete_kaos(key, this)
      elseif kind == "monopoly" then
        _admin_db.delete_monopoly(key.i32()?, this)
      elseif kind == "trebek" then
        _admin_db.delete_trebek(key, this)
      else
        _admin_db.fetch_admin_data(this)
      end
    else
      _admin_db.fetch_admin_data(this)
    end

  be on_admin_saved(msg: String) =>
    _flash = msg
    _admin_db.fetch_admin_data(this)

  be on_admin_snapshot_ready(snap: AdminSnapshot) =>
    WebRespond.html(_handler, WebHtml.admin_page(_tab, snap, _flash))

  be dispose() => None
  be throttled() => None
  be unthrottled() => None
primitive WebRespond
  """
  Helper methods for sending HTML responses and HTTP 303 redirects via hobby.
  """
  fun html(h: hobby.RequestHandler ref, body: String) =>
    let hdrs =
      recover val
        stallion.Headers
          .> set("Content-Type", "text/html; charset=utf-8")
          .> set("Content-Length", body.size().string())
      end
    h.respond_with_headers(stallion.StatusOK, hdrs, body)

  fun redirect(h: hobby.RequestHandler ref, location: String) =>
    let hdrs =
      recover val
        stallion.Headers
          .> set("Location", location)
          .> set("Content-Length", "0")
      end
    h.respond_with_headers(stallion.StatusSeeOther, hdrs, "")

  fun redirect_with_cookie(
    h: hobby.RequestHandler ref,
    location: String,
    cookie: String)
  =>
    let hdrs =
      recover val
        stallion.Headers
          .> set("Location", location)
          .> set("Set-Cookie", cookie)
          .> set("Content-Length", "0")
      end
    h.respond_with_headers(stallion.StatusSeeOther, hdrs, "")
