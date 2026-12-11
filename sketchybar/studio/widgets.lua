-- Widgets de la barre. Chaque widget renvoie { items = {{key, props}}, setup = fn(items) }
-- items dans l'ordre VISUEL (gauche → droite) ; le moteur gère l'empilement.
local app_icons = require("helpers.app_icons")
local icons = require("icons")

local M = {}
local CFG_DIR = os.getenv("HOME") .. "/.config/sketchybar"

local function icon_color(spec, ctx)
  return ctx.cfg.theme.iconsColored and (ctx.C[spec.color] or ctx.C.fg) or ctx.C.fg
end

-- Widget simple : icône + valeur
-- largeur d'un texte de n caractères en police mono (≈ 0,6 em)
local function cols(ctx, n, size) return math.ceil((size or ctx.size) * 0.6 * n) + 1 end

local function simple(spec, ctx, glyph, extra)
  local props = {
    icon = { string = glyph, color = icon_color(spec, ctx), padding_right = 0 },
    label = { drawing = spec.label ~= false, font = { style = ctx.style("Semibold") } },
  }
  for k, v in pairs(extra or {}) do
    if type(v) == "table" and type(props[k]) == "table" then
      for k2, v2 in pairs(v) do props[k][k2] = v2 end
    else
      props[k] = v
    end
  end
  -- espace icône→texte seulement s'il y a un texte
  if props.label.drawing ~= false then props.icon.padding_right = math.floor(ctx.size * 0.45) end
  return props
end

M.apple = function(spec, ctx)
  return { items = { { key = "main", props = {
    -- padding -2/-4 (→ 3/1 après engine) : îlot rond 26 pt, encre du glyphe (10 pt, calée à gauche d'une boîte de 12) centrée
    icon = { string = "\u{f179}", font = { size = ctx.size + 4 }, color = icon_color(spec, ctx) },
    label = { drawing = false },
    padding_left = -2, padding_right = -4,
  } } }, setup = function(items)
    -- Clic gauche : ouvre le menu Pomme, sketchybar reste devant (visible).
    -- Clic droit : rend en plus la priorité à la barre de menus macOS (elle
    -- recouvre sketchybar) ; engine.lua reprend la main au prochain survol.
    items.main:subscribe("mouse.clicked", function(env)
      if env.BUTTON == "right" and ctx.cfg.bar.topmost == "on" then
        ctx.os_bar_since = os.time()
        sbar.bar({ topmost = "window" })
      end
      sbar.exec(os.getenv("HOME") .. "/.config/sketchybar/helpers/menus/bin/menus -s 0")
    end)
  end }
end

M.spaces = function(spec, ctx)
  local S, C, B = ctx.cfg.spaces, ctx.C, ctx.cfg.bar
  local KANJI = { "一", "二", "三", "四", "五", "六", "七", "八", "九", "十" }
  local items = {}
  local dots = S.style == "dots"
  local bh = math.max(B.height - 10, 16)
  for i = 1, 10 do
    local bg = { drawing = false, color = C.accent, height = bh, corner_radius = math.min(B.radius, 8) }
    if S.focus == "outline" then bg.color = C.transparent; bg.border_color = C.accent; bg.border_width = 2 end
    if S.focus == "underline" then bg.height = 2; bg.y_offset = -math.floor(bh / 2); bg.corner_radius = 1 end
    if dots then bg = { drawing = false } end
    items[#items + 1] = { key = tostring(i), props = {
      drawing = false,
      icon = {
        drawing = true,
        string = (S.style == "kanji") and KANJI[i] or tostring(i),
        font = { style = ctx.style("Bold"), size = ctx.size + 1 },
        color = C.muted,
        highlight_color = (S.focus == "pill") and C.accentFg or C.accent,
        padding_left = dots and 4 or 8, padding_right = dots and 4 or 8,
      },
      label = {
        drawing = false,
        font = "sketchybar-app-font:Regular:" .. (ctx.size + 2) .. ".0",
        color = C.muted,
        highlight_color = (S.focus == "pill") and C.accentFg or C.fg,
        padding_left = 0, padding_right = 8, y_offset = -1,
      },
      background = bg,
      padding_left = dots and 3 or 1, padding_right = dots and 3 or 1,
      click_script = "$HOME/.config/aerospace/ws.sh focus " .. i,
    } }
  end

  local function setup(it)
    local focused = ""
    local cmd = "aerospace list-windows --all --format '%{workspace}|%{app-name}' 2>/dev/null;"
      .. " echo '#'; aerospace list-workspaces --monitor all --visible 2>/dev/null;"
      .. " echo '#'; aerospace list-workspaces --focused 2>/dev/null"
    local function refresh()
      sbar.exec(cmd, function(out)
        local windows, visible_s, focused_s = tostring(out):match("^(.-)#\n(.-)#\n(.*)$")
        if not windows then return end
        local f = focused_s:gsub("%s+", "")
        if f ~= "" then focused = f end
        -- Bureaux par écran : "3" (écran externe) ou "b3" (écran intégré). La barre
        -- montre le jeu de l'écran actif ; prefix = "" ou "b".
        local prefix, focused_n = focused:match("^(%a*)(%d+)$")
        prefix = prefix or ""
        local apps, seen = {}, {}
        for ws, app in windows:gmatch("([^|\n]+)|([^\n]+)") do
          local wp, wn = ws:gsub("%s+", ""):match("^(%a*)(%d+)$")
          local idx = (wp == prefix) and tonumber(wn) or nil
          app = app:gsub("^%s+", ""):gsub("%s+$", "")
          if idx and idx >= 1 and idx <= 10 then
            seen[idx] = seen[idx] or {}
            if not seen[idx][app] then
              seen[idx][app] = true
              apps[idx] = (apps[idx] or "") .. (app_icons[app] or app_icons["Default"])
            end
          end
        end
        local visible = {}
        for ws in visible_s:gmatch("%S+") do visible[ws] = true end
        for i = 1, 10 do
          local id, line = tostring(i), apps[i]
          local sel = id == focused_n
          local show = (line ~= nil) or sel or visible[prefix .. id] or (S.showEmpty and i <= (S.count or 10))
          if ctx.menus_open then show = false end  -- menus de l'app dépliés à la place
          local props = { drawing = show and true or false }
          if dots then
            props.icon = { string = (sel or line) and "●" or "○",
                           color = sel and C.accent or (line and C.fg or C.muted),
                           font = { size = sel and ctx.size + 2 or ctx.size - 2 } }
            props.label = { drawing = false }
          else
            local base = line and C.fg or C.muted
            local showIcons = (S.style == "number_icons" or S.style == "icons") and line ~= nil
            props.icon = {
              highlight = sel,
              color = (sel and S.focus ~= "color") and C.fg or base,
              drawing = not (S.style == "icons" and line ~= nil),
              string = (S.style == "icons") and "·" or nil,
              padding_right = showIcons and 4 or 8,
            }
            if S.style == "icons" and line == nil then props.icon.string = "·" end
            if S.style ~= "icons" then props.icon.string = (S.style == "kanji") and KANJI[i] or id end
            props.label = { drawing = showIcons, string = line or "", highlight = sel,
                            padding_left = (S.style == "icons") and 8 or 0 }
            props.background = { drawing = sel and S.focus ~= "color" }
          end
          it[id]:set(props)
        end
      end)
    end
    ctx.spaces_refresh = refresh
    local obs = sbar.add("item", "w.spaces.observer", { drawing = false, updates = true })
    obs:subscribe("aerospace_workspace_change", function(env)
      if env.FOCUSED_WORKSPACE and env.FOCUSED_WORKSPACE ~= "" then focused = env.FOCUSED_WORKSPACE end
      refresh()
    end)
    obs:subscribe({ "front_app_switched", "space_windows_change", "display_change", "system_woke" }, refresh)
    refresh()
  end
  return { items = items, setup = setup }
