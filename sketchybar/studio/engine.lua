-- Moteur « bar studio » : construit toute la barre depuis studio.json
-- (exporté par la page Bar Studio). Rien à éditer ici pour changer le design.
local json = require("studio.json")
local widgets = require("studio.widgets")

local path = os.getenv("HOME") .. "/.config/sketchybar/studio.json"
local fh = assert(io.open(path, "r"), "studio.json introuvable")
local cfg = json.decode(fh:read("a"))
fh:close()

local B, T = cfg.bar, cfg.theme

local function hex(h, a)
  local n = tonumber((h or "#ffffff"):sub(2), 16) or 0xffffff
  return (math.floor((a or 1) * 255 + 0.5) << 24) | n
end

local C = { transparent = 0x00000000 }
for k, v in pairs(T.colors) do
  if type(v) == "string" and v:sub(1, 1) == "#" then C[k] = hex(v) end
end
C.bg_a = hex(T.colors.bg, (T.alpha or 100) / 100)
-- Options « verre » (facultatives, absentes = comportement d'origine)
C.border_a = hex(T.colors.border, (T.borderAlpha or 100) / 100)
local popup_bg = hex(T.popupBg or T.colors.bg, (T.popupAlpha or 100) / 100)
local popup_border = T.borderAlpha and C.border_a or hex(T.colors.muted, 0.35)

local hack = T.font:find("Hack") ~= nil
local function style(w)
  if hack then return (w == "Regular") and "Regular" or "Bold" end
  return ({ Regular = "Regular", Medium = "Medium", Semibold = "SemiBold", Bold = "Bold", Heavy = "ExtraBold" })[w]
end

local ctx = { cfg = cfg, C = C, hex = hex, font = T.font, style = style, size = T.size or 12 }

-- Barre
local solid = cfg.layout == "bar"
sbar.bar({
  position = "top",
  height = B.height,
  y_offset = B.yOffset,
  margin = B.margin,
  corner_radius = solid and B.radius or 0,
  border_width = solid and B.border or 0,
  border_color = C.border_a,
  color = solid and C.bg_a or C.transparent,
  blur_radius = solid and (B.blur or 0) or 0,
  shadow = solid and B.shadow or false,
  padding_left = (cfg.layout == "bar" or cfg.layout == "bare") and B.pad or 0,
  padding_right = (cfg.layout == "bar" or cfg.layout == "bare") and B.pad or 0,
  topmost = B.topmost or "window",  -- "on" : passe au-dessus de la barre de menus macOS
  sticky = true,
  notch_width = 220,
})

sbar.default({
  updates = "when_shown",
  icon = {
    font = { family = T.font, style = style("Bold"), size = ctx.size + 2 },
    color = C.fg, padding_left = 0, padding_right = 0,
  },
  label = {
    font = { family = T.font, style = style("Semibold"), size = ctx.size },
    color = C.fg, padding_left = 0, padding_right = 0,
  },
  background = { drawing = false, corner_radius = 7, height = (B.island or (B.height - 2)) - 8 },
  popup = { y_offset = 6, blur_radius = T.popupBlur or 40, background = { color = popup_bg, border_color = popup_border, border_width = 1, corner_radius = 14, padding_left = 0, padding_right = 0, shadow = { drawing = true } } },
  padding_left = 0, padding_right = 0,
  scroll_texts = false,
})

local island = {
  background = {
    drawing = true,
    color = C.bg_a,
    border_color = C.border_a,
    border_width = B.border,
    corner_radius = B.radius,
    height = math.max(B.island or (B.height - 2), 16),  -- B.island : hauteur d'îlot indépendante de la zone cliquable
    shadow = { drawing = B.shadow or false },
  },
}

-- Construit une colonne (gauche ou droite) dans l'ordre visuel
local counter = 0
local function spacer(w)
  counter = counter + 1
  return { name = "studio.sp." .. counter, props = { width = w, icon = { drawing = false }, label = { drawing = false } } }
end

local function build(side, list)
  local seq, groups, setups = {}, {}, {}
  local outer = (cfg.layout == "pills") and 0 or (B.gap / 2 + 2)
  local inner = (cfg.layout == "pills") and B.pad or 0

  local function add_widget(spec)
    local w = widgets[spec.id]
    if not w then return nil end
    local def = w(spec, ctx, side)
    def.id = spec.id
    local names = {}
    for idx, it in ipairs(def.items) do
      it.name = "w." .. spec.id .. "." .. it.key
      it.props = it.props or {}
      if idx == 1 then it.props.padding_left = (it.props.padding_left or 0) + outer + inner end
      if idx == #def.items then it.props.padding_right = (it.props.padding_right or 0) + outer + inner end
      seq[#seq + 1] = it
      names[#names + 1] = it.name
    end
    setups[#setups + 1] = def
    return names
  end

  if cfg.layout == "islands" and #list > 0 then
    -- Un îlot par suite de widgets partageant le même `group` (facultatif :
    -- sans `group`, tout le côté forme un seul îlot comme avant).
    local cur, members
    local function close()
      local s = spacer(B.pad / 2); seq[#seq + 1] = s
      members[#members + 1] = s.name
      groups[#groups + 1] = members
      members = nil
    end
    for _, spec in ipairs(list) do
      local g = spec.group or "_"
      if not members or g ~= cur then
        if members then close(); seq[#seq + 1] = spacer(B.gap) end
        cur = g
        local s = spacer(B.pad / 2); seq[#seq + 1] = s
        members = { s.name }
      end
      for _, n in ipairs(add_widget(spec) or {}) do members[#members + 1] = n end
    end
    if members then close() end
  elseif cfg.layout == "pills" then
    for i, spec in ipairs(list) do
      if i > 1 then seq[#seq + 1] = spacer(B.gap) end
      local names = add_widget(spec)
      if names then groups[#groups + 1] = names end
    end
  else
    for _, spec in ipairs(list) do add_widget(spec) end
  end

  if side == "left" then ctx.left_seq = seq end  -- ordre visuel, pour widgets.menus
  -- sketchybar empile les items « right » depuis le bord : on crée à l'envers
  local created = {}
  local from, to, step = 1, #seq, 1
  if side == "right" then from, to, step = #seq, 1, -1 end
  for i = from, to, step do
    local it = seq[i]
    it.props.position = side
    created[it.name] = sbar.add(it.type or "item", it.name, it.props)
  end
  for gi, members in ipairs(groups) do
    sbar.add("bracket", "studio.island." .. side .. "." .. gi, members, island)
    ctx.island_of = ctx.island_of or {}
    for _, n in ipairs(members) do ctx.island_of[n] = "studio.island." .. side .. "." .. gi end
  end
  for _, def in ipairs(setups) do
    local items = {}
    for _, it in ipairs(def.items) do items[it.key] = created["w." .. def.id .. "." .. it.key] end
    if def.setup then def.setup(items) end
  end
end

local left, right = {}, {}
for _, spec in ipairs(cfg.widgets) do
  if spec.on then
    if spec.side == "left" then left[#left + 1] = spec else right[#right + 1] = spec end
  end
end
build("left", left)
build("right", right)

-- bar.topmost = "on" : sketchybar reste devant la barre de menus macOS pour que
-- les clics ne soient pas volés. Un clic sur le logo (widgets.apple) la repasse
-- derrière ; on reprend la priorité dès que la souris revient sur la barre.
if B.topmost == "on" then
  local guard = sbar.add("item", "studio.guard", { drawing = false, updates = true })
  guard:subscribe("mouse.entered.global", function()
    if ctx.os_bar_since and os.time() - ctx.os_bar_since >= 2 then
      ctx.os_bar_since = nil
      sbar.bar({ topmost = "on" })
    end
  end)
end
