"""
Pure-Pony Web Dashboard & LiveView Scoreboard package built on stallion,
hobby, and livery.
"""

use "collections"

primitive WebForm
  """
  Parses application/x-www-form-urlencoded POST bodies and escapes HTML.
  """
  fun parse(body: String): Map[String, String] val =>
    let out = recover iso Map[String, String] end
    if body.size() == 0 then return consume out end
    let pairs: Array[String] val = body.split("&")
    for pair in pairs.values() do
      try
        let eqpos = pair.find("=")?
        let k = decode(pair.substring(0, eqpos))
        let v = decode(pair.substring(eqpos + 1))
        out(k) = v
      end
    end
    consume out

  fun decode(raw: String): String val =>
    let out = recover iso String(raw.size()) end
    var i: USize = 0
    while i < raw.size() do
      try
        let ch = raw(i)?
        if ch == '+' then
          out.push(' ')
          i = i + 1
        elseif (ch == '%') and ((i + 2) < raw.size()) then
          let hex: String = raw.substring((i + 1).isize(), (i + 3).isize())
          try
            let byte = hex.u8(16)?
            out.push(byte)
            i = i + 3
          else
            out.push(ch)
            i = i + 1
          end
        else
          out.push(ch)
          i = i + 1
        end
      else
        i = i + 1
      end
    end
    consume out

  fun esc(raw: String): String val =>
    let s: String iso = raw.clone()
    s.replace("&", "&amp;")
    s.replace("<", "&lt;")
    s.replace(">", "&gt;")
    s.replace("\"", "&quot;")
    consume s