end

M.front_app = function(spec, ctx)
  return {
    items = { { key = "main", props = {
      display = "active", updates = true,
      icon = { font = "sketchybar-app-font:Regular:" .. (ctx.size + 2) .. ".0", color = icon_color(spec, ctx), padding_right = 6 },
      label = { drawing = spec.label ~= false, font = { style = ctx.style("Heavy") }, max_chars = 24 },
    } } },
    setup = function(it)
      it.main:subscribe("front_app_switched", function(env)
        it.main:set({ icon = { string = app_icons[env.INFO] or app_icons["Default"] }, label = { string = env.INFO } })
      end)
      -- Clic : déplie les menus de l'app (widget `menus`, qui masque alors
      -- front_app et les espaces). `sketchybar --trigger menus_toggle` idem.
      sbar.add("event", "menus_toggle")
      it.main:subscribe({ "mouse.clicked", "menus_toggle" }, function()
        if ctx.menus_toggle then ctx.menus_toggle() end
      end)
    end,
  }
end

-- Menus de l'app au premier plan (Fichier, Édition…), repliés par défaut.
-- Clic sur front_app = déplier ; clic droit sur un titre = replier.
-- Dépliés, les titres prennent la place des espaces et de front_app et sont
-- calés au pixel sur les vrais menus macOS (masqués derrière la barre) :
-- `menus -p` donne x/largeur de chaque titre, donc le déroulant natif tombe
-- pile sous le titre cliqué, et le contournement de l'encoche est celui de macOS.
-- Lignes pré-créées (pas d'add/remove à chaud).
M.menus = function(spec, ctx)
  local MAX = 16
  local bin = CFG_DIR .. "/helpers/menus/bin/menus"
  local list = {}
  for i = 1, MAX do
    list[i] = { key = "m" .. i, props = {
      drawing = false, display = "active",
      icon = { drawing = false },
      label = { font = { style = ctx.style(i == 1 and "Heavy" or "Semibold") },
                color = i == 1 and ctx.C.fg or (ctx.C.muted or ctx.C.fg),
                align = "center", padding_left = 0, padding_right = 0 },
      click_script = '[ "$BUTTON" = right ] && sketchybar --trigger menus_toggle || ' .. bin .. " -s " .. i,
    } }
  end
  return { items = list, setup = function(it)
    local open = false
    local state_file = os.getenv("HOME") .. "/.config/sketchybar/.menus_open"
    -- Dépliés : les espaceurs entre le logo et le 1er titre passent à 0, sauf
    -- le dernier (l'écart entre îlots) qui sert à caler le 1er titre sur le
    -- vrai menu macOS. Sa largeur est corrigée par mesure.
    local lead, lead_w = nil, 3
    local function squeeze(on)
      local seen_logo = false
      lead = nil
      for _, e in ipairs(ctx.left_seq or {}) do
        if e.name == "w.menus.m1" then break end
        if e.name:match("^studio%.sp%.") then
          -- l'espaceur de fermeture de l'îlot du logo reste : sinon le logo se décentre
          if seen_logo and not (ctx.island_of and ctx.island_of[e.name] == ctx.island_of["w.apple.main"]) then
            sbar.set(e.name, { width = on and 0 or e.props.width })
            if not (ctx.island_of and ctx.island_of[e.name]) then lead = e.name end
          end
        elseif e.name:match("^w%.apple%.") then seen_logo = true
        end
      end
      if on and lead then sbar.set(lead, { width = lead_w }) end
    end
    local gen = 0
    local function visible_x(item)
      local q = item:query()
      for _, r in pairs(q.bounding_rects or {}) do
        local x = tonumber(r.origin[1])
        if x and x > -9000 then return x end
      end
    end
    local function refresh(delay)
      gen = gen + 1
      local mine = gen
      if not open then
        for i = 1, MAX do it["m" .. i]:set({ drawing = false }) end
        return
      end
      sbar.exec((delay and ("sleep " .. delay .. "; ") or "") .. bin .. " -p", function(out)
        if mine ~= gen or not open then return end
        local rows = {}
        for xs, ws, title in tostring(out):gmatch("(%-?%d+)\t(%d+)\t([^\r\n]*)") do
          if #rows < MAX then rows[#rows + 1] = { x = tonumber(xs), w = tonumber(ws), title = title } end
        end
        local i, x1, prev_end = #rows, rows[1] and rows[1].x, nil
        for k, r in ipairs(rows) do
          -- les titres macOS se chevauchent d'1 px : on absorbe l'écart dans la
          -- largeur (pas de marge négative) ; un vrai saut (encoche) = marge.
          local w, nxt = r.w, rows[k + 1]
          if nxt and math.abs(nxt.x - (r.x + r.w)) <= 3 then w = nxt.x - r.x end
          local pad = (prev_end and r.x > prev_end) and (r.x - prev_end) or 0
          prev_end = r.x + w
          it["m" .. k]:set({ drawing = true, width = w, padding_left = pad, padding_right = 0,
                             label = { string = r.title, width = w } })
        end
        for j = i + 1, MAX do it["m" .. j]:set({ drawing = false }) end
        if not x1 then return end
        -- recale le 1er titre sur la position réelle du menu macOS
        sbar.exec("sleep 0.12", function()
          if mine ~= gen or not open then return end
          local cur = visible_x(it.m1)
          if cur and lead and math.abs(x1 - cur) >= 1 then
            lead_w = math.max(0, lead_w + math.floor(x1 - cur + 0.5))
            sbar.set(lead, { width = lead_w })
          end
        end)
      end)
    end
    ctx.menus_toggle = function()
      open = not open
      ctx.menus_open = open
      sbar.set("w.front_app.main", { drawing = not open })
      local isl = ctx.island_of and ctx.island_of["w.spaces.1"]
      if isl then sbar.set(isl, { drawing = not open }) end
      if ctx.spaces_refresh then ctx.spaces_refresh() end
      squeeze(open)
      refresh()
      -- mémorise l'état : un reload/redémarrage rouvre les menus s'ils l'étaient
      local f = io.open(state_file, "w"); if f then f:write(open and "1" or "0"); f:close() end
      return open
    end
    it.m1:set({ updates = true })
    do
      local f = io.open(state_file, "r")
      local was = f and f:read(1); if f then f:close() end
      if was == "1" then sbar.delay(1, function() if not open then ctx.menus_toggle() end end) end
    end
    it.m1:subscribe({ "front_app_switched", "display_change" }, function() if open then refresh(0.2) end end)
  end }
end

M.mode = function(spec, ctx)
  return {
    items = { { key = "main", props = simple(spec, ctx, "\u{f056e}", { update_freq = 2 }) } },
    setup = function(it)
      it.main:subscribe({ "routine", "forced" }, function()
        sbar.exec("aerospace list-modes --current 2>/dev/null", function(m)
          it.main:set({ label = (tostring(m):gsub("%s+", "")) })
        end)
      end)
    end,
  }
end

M.media = function(spec, ctx)
  local C = ctx.C
  local G = { prev = "\u{f04ae}", next = "\u{f04ad}", play = "\u{f040a}", pause = "\u{f03e4}", note = "\u{f075a}" }
  return {
    items = { { key = "main", props = simple(spec, ctx, G.note, {
      update_freq = 2, updates = true, drawing = false,
      popup = { align = "center", horizontal = true, height = 120 },
    }) } },
    setup = function(it)
      local m = it.main
      local pop = "popup." .. m.name
      local W_INFO = 230
      local st = { id = nil, title = "", artist = "", duration = 0, elapsed = 0, at = os.time(), playing = false, hover = false }

      local cover = sbar.add("item", "w.media.pop.cover", { position = pop, width = 112,
        padding_left = 8, padding_right = 0,
        icon = { string = G.note, font = { size = 40 }, color = C.muted, width = 104, align = "center" },
        label = { drawing = false },
        background = { drawing = true, color = C.transparent, height = 100, corner_radius = 10,
                       image = { drawing = false, scale = 0.5, corner_radius = 10 } } })
      local PADX = 16
      local soft = (C.fg & 0x00ffffff) | 0xa6000000
      local title = sbar.add("item", "w.media.pop.title", { position = pop, width = 0, y_offset = 30, padding_left = 0, padding_right = 0,
        icon = { drawing = false },
        label = { width = W_INFO, padding_left = PADX, font = { family = ctx.font, style = ctx.style("Heavy"), size = ctx.size + 2 } } })
      local artist = sbar.add("item", "w.media.pop.artist", { position = pop, width = 0, y_offset = 10, padding_left = 0, padding_right = 0,
        icon = { drawing = false },
        label = { width = W_INFO, padding_left = PADX, color = soft,
                  font = { family = ctx.font, style = ctx.style("Medium"), size = ctx.size } } })
      local t_left = sbar.add("item", "w.media.pop.tl", { position = pop, width = 0, y_offset = -34, padding_left = 0, padding_right = 0,
        icon = { drawing = false },
        label = { string = "0:00", padding_left = PADX, color = soft, font = { family = ctx.font, style = ctx.style("Semibold"), size = ctx.size - 2 } } })
      local t_right = sbar.add("item", "w.media.pop.tr", { position = pop, width = 0, y_offset = -34, padding_left = 0, padding_right = 0,
        icon = { drawing = false },
        label = { string = "0:00", width = W_INFO + PADX, align = "right", color = soft,
                  font = { family = ctx.font, style = ctx.style("Semibold"), size = ctx.size - 2 } } })
      local bar = sbar.add("slider", "w.media.pop.slider", W_INFO, { position = pop, y_offset = -14,
        padding_left = PADX, padding_right = 14, update_freq = 1,
        slider = { highlight_color = C.accent, percentage = 0,
                   background = { height = 6, corner_radius = 3, color = C.surface or C.border },
                   knob = { drawing = false } } })
      local function ctrl(key, glyph, cmd, size)
        return sbar.add("item", "w.media.pop." .. key, { position = pop, padding_left = 6, padding_right = 6,
          icon = { string = glyph, font = { size = size or 18 }, color = C.fg }, label = { drawing = false },
          click_script = "media-control " .. cmd .. "; sketchybar --trigger media_refresh" })
      end
      ctrl("prev", G.prev, "previous-track")
      local pp = ctrl("pp", G.pause, "toggle-play-pause", 26)
      ctrl("next", G.next, "next-track")
      sbar.add("item", "w.media.pop.end", { position = pop, width = 16, icon = { drawing = false }, label = { drawing = false } })

      local function utc_offset()
        local now = os.time()
        local u = os.date("!*t", now); u.isdst = nil
        return now - os.time(u)
      end
      local function iso(ts)
        local y, mo, d, h, mi, se = tostring(ts or ""):match("(%d+)-(%d+)-(%d+)T(%d+):(%d+):(%d+)")
        if not y then return os.time() end
        return os.time({ year = y, month = mo, day = d, hour = h, min = mi, sec = se }) + utc_offset()
      end
      local function fmt(sec)
        sec = math.max(0, math.floor(sec or 0))
        return string.format("%d:%02d", sec // 60, sec % 60)
      end
      local function position()
        if not st.playing then return st.elapsed end
        return math.min(st.duration, st.elapsed + (os.time() - st.at))
      end
      local function tick()
        local pos = position()
        local pct = st.duration > 0 and math.floor(pos / st.duration * 100) or 0
        bar:set({ slider = { percentage = pct } })
        t_left:set({ label = fmt(pos) })
        t_right:set({ label = "-" .. fmt(st.duration - pos) })
      end

      -- coupe en caractères (pas en octets) : sûr pour l'arabe et les accents
      local function cut(str, n)
        local ok, len = pcall(utf8.len, str)
        if not ok or not len or len <= n then return str end
        return str:sub(1, utf8.offset(str, n) - 1) .. "…"
      end
      local function bar_label()
        local full = (st.artist ~= "" and (st.artist .. " — ") or "") .. st.title
        m:set({ label = { string = st.hover and cut(full, 44) or cut(st.title, 20), max_chars = 0 } })
      end

      local function load_cover(id)
        local safe = tostring(id):gsub("[^%w]", "")
        local path = "/tmp/sb-cover-" .. safe .. ".jpg"
        sbar.exec("rm -f /tmp/sb-cover-*.jpg; media-control get | /usr/bin/python3 -c 'import json,sys,base64\n"
          .. "d=json.load(sys.stdin) or {}\n"
          .. "a=d.get(\"artworkData\")\n"
          .. "a and open(\"" .. path .. "\",\"wb\").write(base64.b64decode(a))' && [ -f " .. path .. " ] && sips -Z 200 " .. path
          .. " >/dev/null 2>&1 && echo ok", function(out)
          local ok = tostring(out):find("ok") ~= nil
          cover:set({ icon = { drawing = not ok },
                      background = { image = { string = ok and path or "", drawing = ok } } })
        end)
      end

      local function refresh()
        sbar.exec("media-control get --no-artwork 2>/dev/null", function(d)
          if type(d) ~= "table" or not d.title or d.title == "" then
            st.id = nil
            m:set({ drawing = false, popup = { drawing = false } })
            return
          end
          st.title, st.artist = d.title, d.artist or ""
          st.duration = tonumber(d.duration) or 0
          st.elapsed = tonumber(d.elapsedTime) or 0
          st.at = iso(d.timestamp)
          st.playing = d.playing == true
          local id = d.contentItemIdentifier or (st.title .. st.artist)
          if id ~= st.id then st.id = id; load_cover(id) end
          m:set({ drawing = true, icon = { string = st.playing and G.note or G.pause,
                                           color = st.playing and icon_color(spec, ctx) or C.muted } })
          bar_label()
          title:set({ label = cut(st.title, 24) })
          artist:set({ label = cut(st.artist ~= "" and st.artist or (d.album or ""), 30) })
          pp:set({ icon = st.playing and G.pause or G.play })
          tick()
        end)
      end

      sbar.add("event", "media_refresh")
      m:subscribe({ "routine", "forced", "system_woke", "media_refresh" }, refresh)
      bar:subscribe("routine", tick)
      bar:subscribe("mouse.clicked", function(env)
        local pct = tonumber(env.PERCENTAGE) or 0
        if st.duration > 0 then
          sbar.exec("media-control seek " .. string.format("%.1f", pct / 100 * st.duration), function()
            sbar.delay(0.3, refresh)
          end)
        end
      end)
      M._exclusive(m, "media")
      m:subscribe("mouse.entered", function()
        st.hover = true
        sbar.animate("tanh", 12, function() bar_label() end)
      end)
      m:subscribe("mouse.exited", function()
        if m:query().popup.drawing ~= "on" then st.hover = false; bar_label() end
      end)
      m:subscribe("mouse.exited.global", function()
        st.hover = false
        bar_label()
        m:set({ popup = { drawing = false } })
      end)
      m:subscribe("mouse.clicked", function(env)
        if env.BUTTON == "right" then
          sbar.exec("media-control toggle-play-pause", function() sbar.delay(0.3, refresh) end)
          return
        end
        if m:query().popup.drawing == "on" then
          m:set({ popup = { drawing = false } })
        else
          M._open_popup(m, "media")
          refresh()
        end
      end)
    end,
  }
end

local WEATHER = {
  ["o"] = "\u{f0599}", ["m"] = "\u{f0595}", ["mm"] = "\u{f0590}", ["mmm"] = "\u{f0590}",
  ["="] = "\u{f0591}", ["/"] = "\u{f0597}", ["."] = "\u{f0597}", ["//"] = "\u{f0597}",
  ["///"] = "\u{f0596}", ["*"] = "\u{f0598}", ["**"] = "\u{f0598}", ["***"] = "\u{f0598}",
  ["*/*"] = "\u{f0598}", ["x"] = "\u{f0592}", ["x/"] = "\u{f0592}",
  ["/!/"] = "\u{f0593}", ["!/"] = "\u{f0593}", ["*!*"] = "\u{f0593}",
}
M.weather = function(spec, ctx)
  return {
    items = { { key = "main", props = simple(spec, ctx, "\u{f0590}", { update_freq = 1200, label = { string = "…" }, click_script = "open https://wttr.in" }) } },
    setup = function(it)
      it.main:subscribe({ "routine", "forced", "system_woke" }, function()
        sbar.exec("curl -s -m 8 'https://wttr.in/?format=%x|%t'", function(out)
          local code, temp = tostring(out):match("^%s*(%S+)|%s*([%+%-]?%d+)")
          if code then it.main:set({ icon = WEATHER[code] or "\u{f0590}", label = temp:gsub("^%+", "") .. "°" }) end
        end)
      end)
    end,
  }
end

local function level_color(ctx, spec, v, warn, crit)
  if v >= crit then return ctx.C.red elseif v >= warn then return ctx.C.orange end
  return icon_color(spec, ctx)
end

M.cpu = function(spec, ctx)
  sbar.exec("killall cpu_load >/dev/null; $CONFIG_DIR/helpers/event_providers/cpu_load/bin/cpu_load cpu_update 2.0")
  return {
    items = { { key = "main", props = simple(spec, ctx, "\u{f0ee0}", { label = { string = "--%", width = cols(ctx, 3), align = "left" }, click_script = "open -a 'Activity Monitor'" }) } },
    setup = function(it)
      it.main:subscribe("cpu_update", function(env)
        local v = tonumber(env.total_load) or 0
        it.main:set({ icon = { color = level_color(ctx, spec, v, 60, 85) }, label = v .. "%" })
      end)
    end,
  }
end

M.ram = function(spec, ctx)
  return {
    items = { { key = "main", props = simple(spec, ctx, "\u{f035b}", { update_freq = 10, label = { string = "--%", width = cols(ctx, 3), align = "left" }, click_script = "open -a 'Activity Monitor'" }) } },
    setup = function(it)
      it.main:subscribe({ "routine", "forced", "system_woke" }, function()
        sbar.exec("memory_pressure -Q | awk '/percentage/ {gsub(\"%\",\"\",$5); print 100-$5}'", function(out)
          local v = tonumber(out) or 0
          it.main:set({ icon = { color = level_color(ctx, spec, v, 75, 90) }, label = v .. "%" })
        end)
      end)
    end,
  }
end

M.disk = function(spec, ctx)
  return {
    items = { { key = "main", props = simple(spec, ctx, "\u{f02ca}", { update_freq = 120, click_script = "open -a 'Disk Utility'" }) } },
    setup = function(it)
      it.main:subscribe({ "routine", "forced", "system_woke" }, function()
        sbar.exec("df -H /System/Volumes/Data | awk 'NR==2{gsub(\"%\",\"\",$5); print $5}'", function(out)
          local v = tonumber(out) or 0
          it.main:set({ icon = { color = level_color(ctx, spec, v, 80, 92) }, label = v .. "%" })
        end)
      end)
    end,
  }
end

M.net = function(spec, ctx, side)
  sbar.exec("killall network_load >/dev/null; $CONFIG_DIR/helpers/event_providers/network_load/bin/network_load en0 network_update 2.0")
  local small = { family = ctx.font, style = ctx.style("Bold"), size = math.max(ctx.size - 3, 8) }
  local colored = ctx.cfg.theme.iconsColored
  local up = { key = "up", props = { width = 0, y_offset = 5,
    icon = { string = icons.wifi.upload, font = small, padding_right = 2, color = colored and ctx.C.red or ctx.C.fg },
    label = { string = "--", font = small, width = cols(ctx, 4, small.size), align = "left" } } }
  local down = { key = "down", props = { y_offset = -5,
    icon = { string = icons.wifi.download, font = small, padding_right = 2, color = colored and ctx.C.blue or ctx.C.fg },
    label = { string = "--", font = small, width = cols(ctx, 4, small.size), align = "left" } } }
  -- l'item de largeur 0 doit être créé en premier pour se superposer
  local items = (side == "right") and { down, up } or { up, down }
  return {
    items = items,
    setup = function(it)
      local function short(s)
        local n, u = tostring(s):match("(%d+)%s*([KMG]?)")
        return n and (tostring(tonumber(n)) .. u) or "--"
      end
      it.up:subscribe("network_update", function(env)
        it.up:set({ label = short(env.upload) })
        it.down:set({ label = short(env.download) })
      end)
    end,
  }
end

-- ───────────── Menus déroulants (style commun) ─────────────
local POP_W = 260          -- largeur du menu
local IN_W = POP_W - 12    -- largeur d'une ligne (marge 6 de chaque côté)

local function soft(ctx) return (ctx.C.fg & 0x00ffffff) | 0x99000000 end   -- texte secondaire lisible
local function hl(ctx) return ctx.C.surface or ctx.C.border end

-- Survol : fond arrondi sous la ligne
local function hoverable(item, ctx)
  item:subscribe("mouse.entered", function() item:set({ background = { drawing = true } }) end)
  item:subscribe("mouse.exited", function() item:set({ background = { drawing = false } }) end)
end

local function base_row(parent, name, ctx, props)
  props.position = "popup." .. parent.name
  props.width = IN_W
  props.padding_left = 6
  props.padding_right = 6
  props.background = props.background or { color = hl(ctx), corner_radius = 8, height = 28 }
  local it = sbar.add("item", name, props)
  it:set({ background = { drawing = false } })   -- la couleur active le fond : on le cache jusqu'au survol
  return it
end

-- Titre + interrupteur
local function header(parent, name, ctx, title, glyph)
  local it = base_row(parent, name, ctx, {
    icon = { string = glyph .. "  " .. title, width = IN_W - 50, align = "left", padding_left = 10, color = ctx.C.fg,
             font = { family = ctx.font, style = ctx.style("Heavy"), size = ctx.size + 1 } },
    label = { string = "\u{f205}", width = 50, align = "right", padding_right = 10,
              font = { family = ctx.font, style = ctx.style("Regular"), size = ctx.size + 9 } },
  })
  hoverable(it, ctx)
  return it
end

-- Petit titre de section (remplace les séparateurs)
local function section(parent, name, ctx, text)
  return base_row(parent, name, ctx, {
    icon = { string = text, padding_left = 10, color = ctx.C.muted, y_offset = -3,
             font = { family = ctx.font, style = ctx.style("Bold"), size = ctx.size - 2 } },
    label = { drawing = false },
  })
end

-- Ligne info : libellé à gauche, valeur à droite
local function info(parent, name, ctx, left)
  return base_row(parent, name, ctx, {
    icon = { string = left, width = IN_W / 2, align = "left", padding_left = 10, color = soft(ctx),
             font = { family = ctx.font, style = ctx.style("Medium"), size = ctx.size } },
    label = { string = "—", width = IN_W / 2, align = "right", padding_right = 10, color = ctx.C.fg,
              font = { family = ctx.font, style = ctx.style("Bold"), size = ctx.size } },
  })
end

-- Ligne cliquable : glyphe + texte
local function action(parent, name, ctx, glyph, text, click, active)
  local it = base_row(parent, name, ctx, {
    icon = { string = glyph, width = 30, align = "center", padding_left = 4,
             color = active and ctx.C.accent or soft(ctx) },
    label = { string = text, width = IN_W - 40, padding_right = 10,
              color = active and ctx.C.fg or soft(ctx),
              font = { family = ctx.font, style = ctx.style(active and "Heavy" or "Medium"), size = ctx.size } },
    click_script = click,
  })
  hoverable(it, ctx)
  return it
end

-- Lignes pré-créées (pas de création/suppression à l'ouverture => pas de saut)
local function row_pool(parent, prefix, ctx, n)
  local rows, sig = {}, {}
  for i = 1, n do
    rows[i] = action(parent, prefix .. i, ctx, "", "", "", false)
    rows[i]:set({ drawing = false })
  end
  -- entries : { {glyph, text, click, active}, ... }
  return function(entries)
    for i = 1, n do
      local e = entries[i]
      local key = e and (e.glyph .. "|" .. e.text .. "|" .. e.click .. "|" .. tostring(e.active)) or "-"
      if sig[i] ~= key then
        sig[i] = key
        if e then
          rows[i]:set({
            drawing = true,
            click_script = e.click,
            icon = { string = e.glyph, color = e.active and ctx.C.accent or soft(ctx) },
            label = { string = e.text, color = e.active and ctx.C.fg or soft(ctx),
                      font = { family = ctx.font, style = ctx.style(e.active and "Heavy" or "Medium"), size = ctx.size } },
          })
        else
          rows[i]:set({ drawing = false })
        end
      end
    end
  end
end

-- Un seul menu ouvert à la fois
sbar.add("event", "popups_close")
local function exclusive(item, owner)
  item:subscribe("popups_close", function(env)
    if env.OWNER ~= owner then item:set({ popup = { drawing = false } }) end
  end)
end
local function open_popup(item, owner)
  sbar.trigger("popups_close", { OWNER = owner })
  item:set({ popup = { drawing = true } })
end
M._exclusive, M._open_popup = exclusive, open_popup

local function clean(str) return (tostring(str or ""):gsub("%s+", "")) end

M.wifi = function(spec, ctx)
  return {
    items = { { key = "main", props = simple(spec, ctx, icons.wifi.connected, {
      label = { drawing = false }, popup = { align = "center", height = 30 } }) } },
    setup = function(it)
      local w = it.main
      local hdr = header(w, "w.wifi.pop.hdr", ctx, "Wi-Fi", icons.wifi.connected)
      section(w, "w.wifi.pop.s1", ctx, "RÉSEAU")
      local ip = info(w, "w.wifi.pop.ip", ctx, "Adresse IP")
      local gw = info(w, "w.wifi.pop.gw", ctx, "Routeur")
      local band = info(w, "w.wifi.pop.band", ctx, "Bande")
      local mode = info(w, "w.wifi.pop.mode", ctx, "Norme")
      action(w, "w.wifi.pop.more", ctx, "\u{f0493}", "Réglages Wi-Fi…",
        "sketchybar --set w.wifi.main popup.drawing=off; open 'x-apple.systempreferences:com.apple.wifi-settings-extension'")

      local powered = true
      local function update_icon()
        sbar.exec("networksetup -getairportpower en0; ipconfig getifaddr en0", function(out)
          out = tostring(out)
          powered = out:find(": On") ~= nil
          local addr = out:match("\n(%d+%.%d+%.%d+%.%d+)")
          local ok = powered and addr ~= nil
          w:set({ icon = { string = ok and icons.wifi.connected or icons.wifi.disconnected,
                           color = ok and icon_color(spec, ctx) or ctx.C.muted } })
          hdr:set({ label = { string = powered and "\u{f205}" or "\u{f204}", color = powered and ctx.C.accent or ctx.C.muted } })
          ip:set({ label = addr or "—" })
        end)
      end
      local function fill()
        sbar.exec("route -n get default 2>/dev/null | awk '/gateway/ {print $2}'", function(r)
          gw:set({ label = clean(r) ~= "" and clean(r) or "—" })
        end)
        sbar.exec("system_profiler SPAirPortDataType 2>/dev/null | awk '/Current Network Information/{f=1} f&&/PHY Mode/{print $3} f&&/Channel/{print $2, $3; exit}'", function(r)
          local phy, ch, b = tostring(r):match("(%S+)%s+(%d+)%s+%((%S+),")
          band:set({ label = b and (b .. " · ch " .. ch) or "—" })
          mode:set({ label = phy or "—" })
        end)
      end
      local function toggle_power()
        sbar.exec("networksetup -setairportpower en0 " .. (powered and "off" or "on"), function()
          sbar.delay(2, function() update_icon(); fill() end)
        end)
      end

      exclusive(w, "wifi")
      hdr:subscribe("mouse.clicked", toggle_power)
      w:subscribe({ "wifi_change", "system_woke", "forced" }, update_icon)
      w:subscribe("mouse.clicked", function(env)
        if env.BUTTON == "right" then toggle_power(); return end
        if w:query().popup.drawing == "on" then w:set({ popup = { drawing = false } }); return end
        open_popup(w, "wifi")
        update_icon(); fill()
      end)
      w:subscribe("mouse.exited.global", function() w:set({ popup = { drawing = false } }) end)
      update_icon(); fill()
    end,
  }
end

M.bt = function(spec, ctx)
  local json = require("studio.json")
  return {
    items = { { key = "main", props = simple(spec, ctx, "\u{f00af}", { update_freq = 30, label = { drawing = false },
      popup = { align = "center", height = 30 } }) } },
    setup = function(it)
      local b = it.main
      local hdr = header(b, "w.bt.pop.hdr", ctx, "Bluetooth", "\u{f00af}")
      section(b, "w.bt.pop.s1", ctx, "APPAREILS")
      local powered = true
      local fill_rows = row_pool(b, "w.bt.pop.dev.", ctx, 8)

      local function update_icon()
        sbar.exec("command -v blueutil >/dev/null && blueutil -p || echo x", function(out)
          local v = clean(out)
          powered = v == "1"
          b:set({ drawing = v ~= "x", icon = { string = powered and "\u{f00af}" or "\u{f00b2}",
                  color = powered and icon_color(spec, ctx) or ctx.C.muted } })
          hdr:set({ label = { string = powered and "\u{f205}" or "\u{f204}", color = powered and ctx.C.accent or ctx.C.muted } })
        end)
      end

      local function list()
        sbar.exec("blueutil --paired --format json", function(out)
          local devs = out
          if type(devs) ~= "table" then
            local ok, d = pcall(json.decode, tostring(out))
            if not ok or type(d) ~= "table" then return end
            devs = d
          end
          -- appareils nommés, sans doublon, connectés en tête
          local seen, kept = {}, {}
          for _, d in ipairs(devs) do
            local name = tostring(d.name or ""):gsub("%s+$", "")
            if name ~= "" and not name:match("^%x%x[:%-]%x%x") and not seen[name] then
              seen[name] = true
              d.clean = name
              kept[#kept + 1] = d
            end
          end
          table.sort(kept, function(a, c)
            if (a.connected == true) ~= (c.connected == true) then return a.connected == true end
            return a.clean:lower() < c.clean:lower()
          end)
          local entries = {}
          for _, d in ipairs(kept) do
            if #entries >= 8 then break end
            local low = d.clean:lower()
            local glyph = "\u{f00af}"
            if low:find("airpods") or low:find("buds") or low:find("casque") or low:find("headset") then glyph = "\u{f02cb}"
            elseif low:find("kb") or low:find("keyboard") or low:find("clavier") then glyph = "\u{f030c}"
            elseif low:find("mouse") or low:find("souris") or low:find("harpoon") then glyph = "\u{f037d}" end
            entries[#entries + 1] = { glyph = glyph, text = d.clean, active = d.connected == true,
              click = "blueutil --" .. (d.connected and "disconnect" or "connect") .. " " .. d.address
                .. " >/dev/null 2>&1; sketchybar --trigger bt_refresh" }
          end
          fill_rows(entries)
        end)
      end
      local function toggle_power()
        sbar.exec("blueutil -p " .. (powered and "0" or "1"), function()
          sbar.delay(1, function() update_icon(); list() end)
        end)
      end

      exclusive(b, "bt")
      sbar.add("event", "bt_refresh")
      b:subscribe("bt_refresh", function() list(); update_icon() end)
      hdr:subscribe("mouse.clicked", toggle_power)
      b:subscribe({ "routine", "forced", "system_woke" }, function() update_icon(); list() end)
      b:subscribe("mouse.clicked", function(env)
        if env.BUTTON == "right" then toggle_power(); return end
        if b:query().popup.drawing == "on" then b:set({ popup = { drawing = false } }); return end
        open_popup(b, "bt")
        update_icon(); list()
      end)
      b:subscribe("mouse.exited.global", function() b:set({ popup = { drawing = false } }) end)
    end,
  }
end

M.volume = function(spec, ctx)
  local C = ctx.C
  local function vol_icon(v, muted)
    if muted or v == 0 then return icons.volume._0 end
    if v > 60 then return icons.volume._100 elseif v > 30 then return icons.volume._66
    elseif v > 10 then return icons.volume._33 end
    return icons.volume._10
  end
  return {
    items = { { key = "main", props = simple(spec, ctx, icons.volume._100, { update_freq = 10, popup = { align = "center", height = 30 } }) } },
    setup = function(it)
      local v = it.main
      local pop = "popup." .. v.name
      local st = { vol = 0, muted = false }

      local hdr = header(v, "w.volume.pop.hdr", ctx, "Son", icons.volume._100)
      local slider = sbar.add("slider", "w.volume.pop.slider", POP_W - 32, { position = pop,
        padding_left = 16, padding_right = 16,
        slider = { highlight_color = C.accent, percentage = 0,
                   background = { height = 6, corner_radius = 3, color = C.surface or C.border },
                   knob = { string = "\u{f111}", drawing = true, color = C.fg,
                            font = { family = ctx.font, style = ctx.style("Regular"), size = ctx.size + 2 } } } })
      section(v, "w.volume.pop.s1", ctx, "SORTIE")

      local function render()
        local ic = vol_icon(st.vol, st.muted)
        v:set({ icon = { string = ic, color = st.muted and C.muted or icon_color(spec, ctx) },
                label = st.muted and "muet" or (st.vol .. "%") })
        hdr:set({ icon = { string = ic .. "  Son" },
                  label = { string = st.muted and "\u{f204}" or "\u{f205}", color = st.muted and C.muted or C.accent } })
        slider:set({ slider = { percentage = st.vol } })
      end

      local function read_mute()
        sbar.exec("osascript -e 'get volume settings'", function(out)
          out = tostring(out)
          st.vol = tonumber(out:match("output volume:(%d+)")) or st.vol
          st.muted = out:find("output muted:true") ~= nil
          render()
        end)
      end

      local fill_rows = row_pool(v, "w.volume.pop.dev.", ctx, 10)

      local function list_devices()
        sbar.exec("SwitchAudioSource -c -t output; echo '#'; SwitchAudioSource -a -t output", function(out)
          local cur, all = tostring(out):match("^(.-)\n#\n(.*)$")
          if not cur then return end
          local entries = {}
          for dev in all:gmatch("[^\n]+") do
            if #entries >= 10 then break end
            local low = dev:lower()
            local glyph = "\u{f04c3}"                                   -- enceinte
            if low:find("headset") or low:find("airpods") or low:find("casque") or low:find("buds") then glyph = "\u{f02cb}"
            elseif low:find("lf27") or low:find("hdmi") or low:find("display") or low:find("écran") then glyph = "\u{f0379}"
            elseif low:find("macbook") then glyph = "\u{f0322}" end
            entries[#entries + 1] = { glyph = glyph, text = dev, active = dev == cur,
              click = "SwitchAudioSource -t output -s \"" .. dev:gsub('"', '\\"') .. "\" >/dev/null; sketchybar --trigger volume_devices" }
          end
          fill_rows(entries)
        end)
      end

      exclusive(v, "volume")
      list_devices()   -- liste prête avant la première ouverture
      sbar.add("event", "volume_devices")
      v:subscribe("volume_devices", function()
        list_devices()
        sbar.delay(0.5, read_mute)
      end)
      v:subscribe({ "routine", "forced", "system_woke" }, function() read_mute() end)
      v:subscribe("volume_change", function(env)
        st.vol = tonumber(env.INFO) or 0
        read_mute()
      end)
      slider:subscribe("mouse.clicked", function(env)
        local pct = tonumber(env.PERCENTAGE) or 0
        sbar.exec('osascript -e "set volume output volume ' .. pct .. '" -e "set volume output muted false"')
      end)
      local function toggle_mute()
        sbar.exec("osascript -e 'set volume output muted " .. (st.muted and "false" or "true") .. "'", function()
          sbar.delay(0.2, read_mute)
        end)
      end
      hdr:subscribe("mouse.clicked", toggle_mute)
      v:subscribe("mouse.scrolled", function(env)
        local d = env.INFO.delta
        if env.INFO.modifier ~= "ctrl" then d = d * 5 end
        sbar.exec('osascript -e "set volume output volume (output volume of (get volume settings) + ' .. d .. ')"')
      end)
      v:subscribe("mouse.clicked", function(env)
        if env.BUTTON == "right" then toggle_mute(); return end
        if v:query().popup.drawing == "on" then v:set({ popup = { drawing = false } }); return end
        open_popup(v, "volume")
        list_devices(); read_mute()
      end)
      v:subscribe("mouse.exited.global", function() v:set({ popup = { drawing = false } }) end)
    end,
  }
end

M.battery = function(spec, ctx)
  return {
    items = { { key = "main", props = simple(spec, ctx, icons.battery._100, { update_freq = 60 }) } },
    setup = function(it)
      it.main:subscribe({ "routine", "forced", "power_source_change", "system_woke" }, function()
        sbar.exec("pmset -g batt", function(info)
          info = tostring(info)
          local c = tonumber(info:match("(%d+)%%")) or 0
          local ic, col = icons.battery._100, icon_color(spec, ctx)
          if info:find("AC Power") then ic = icons.battery.charging
          elseif c > 80 then ic = icons.battery._100
          elseif c > 60 then ic = icons.battery._75
          elseif c > 40 then ic = icons.battery._50
          elseif c > 20 then ic, col = icons.battery._25, ctx.C.yellow
          else ic, col = icons.battery._0, ctx.C.red end
          it.main:set({ icon = { string = ic, color = col }, label = c .. "%" })
        end)
      end)
    end,
  }
end

M.kbd = function(spec, ctx)
  sbar.add("event", "input_change", "AppleSelectedInputSourcesChangedNotification")
  return {
    items = { { key = "main", props = simple(spec, ctx, "\u{f030c}") } },
    setup = function(it)
      it.main:subscribe({ "input_change", "forced", "system_woke" }, function()
        sbar.exec("defaults read ~/Library/Preferences/com.apple.HIToolbox.plist AppleSelectedInputSources | awk -F'= ' '/KeyboardLayout Name/ {gsub(/[;\"]/,\"\",$2); print $2; exit}'", function(out)
          local name = tostring(out):gsub("%s+$", "")
          local map = { French = "FR", ["French - PC"] = "FR", ABC = "US", ["U.S."] = "US", British = "UK", Arabic = "AR" }
          it.main:set({ label = map[name] or name:sub(1, 2):upper() })
        end)
      end)
    end,
  }
end

local JOURS = { "Dim", "Lun", "Mar", "Mer", "Jeu", "Ven", "Sam" }
local MOIS = { "janv", "févr", "mars", "avr", "mai", "juin", "juil", "août", "sept", "oct", "nov", "déc" }

M.date = function(spec, ctx)
  return {
    items = { { key = "main", props = { update_freq = 60, icon = { drawing = false },
      label = { color = ctx.C.muted, font = { style = ctx.style("Semibold") } }, click_script = "open -a Calendar" } } },
    setup = function(it)
      it.main:subscribe({ "routine", "forced", "system_woke" }, function()
        local t = os.date("*t")
        it.main:set({ label = string.format("%s %d %s", JOURS[t.wday], t.day, MOIS[t.month]) })
      end)
    end,
  }
end

M.time = function(spec, ctx)
  return {
    items = { { key = "main", props = { update_freq = 10, icon = { drawing = false },
      label = { color = icon_color(spec, ctx), font = { style = ctx.style("Heavy"), size = ctx.size + 1 } }, click_script = "open -a Clock" } } },
    setup = function(it)
      it.main:subscribe({ "routine", "forced", "system_woke" }, function()
        it.main:set({ label = os.date("%H:%M") })
      end)
    end,
  }
end

return M
