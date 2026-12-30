-- =============================================
-- TC MINIATURES - SPAWNER
-- =============================================
-- Contains no models. On load it fetches catalog/version.json and catalog/index.json from
-- GitHub. The spawner (the hub, a tile with art) draws a side console as object XML UI: status
-- beside it, action icons below it, then faction icons with the open faction's variants and
-- units next to them. Clicking a unit fetches that unit's file and spawns its models on a labelled
-- platform to the right of the console (clicking it again removes them).
--
-- Spawned objects carry the tag TCM_Spawned and a memo "<token>|<faction>/<unit>". The token
-- is a random id saved in this object's state, so it survives GUID changes (TTS reassigns
-- GUIDs on collision, e.g. when a save with another spawner is loaded).

local SPAWNER_VERSION = 26

-- ===================== CONFIG =====================
local RAW_BASE  = "https://raw.githubusercontent.com/PriestofMork/TTS-TC-Model-Collection/main/"
local ART_BASE  = RAW_BASE .. "console/"   -- the console's images, made by tools/make_console_art.py
local SPAWN_TAG = "TCM_Spawned"
local MODEL_TAG      = "TCM_Model"        -- models running tts/model.lua
local PLATFORM_NAME  = "TC spawn platform"

-- Layout, in world units relative to the spawner (follows its position and rotation, not its
-- scale). The player reading the spawner sits on its local +z side (tested in TTS: an XML panel
-- with rotation "0 0 180" reads upright from there). The console runs from the hub toward the
-- player; the spawn area lies to its right, its top edge level with the hub's far edge.
local AREA_GAP      = 1.0    -- between the console and the spawn area
-- Each unit is a block (its platform). Blocks are packed into an area AREA_WIDTH wide, rows from
-- the top edge toward the player, nearest free spot first, so a removed unit's space is reused.
local AREA_WIDTH    = 27     -- fits two full-width units (MAX_ROW_WIDTH + margins) side by side
local MAX_ROW_WIDTH = 12     -- a unit's models wrap after this width
local MODEL_PAD     = 0.4    -- space between models in a row
local ROW_GAP       = 0.6    -- space between rows
local LABEL_DEPTH   = 1.1    -- room reserved for a unit's label in front of its first row
local LABEL_CHAR    = 0.4    -- estimated label width per character at LABEL_FONT
local NOTE_DEPTH    = 0.5    -- room for a block's small note line (warbands: how to swap)
local NOTE_FONT     = 20
local NOTE_CHAR     = 0.17   -- estimated note width per character at NOTE_FONT
local BLOCK_GAP     = 0.8    -- space between two units' platforms
local GROUP_DEPTH   = 0.9    -- room for a theme heading in front of its rows (All models: Vanilla, subfactions)
local GROUP_FONT    = 22
local GROUP_CHAR    = 0.19   -- estimated heading width per character at GROUP_FONT
local GROUP_COLOR   = {0.88, 0.69, 0.31}   -- headings in the console's gold

-- Each unit stands on its own locked platform, raised above the surface the spawner stands
-- on, so spawned models never land in terrain or on the board.
local PLATFORM_HEIGHT    = 2      -- top of the platform above the spawner's base (inches)
local PLATFORM_THICKNESS = 0.2
local PLATFORM_MARGIN    = 0.5    -- platform border around the label and rows
local PLATFORM_COLOR     = {0.12, 0.12, 0.12}
local SPAWN_HEIGHT       = 0.3    -- models are spawned this far above the platform and settle

-- Catalog models have rotY 0 (export resets it) and get the spawner's yaw.
-- 3D text lying flat on the table: pitch 90. Yaw 180 reads upright for the panel's reader.
local LABEL_PITCH = 90
local LABEL_YAW   = 180
local LABEL_FONT  = 36

local BATCH_SIZE = 8         -- objects spawned or destroyed per frame (heavy models: fewer is smoother)

local UI_MARGIN = 5          -- console: extra lift above the hub's top face, in UI units

-- Extend UI area: above the spawn area (away from the player), as wide as two units. Any model
-- dropped into it gets the model script (tts/model.lua) with the faction picked in it.
local EXT_GAP    = 2.0       -- between the spawn area's top edge and the Extend area (platforms are 2" high and hide what's just behind them)
local EXT_W      = 14
local EXT_D      = 6
local COL_EXT    = "#E0B050"
local FIGURES    = {Custom_Model = true, Custom_Assetbundle = true, Figurine_Custom = true}

-- Side console, in world inches (the root panel undoes the hub's scale: 100 UI units = 1").
local CON_GAP    = 0.3       -- spacing between console parts
local STATUS_W   = 4.0       -- status box beside the hub
local ACTION     = 1.0       -- action icons below the hub
local ICON       = 1.1       -- faction icons
local LIST_W     = 4.6       -- import and settings column
-- The open faction: plates for its subfactions, next to them plates for its units, cut like the
-- faction icons (images from tools/make_console_art.py, which has the same sizes). Heights and gaps
-- fit the icon column: two units or one and a half subfactions per icon. Together no wider than
-- the status box reaches, so the spawn area starts where it always did.
local SUB_W, SUB_H, SUB_GAP    = 3.0, 0.77, 0.0633
local UNIT_W, UNIT_H, UNIT_GAP = 3.55, 0.56, 0.065
local NUM_W      = 0.55      -- a unit's count, on the right end of its plate
local PANEL_W    = SUB_W + 0.15 + UNIT_W
local ROW_H      = 0.46      -- plain rows (settings)
local COL_TEXT   = "#EEE6D8"
local COL_BOX    = "#0D0B0BD9"                          -- status / import background
local COL_ROW    = "#2A2624|#3A3532|#1E1B1A|#2A2624"    -- normal|hover|pressed|disabled
local COL_ON     = "#7F2119|#9A2A20|#5E1812|#7F2119"    -- main button; plates without an image: chosen
local COL_ALL    = "#6B5420|#80662A|#4E3D17|#6B5420"    -- "Apply script"
local COL_ICON   = "#FFFFFF|#FFFFFF|#CCCCCC|#FFFFFF"
local COL_DIM    = "#707070|#B0B0B0|#909090|#707070"    -- faction icons that aren't open

-- Art for the action icons (Trench Crusade art by Mike Franchina, hotlinked from ArtStation).
local ART = {
    import   = "https://cdnb.artstation.com/p/assets/images/images/031/677/223/large/mike-franchina-procession-pilgrimage-web.jpg?1604303199",
    settings = "https://cdnb.artstation.com/p/assets/images/images/031/363/803/large/mike-franchina-flak-battery2.jpg?1603392122",
    clear    = "https://cdnb.artstation.com/p/assets/images/images/024/247/491/large/mike-franchina-cardinal-of-malady.jpg?1581794458",
    extend   = "https://cdna.artstation.com/p/assets/images/images/021/700/638/large/mike-franchina-aspect-of-the-wolf-small.jpg?1572626489",
}
-- Faction icons: the same images as the activation token in tts/model.lua.
local ICONS = {
    ["default"]                           = "https://steamusercontent-a.akamaihd.net/ugc/17565077082788158933/75472FA5DF4D9A5A79DFCACCF02E6D044B0AB70F/",
    ["new-antioch"]                       = "https://steamusercontent-a.akamaihd.net/ugc/12140870569665962018/647EDFF35D1397EC9577768D1913B378FD7F36CB/",
    ["trench-pilgrims"]                   = "https://steamusercontent-a.akamaihd.net/ugc/10865693481180792483/AE8CC3A0A475582AAA8BB10EC12569BAC5AF6C1A/",
    ["iron-sultanate"]                    = "https://steamusercontent-a.akamaihd.net/ugc/11011531862432102694/E93E2E25F8A724A188A450B906DFAA25E146F085/",
    ["heretic-legion"]                    = "https://steamusercontent-a.akamaihd.net/ugc/11780656566766941905/005DCBF2BD729C494E5EC0DA58CF0398ABA447A8/",
    ["cult-of-the-black-grail"]           = "https://steamusercontent-a.akamaihd.net/ugc/15933842057862161695/5D24970A3042BDF9747BFC7DC74039B64C17BD99/",
    ["court-of-the-seven-headed-serpent"] = "https://steamusercontent-a.akamaihd.net/ugc/12527179569780597784/62EFCEC8605897141AC23B9F8E49A464589B2001/",
}
-- The colours of those icons' lines, for the plates: {normal, dimmed}.
local TINTS = {
    ["default"]                           = {"#F2DC5A", "#8A7D33"},
    ["new-antioch"]                       = {"#F1F1F6", "#85858A"},
    ["trench-pilgrims"]                   = {"#F1F1F6", "#85858A"},
    ["iron-sultanate"]                    = {"#FFF1D2", "#8C8473"},
    ["heretic-legion"]                    = {"#F23A33", "#8F2420"},
    ["cult-of-the-black-grail"]           = {"#86AC50", "#52692F"},
    ["court-of-the-seven-headed-serpent"] = {"#EE9062", "#8E563A"},
}
-- ==================================================

-- The plates' images: "unit:<name>", "sub:<name>" (with "_on": on the table / chosen), "num:<n>",
-- "all:...", "base:?" -> file name, from console/labels.json. They are images because TTS has only
-- Arial for its interface. A name without one gets a plain button.
local labels = {}

local index        = nil     -- decoded catalog/index.json
local factionById  = {}
local menuFactions = {}      -- the factions the menu shows (see buildMenuFactions)
local homebrewOn   = {}      -- importOnly (homebrew) faction id -> true: shown in the menu (Settings)
local token        = nil
local sel          = {f = nil, sub = nil}
-- "faction/unit" (or "warband/...") -> {x, z, w, d}: the platform of a unit on the table, in
-- layout units. A unit is on the table exactly when it has a block; saved with the state.
local blocks       = {}
local busy         = false
local status       = "Loading catalog..."
local renderPending = false
local unitCache    = {}      -- unit file -> decoded entries (for the loaded catalog version)
local scriptsOn    = true    -- put tts/model.lua into spawned models
local modelScript  = nil     -- tts/model.lua without comments, fetched on load
local modelScriptJson = nil  -- the same, as a JSON string (encoded once, spliced into spawn data)
local loadId       = 0       -- counts catalog loads, so an old load's connection warning stays quiet
local listMode     = "units" -- what the console's list column shows: "units", "import", "settings"
local importText   = ""      -- what was pasted; kept here, the box itself isn't re-rendered
local extendOn     = false   -- the Extend UI area is shown (and active)
local extendF      = nil     -- faction id picked in the Extend UI area

-- ============ UTIL ============
local function xmlEscape(s)
    return (tostring(s):gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"):gsub('"', "&quot;"))
end

-- The spawner is always the same object: a Custom_Tile with Mike Franchina's Sword Saint art
-- (published at scale 1.5, 1, 1.5). HUB_SIZE is its size at scale 1, measured in TTS; it's a
-- constant because getBoundsNormalized would also count any buttons on the object.
local HUB_SIZE = {x = 2.5686, y = 0.2, z = 2}

-- The spawner's size in world units, rotation ignored.
local function hubBounds()
    local s = self.getScale()
    return {x = HUB_SIZE.x * s.x, y = HUB_SIZE.y * s.y, z = HUB_SIZE.z * s.z}
end

local function uiHeight()
    -- UI units are 100 per local unit.
    local halfLocal = hubBounds().y / 2 / self.getScale().y
    return -math.ceil(halfLocal * 100 + UI_MARGIN)
end

-- Height of the surface the hub lies on.
local function tableY()
    return self.getPosition().y - hubBounds().y / 2
end

-- Spawner-relative (x, z) -> world position at world height y: x to the player's right, z away
-- from them. positionToWorld takes local (scaled) units, so world units are divided by the scale.
local function toWorld(x, z, y)
    local s = self.getScale()
    local pos = self.positionToWorld(Vector(-x / s.x, 0, -z / s.z))
    pos.y = y
    return pos
end

-- The spawn area's left edge (x) and top edge (z), spawner-relative: right of the console's
-- widest part, level with the hub's far edge.
local function areaOrigin()
    local hb = hubBounds()
    local hw = hb.x / 2
    local right = math.max(hw + CON_GAP + STATUS_W, -hw + ICON + CON_GAP + PANEL_W)
    return right + AREA_GAP, hb.z / 2
end

-- Layout (x, z) -> world: x from the area's left edge to the right, z from its top edge toward
-- the player.
local function layoutToWorld(x, z, y)
    local x0, top = areaOrigin()
    return toWorld(x0 + x, top - z, y)
end

local function platformTop()
    return tableY() + PLATFORM_HEIGHT
end

local function unitKey(f, u) return f .. "/" .. u end

-- Downloads a text file and calls done(text), or done(nil, reason) on any failure.
local function fetch(url, done)
    WebRequest.get(url, function(req)
        if req.is_error or (req.response_code and req.response_code >= 400) or not req.text then
            done(nil, tostring(req.error or req.response_code))
        else
            done(req.text)
        end
    end)
end

-- TTS only calls onSave when the game is saved. Writing the state right away means a script
-- reload (e.g. pasting a new version) keeps the token and still recognises its own models.
local function saveState()
    self.script_state = onSave()
end

-- All objects carrying the spawn tag. getAllObjects + hasTag instead of getObjectsWithTag,
-- which can throw while the tag has never been used in this save.
local function spawnedObjects()
    local list = {}
    for _, obj in ipairs(getAllObjects()) do
        if obj.hasTag(SPAWN_TAG) then list[#list + 1] = obj end
    end
    return list
end

local MERC = "mercenaries"

local function contains(list, x)
    for _, v in ipairs(type(list) == "table" and list or {}) do
        if v == x then return true end
    end
    return false
end

-- An entry's s lists the subfactions its model was made for; empty (or "_", where export
-- merged a vanilla copy with themed ones) = the faction's vanilla look.
local function isVanilla(entry)
    local s = type(entry.s) == "table" and entry.s or {}
    return #s == 0 or contains(s, "_")
end

-- Subfaction filter (sel.sub): nil = all models, "_" = vanilla models, a subfaction id =
-- models made for it, or the vanilla ones where a unit has none of its own (subfactions often
-- just use vanilla models). Returns the count and whether it fell back to vanilla.
local function unitCount(unit)
    if not sel.sub then return unit.count, false end
    if sel.sub == "_" then return unit.any or 0, false end
    local n = (unit.subs or {})[sel.sub] or 0
    if n > 0 then return n, false end
    return unit.any or 0, true
end

local function filterEntries(entries)
    if not sel.sub then return entries end
    local themed, vanilla = {}, {}
    for _, e in ipairs(entries) do
        if sel.sub ~= "_" and contains(e.s, sel.sub) then themed[#themed + 1] = e end
        if isVanilla(e) then vanilla[#vanilla + 1] = e end
    end
    return (#themed > 0) and themed or vanilla
end

-- ============ STATUS / CONSOLE ============
local render

local function setStatus(text)
    status = text
    render()
end

-- The images the console uses, by name (setCustomAssets fails on a nil URL).
local function loadAssets()
    local assets = {}
    for name, url in pairs(ART) do assets[#assets + 1] = {name = "a_" .. name, url = url} end
    for id, url in pairs(ICONS) do assets[#assets + 1] = {name = "f_" .. id, url = url} end
    for _, l in pairs(labels) do assets[#assets + 1] = {name = "p_" .. l, url = ART_BASE .. l .. ".png"} end
    self.UI.setCustomAssets(assets)
end

-- Warband import box (in the list column while importing): players paste Trench Companion's
-- TTS export as it is (about 20,000 characters; TTS 2.0 takes 60,000, TTS 14 cut at ~16,000).
-- The box is single-line (only draws the visible part) and read once in onEndEdit; the text
-- lives in importText because re-rendering empties the box.
-- No characterLimit="0" on it: the docs say 0 = no limit, but TTS 2.0 then accepts no text at all.
-- Returns the panel's content and its height in UI units.
local function importBox()
    local x, height = {}, 24   -- 24 = top + bottom padding
    local function row(h, el)
        height = height + h + 6   -- 6 = layout spacing
        x[#x + 1] = el
    end
    row(44, '<Text preferredHeight="44" fontSize="17" alignment="MiddleLeft">1. In Trench Companion: Export Warband, '
        .. 'style "TTS JSON", Copy to Clipboard.</Text>')
    row(22, '<Text preferredHeight="22" fontSize="17" alignment="MiddleLeft">2. Click the box and paste it (Ctrl+V):</Text>')
    row(40, '<InputField id="importBox" preferredHeight="40" fontSize="17" lineType="SingleLine" '
        .. 'onEndEdit="ui_importText"></InputField>')
    row(44, '<HorizontalLayout preferredHeight="44" spacing="6">'
        .. '<Button onClick="ui_importGo" colors="' .. COL_ON .. '" fontSize="19">Spawn warband</Button>'
        .. '<Button onClick="ui_importCancel" colors="' .. COL_ROW .. '" fontSize="19">Cancel</Button></HorizontalLayout>')
    return '<VerticalLayout padding="12 12 12 12" spacing="6" childForceExpandHeight="false">'
        .. table.concat(x) .. '</VerticalLayout>', height
end

-- The console as one XML panel. Coordinates are world inches relative to the hub's centre,
-- x to the player's right and y away from them (UI y = away: the root is turned "0 0 180" to
-- read from the player's side); the root panel's scale undoes the hub's, so 100 UI units = 1".
-- Clicks go to ui_click with the element's id as the action ("faction:<id>", "unit:<f>/<u>"...).
local function buildXml()
    local hb, sc = hubBounds(), self.getScale()
    local hw, hd = hb.x / 2, hb.z / 2
    local out = {}
    local function n(v) return string.format("%.1f", v * 100) end
    local function put(tag, x, y, w, h, attrs, inner)
        out[#out + 1] = '<' .. tag .. ' position="' .. n(x) .. ' ' .. n(y) .. ' 0" width="' .. n(w) .. '" height="' .. n(h)
            .. '" ' .. (attrs or '') .. '>' .. (inner or '') .. '</' .. tag .. '>'
    end
    local function text(x, y, w, h, str, attrs) put("Text", x, y, w, h, attrs, xmlEscape(str)) end
    -- A clickable row: name on the left, an optional count on the right.
    local function row(x, y, w, h, id, colors, name, count)
        local inner = '<Text width="' .. n(w - 0.24) .. '" height="' .. n(h) .. '" alignment="MiddleLeft">' .. xmlEscape(name) .. '</Text>'
        if count then
            inner = inner .. '<Text width="' .. n(w - 0.24) .. '" height="' .. n(h) .. '" alignment="MiddleRight">' .. count .. '</Text>'
        end
        put("Button", x, y, w, h, 'id="' .. xmlEscape(id) .. '" onClick="ui_click" colors="' .. colors .. '"', inner)
    end

    -- Status beside the hub.
    local sx = hw + CON_GAP + STATUS_W / 2
    put("Panel", sx, 0, STATUS_W, 2 * hd, 'color="' .. COL_BOX .. '"',
        '<Text width="' .. n(STATUS_W - 0.3) .. '" height="' .. n(2 * hd - 0.3) .. '" alignment="UpperLeft" fontSize="26">'
        .. xmlEscape(status) .. '</Text>')

    if not index then
        -- The catalog didn't load (no connection?): a way to try again.
        row(-hb.x / 2 + LIST_W / 2, -hd - CON_GAP - ROW_H / 2, LIST_W, ROW_H, "reload", COL_ROW, "Reload catalog")
    else
        -- Action icons below the hub, with their names under them.
        local ay = -hd - CON_GAP - ACTION / 2
        local actions = {{"import", "Import"}, {"extend", "Extend UI"}, {"settings", "Settings"}, {"clear", "Clear all"}}
        for i, a in ipairs(actions) do
            local x = -hw + ACTION / 2 + (i - 1) * (ACTION + 0.25)
            put("Button", x, ay, ACTION, ACTION, 'id="' .. a[1] .. '" onClick="ui_click" image="a_' .. a[1] .. '" colors="' .. COL_ICON .. '"')
            text(x, ay - ACTION / 2 - 0.15, ACTION + 0.25, 0.28, a[2], 'fontSize="20" alignment="MiddleCenter"'
                .. ((listMode == a[1] or (a[1] == "extend" and extendOn)) and ' color="#E0B050"' or ''))
        end

        -- Faction icons in a column.
        local top = ay - ACTION / 2 - 0.3 - CON_GAP
        for i, f in ipairs(menuFactions) do
            local open = sel.f == nil or sel.f == f.id
            put("Button", -hw + ICON / 2, top - ICON / 2 - (i - 1) * (ICON + 0.15), ICON, ICON,
                'id="faction:' .. f.id .. '" onClick="ui_click" image="f_' .. (ICONS[f.id] and f.id or "default")
                .. '" colors="' .. (open and COL_ICON or COL_DIM) .. '"')
        end

        -- The list column next to them.
        local lx = -hw + ICON + CON_GAP
        local cx, y = lx + LIST_W / 2, top
        local fe = factionById[sel.f]
        if listMode == "import" then
            local inner, h = importBox()
            text(cx, y - 0.22, LIST_W, 0.44, "Import warband", 'fontSize="30" fontStyle="Bold" alignment="MiddleLeft"')
            y = y - 0.5
            put("Panel", cx, y - h / 200, LIST_W, h / 100, 'color="' .. COL_BOX .. '"', inner)
        elseif listMode == "settings" then
            text(cx, y - 0.22, LIST_W, 0.44, "Settings", 'fontSize="30" fontStyle="Bold" alignment="MiddleLeft"')
            y = y - 0.5
            row(cx, y - ROW_H / 2, LIST_W, ROW_H, "scripts", COL_ROW, scriptsOn and "Model scripts: on" or "Model scripts: off")
            y = y - ROW_H - 0.06
            for _, f in ipairs(index.factions) do
                if f.importOnly then
                    row(cx, y - ROW_H / 2, LIST_W, ROW_H, "homebrew:" .. f.id, COL_ROW,
                        f.name .. (homebrewOn[f.id] and ": on" or ": off"))
                    y = y - ROW_H - 0.06
                end
            end
            row(cx, y - ROW_H / 2, LIST_W, ROW_H, "reload", COL_ROW, "Reload catalog")
        elseif not fe then
            text(cx, y - 0.4, LIST_W, 0.8, "Pick a faction on the left.", 'fontSize="26" alignment="UpperLeft"')
        else
            local tint = TINTS[fe.id] or TINTS["default"]
            -- A plate, top left corner at (x, y): on = printed in full (chosen / on the table).
            local function plate(style, name, x, y, w, h, id, on, dim)
                local img, c = labels[style .. (on and "_on" or "") .. ":" .. name], tint[dim and 2 or 1]
                if img then
                    put("Button", x + w / 2, y - h / 2, w, h, 'id="' .. xmlEscape(id) .. '" onClick="ui_click" image="p_' .. img
                        .. '" colors="' .. c .. '|#FFFFFF|#B0B0B0|' .. c .. '"')
                else
                    row(x + w / 2, y - h / 2, w, h, id, on and COL_ON or COL_ROW, name)
                end
            end

            -- Subfactions (Mercenaries have none: only units then).
            local ux = lx
            if #(fe.subfactions or {}) > 0 then
                ux = lx + SUB_W + 0.15
                local sy = top
                local function subPlate(id, name)
                    plate("sub", name, lx, sy, SUB_W, SUB_H, "sub:" .. id, id == (sel.sub or ""))
                    sy = sy - SUB_H - SUB_GAP
                end
                subPlate("", "All models")
                subPlate("_", "Vanilla")
                for _, sf in ipairs(fe.subfactions) do subPlate(sf.id, sf.name) end
            end

            -- Units with their model counts for the chosen subfaction; dimmed = none made for it,
            -- the vanilla ones are used. Units without models are left out.
            for _, u in ipairs(fe.units) do
                local count, fallback = unitCount(u)
                if count > 0 then
                    local key = unitKey(fe.id, u.id)
                    local on = blocks[key] ~= nil
                    local dim = fallback and not on
                    plate("unit", u.name, ux, y, UNIT_W, UNIT_H, "unit:" .. key, on, dim)
                    local img, nx, ny = labels["num:" .. count], ux + UNIT_W - NUM_W / 2 - 0.04, y - UNIT_H / 2
                    if img then
                        put("Image", nx, ny, NUM_W, UNIT_H, 'raycastTarget="false" image="p_' .. img .. '" color="'
                            .. (on and "#000000" or tint[dim and 2 or 1]) .. '"')
                    else
                        text(nx, ny, NUM_W, UNIT_H, count, 'raycastTarget="false" alignment="MiddleCenter"')
                    end
                    y = y - UNIT_H - UNIT_GAP
                end
            end
            if y < top then plate("all", "Spawn all units", ux, y - 0.1, UNIT_W, UNIT_H, "all") end
        end
    end

    -- Extend UI area above the spawn area. Its fill, frame and texts don't take clicks
    -- (raycastTarget false), so models standing on it can still be picked up.
    if index and extendOn then
        local ax, top = areaOrigin()
        local y0 = top + EXT_GAP                -- edge toward the player
        local cx, cy = ax + EXT_W / 2, y0 + EXT_D / 2
        local deco = 'raycastTarget="false" color="' .. COL_EXT .. '"'
        put("Panel", cx, cy, EXT_W, EXT_D, 'raycastTarget="false" color="#E0B05018"')
        put("Panel", cx, y0, EXT_W, 0.06, deco)
        put("Panel", cx, y0 + EXT_D, EXT_W, 0.06, deco)
        put("Panel", ax, cy, 0.06, EXT_D, deco)
        put("Panel", ax + EXT_W, cy, 0.06, EXT_D, deco)
        text(cx, y0 + EXT_D - 0.4, EXT_W - 0.5, 0.5, "Extend UI: put your models in here",
            'raycastTarget="false" fontSize="34" fontStyle="Bold" alignment="MiddleLeft"')
        text(cx, y0 + EXT_D - 0.9, EXT_W - 0.5, 0.4, "Apply script removes all their scripts and gives them the TC "
            .. "model script (activation, dice, tokens, range rings) with this faction's icon:",
            'raycastTarget="false" fontSize="22" alignment="MiddleLeft"')
        for i, f in ipairs(menuFactions) do
            put("Button", ax + 0.65 + (i - 1) * 0.95, y0 + EXT_D - 1.6, 0.8, 0.8,
                'id="extendf:' .. f.id .. '" onClick="ui_click" image="f_' .. (ICONS[f.id] and f.id or "default")
                .. '" colors="' .. (extendF == f.id and COL_ICON or COL_DIM) .. '"')
        end
        local by = y0 + EXT_D - 2.45
        row(ax + 0.25 + 1.7, by, 3.4, ROW_H, "extendapply", COL_ALL, "Apply script")
        row(ax + 0.25 + 3.4 + 0.2 + 1.7, by, 3.4, ROW_H, "extendremove", COL_ROW, "Remove all scripts")
    end

    return '<Defaults><Text color="' .. COL_TEXT .. '" fontSize="24"/><Button textColor="' .. COL_TEXT .. '" fontSize="24"/></Defaults>'
        .. '<Panel position="0 0 ' .. uiHeight() .. '" rotation="0 0 180" width="0" height="0" scale="'
        .. 1 / sc.x .. ' ' .. 1 / sc.z .. ' 1">' .. table.concat(out) .. '</Panel>'
end

-- Coalesce several render() calls in one frame.
function render()
    if renderPending then return end
    renderPending = true
    Wait.frames(function()
        renderPending = false
        self.UI.setXml(buildXml())
    end, 1)
end

-- ============ SPAWN QUEUE ============
-- One queue for spawning and destroying, processed BATCH_SIZE per frame, so a whole faction
-- (hundreds of models) doesn't freeze the game on one frame.
local queue, queueRunning, queueDone = {}, false, nil

-- A job may return a number of frames to wait before the next job (e.g. to let a platform
-- finish spawning before models are dropped onto it).
local function runQueue()
    local pause = 1
    for _ = 1, BATCH_SIZE do
        -- MoonSharp's table.remove throws on an empty table (standard Lua returns nil).
        if #queue == 0 then break end
        local job = table.remove(queue, 1)
        -- One failing job must not stop the queue, or `busy` would stay set forever.
        local ok, result = pcall(job)
        if not ok then print("[TC Spawner] " .. tostring(result)) end
        if ok and type(result) == "number" then
            pause = result
            break
        end
    end
    if #queue > 0 then
        Wait.frames(runQueue, pause)
    else
        queueRunning = false
        local done = queueDone
        queueDone = nil
        if done then done() end
    end
end

-- Runs all queued jobs, then calls done.
local function flushQueue(done)
    queueDone = done
    if queueRunning then return end
    queueRunning = true
    Wait.frames(runQueue, 1)
end

local function spawnLabel(text, pos, memo, fontSize, color)
    local yaw = self.getRotation().y
    spawnObject({
        type     = "3DText",
        position = pos,
        rotation = {LABEL_PITCH, yaw + LABEL_YAW, 0},
        callback_function = function(obj)
            obj.TextTool.setValue(text)
            obj.TextTool.setFontSize(fontSize or LABEL_FONT)
            if color then obj.TextTool.setFontColor(color) end
            obj.memo = memo
            obj.addTag(SPAWN_TAG)
        end,
    })
end

-- Spawns one catalog entry (see parseUnit): its object data stays text and is handed to TTS
-- with spawnObjectJSON (native, fast); name, description, memo, tags (with the spawn tag) and
-- the model script with its starting state are added to that text as extra fields. The unit
-- file keeps them out of the data, so no field appears twice. state: {f = faction for the
-- activation icon, u = unit id for swapping, member = true for warband members}. name / desc:
-- replacements (warband import), else the entry's own.
local function spawnModel(e, pos, memo, state, name, desc)
    local tags = {}
    for _, t in ipairs(type(e.t) == "table" and e.t or {}) do tags[#tags + 1] = t end
    tags[#tags + 1] = SPAWN_TAG
    local extra = {
        ',"Nickname":', JSON.encode(name or e.n or ""), ',"Description":', JSON.encode(desc or e.desc or ""),
        ',"Memo":', JSON.encode(memo), ',"Tags":', JSON.encode(tags),
    }
    if scriptsOn and modelScriptJson then
        extra[#extra + 1] = ',"LuaScript":' .. modelScriptJson .. ',"LuaScriptState":' .. JSON.encode(JSON.encode(state or {}))
    end
    -- e.json is one JSON object: the fields go in before its closing brace.
    spawnObjectJSON({json = string.sub(e.json, 1, -2) .. table.concat(extra) .. "}", position = pos,
                     rotation = {e.rx or 0, self.getRotation().y, e.rz or 0}})
end

-- A plain locked block, spawned locked from the start so it never falls. Its native size
-- isn't known up front, so it is scaled to the wanted size once it exists.
local function spawnPlatform(pos, width, depth, memo)
    local c = PLATFORM_COLOR
    spawnObjectData({
        data = {
            Name         = "BlockSquare",
            Nickname     = "TC spawn platform",
            Transform    = {posX = pos.x, posY = pos.y, posZ = pos.z, rotX = 0, rotY = self.getRotation().y,
                            rotZ = 0, scaleX = 1, scaleY = 1, scaleZ = 1},
            ColorDiffuse = {r = c[1], g = c[2], b = c[3]},
            Locked       = true,
            Tooltip      = false,
            Grid         = false,
            Snap         = false,
            Tags         = {SPAWN_TAG},
            Memo         = memo,
        },
        callback_function = function(obj)
            local size, scale = obj.getBoundsNormalized().size, obj.getScale()
            obj.setScale({scale.x * width / size.x, scale.y * PLATFORM_THICKNESS / size.y, scale.z * depth / size.z})
        end,
    })
end

-- Nearest free spot for a w x d block: the smallest z, then the leftmost x, at which it overlaps
-- no other block (bottom-left packing). Candidates are the area's edge and the edges of the
-- blocks already there. x is the block's left edge, from 0 (the area's left edge); z its top
-- edge. A block wider than the area gets a row of its own.
local function findSpot(w, d)
    local left = 0
    local xs, zs = {left}, {0}
    for _, b in pairs(blocks) do
        xs[#xs + 1] = b.x + b.w + BLOCK_GAP
        zs[#zs + 1] = b.z + b.d + BLOCK_GAP
    end
    table.sort(xs)
    table.sort(zs)
    local function free(x, z)
        for _, b in pairs(blocks) do
            if x < b.x + b.w + BLOCK_GAP and b.x < x + w + BLOCK_GAP
                and z < b.z + b.d + BLOCK_GAP and b.z < z + d + BLOCK_GAP then return false end
        end
        return true
    end
    for _, z in ipairs(zs) do
        for _, x in ipairs(xs) do
            if (x + w <= left + AREA_WIDTH or x == left) and free(x, z) then return x, z end
        end
    end
    return left, zs[#zs]   -- not reached: the last z is behind every block
end

-- Lays out one block on its own platform: a label, then rows of models wrapped at
-- MAX_ROW_WIDTH, each row as deep as its deepest model. items = {e = catalog entry, state=,
-- name=, desc=, group=} (see spawnModel); the footprint (e.w / e.d) comes from the intake
-- because bounds aren't known before the models load. Items with a group (a theme heading,
-- see groupByTheme) start new rows under that heading whenever the group changes.
-- note: an optional small line in front of the label (warbands: how to swap models).
local function queueBlock(key, label, items, note)
    local memo = token .. "|" .. key
    local noteDepth = note and NOTE_DEPTH or 0

    -- First the block's own layout, relative to its centre line (x) and its edge facing the
    -- player (z, growing away from them): the note and label there, the rows behind them.
    local z = PLATFORM_MARGIN + noteDepth + LABEL_DEPTH
    local placed = {}   -- {item, x, z}

    local x, rowDepth, row, widest = 0, 0, {}, 0   -- x = width used so far in this row
    local function flushRow()
        local rowWidth = x - MODEL_PAD
        if rowWidth > widest then widest = rowWidth end
        for _, item in ipairs(row) do
            placed[#placed + 1] = {item = item.item, x = item.x - rowWidth / 2, z = z + rowDepth / 2}
        end
        z = z + rowDepth + ROW_GAP
        x, rowDepth, row = 0, 0, {}
    end

    local headings, group, headingWidth = {}, nil, 0   -- {text, z}
    for _, item in ipairs(items) do
        local w, d = item.e.w or 1.5, item.e.d or 1.5
        if item.group ~= group then
            if #row > 0 then flushRow() end
            group = item.group
            if group then
                -- Nearer its own rows than the ones in front: tall models in front would hide it.
                headings[#headings + 1] = {text = group, z = z + GROUP_DEPTH * 0.6}
                z = z + GROUP_DEPTH
                headingWidth = math.max(headingWidth, #group * GROUP_CHAR)
            end
        end
        if #row > 0 and x + w > MAX_ROW_WIDTH then flushRow() end
        row[#row + 1] = {item = item, x = x + w / 2}
        x = x + w + MODEL_PAD
        if d > rowDepth then rowDepth = d end
    end
    if #row > 0 then flushRow() end

    -- The platform covers the label and the widest row. Then the block gets its place.
    local depth = z - ROW_GAP + PLATFORM_MARGIN
    local width = math.max(widest, #label * LABEL_CHAR, note and #note * NOTE_CHAR or 0, headingWidth) + 2 * PLATFORM_MARGIN
    local bx, bz = findSpot(width, depth)
    blocks[key] = {x = bx, z = bz, w = width, d = depth}
    local cx, top = bx + width / 2, platformTop()

    -- Layout z grows toward the player, so the block's player edge is at bz + depth.
    local front = bz + depth
    local platformPos = layoutToWorld(cx, bz + depth / 2, top - PLATFORM_THICKNESS / 2)
    queue[#queue + 1] = function()
        spawnPlatform(platformPos, width, depth, memo)
        return 5   -- let the platform exist and be scaled before models drop onto it
    end
    local labelPos = layoutToWorld(cx, front - PLATFORM_MARGIN - noteDepth - LABEL_DEPTH / 2, top + 0.05)
    queue[#queue + 1] = function() spawnLabel(label, labelPos, memo) end
    if note then
        local notePos = layoutToWorld(cx, front - PLATFORM_MARGIN - noteDepth / 2, top + 0.05)
        queue[#queue + 1] = function() spawnLabel(note, notePos, memo, NOTE_FONT) end
    end
    for _, h in ipairs(headings) do
        local pos = layoutToWorld(cx, front - h.z, top + 0.05)
        queue[#queue + 1] = function() spawnLabel(h.text, pos, memo, GROUP_FONT, GROUP_COLOR) end
    end
    for _, p in ipairs(placed) do
        local it = p.item
        local pos = layoutToWorld(cx + p.x, front - p.z, top + SPAWN_HEIGHT)
        queue[#queue + 1] = function() spawnModel(it.e, pos, memo, it.state, it.name, it.desc) end
    end

    saveState()
end

-- Sorts a unit's entries by theme for "All models": Vanilla first, then the open faction's
-- subfactions in menu order, then other factions' (themes on mercenaries). A model made for
-- several goes under the first of them. Returns the sorted entries and each one's heading
-- ("Knights of Avarice (4)"), or no headings when all share one theme (nothing to tell apart).
local function groupByTheme(entries)
    local order, names = {"_"}, {_ = "Vanilla"}
    local open = factionById[sel.f]
    local function add(fe)
        for _, sf in ipairs(fe and fe.subfactions or {}) do
            if not names[sf.id] then order[#order + 1], names[sf.id] = sf.id, sf.name end
        end
    end
    add(open)
    for _, fe in ipairs(index.factions) do add(fe) end
    local rank = {}
    for i, id in ipairs(order) do rank[id] = i end

    local keyed, counts, distinct = {}, {}, 0
    for i, e in ipairs(entries) do
        local key = "_"
        if not isVanilla(e) then
            for _, s in ipairs(e.s) do
                if rank[s] and (key == "_" or rank[s] < rank[key]) then key = s end
            end
        end
        keyed[#keyed + 1] = {e = e, key = key, i = i}
        if not counts[key] then distinct = distinct + 1 end
        counts[key] = (counts[key] or 0) + 1
    end
    if distinct < 2 then return entries, {} end
    -- table.sort isn't stable: the original position breaks ties.
    table.sort(keyed, function(a, b)
        if a.key ~= b.key then return rank[a.key] < rank[b.key] end
        return a.i < b.i
    end)
    local sorted, groups = {}, {}
    for _, k in ipairs(keyed) do
        sorted[#sorted + 1] = k.e
        groups[#groups + 1] = names[k.key] .. " (" .. counts[k.key] .. ")"
    end
    return sorted, groups
end

local function queueUnit(f, unit, entries)
    local items, groups = {}, {}
    if not sel.sub then entries, groups = groupByTheme(entries) end
    for i, e in ipairs(entries) do
        items[#items + 1] = {e = e, state = {f = f, u = unit.id}, group = groups[i]}
    end
    queueBlock(unitKey(f, unit.id), unit.name .. " (" .. #entries .. ")", items)
end

-- A unit file has one model per line: its info as JSON, a tab, its object data as JSON (see
-- dump_unit in tools/export.py). Only the small info part is decoded; the data stays text for
-- spawnObjectJSON. Decoding whole unit files with JSON.decode froze TTS for up to 17 s (MoonSharp
-- gets very slow on big nested JSON); splitting into lines takes a few milliseconds.
local function parseUnit(text)
    local entries, p = {}, 1
    while p <= #text do
        local nl = string.find(text, "\n", p, true) or (#text + 1)
        local tab = string.find(text, "\t", p, true)
        if tab and tab < nl then
            local ok, e = pcall(JSON.decode, string.sub(text, p, tab - 1))
            local json = string.sub(text, tab + 1, nl - 1)
            if string.sub(json, -1) == "\r" then json = string.sub(json, 1, -2) end
            if ok and type(e) == "table" then
                e.json = json
                entries[#entries + 1] = e
            end
        end
        p = nl + 1
    end
    return entries
end

-- Fetches a unit file (cached per catalog version) and passes its entries to callback, or nil
-- on error.
local function fetchUnit(unit, callback)
    if unitCache[unit.file] then callback(unitCache[unit.file]) return end
    fetch(RAW_BASE .. "catalog/" .. unit.file .. "?v=" .. index.version, function(text, err)
        if not text then
            setStatus("Could not load " .. unit.name .. ": " .. err)
            callback(nil)
            return
        end
        local entries = parseUnit(text)
        if #entries == 0 then
            setStatus("Could not read " .. unit.name .. ".")
            callback(nil)
            return
        end
        unitCache[unit.file] = entries
        callback(entries)
    end)
end

-- Spawns the given units ({f =, unit =}) one after another, then calls done.
local function spawnUnits(units, done)
    local i, total = 0, 0
    local function nextUnit()
        i = i + 1
        local job = units[i]
        if not job then
            flushQueue(function() done(total) end)
            return
        end
        local unit = job.unit
        setStatus("Loading " .. unit.name .. "...")
        fetchUnit(unit, function(entries)
            if entries then
                local list = filterEntries(entries)
                if #list > 0 then
                    queueUnit(job.f, unit, list)
                    total = total + #list
                    render()
                end
            end
            -- Start spawning this unit while the next one downloads.
            flushQueue(nil)
            nextUnit()
        end)
    end
    nextUnit()
end

-- ============ WARBAND IMPORT ============
-- Trench Companion's TTS export: warband-name and models[], each with model-id (e.g.
-- md_lieutenant_eire = base "lieutenant", variant "eire"), name, stats and rule lists.

local function normName(s) return (string.gsub(string.lower(s), "[^a-z0-9]", "")) end

-- model-id -> {f=, unit=}. Full ids from a unit's `companion` list win, then companion bases,
-- then the unit name with spaces and punctuation removed. Built from the catalog index, so
-- only units that have models can match.
local importFull, importBase = {}, {}
local function buildImportIndex()
    importFull, importBase = {}, {}
    for _, f in ipairs(index.factions) do
        for _, u in ipairs(f.units) do
            local hit = {f = f.id, unit = u}
            for _, c in ipairs(u.companion or {}) do
                if string.sub(c, 1, 3) == "md_" then importFull[c] = importFull[c] or hit
                else importBase[c] = importBase[c] or hit end
            end
            local n = normName(u.name)
            importBase[n] = importBase[n] or hit
        end
    end
end

local function matchModel(modelId)
    if importFull[modelId] then return importFull[modelId] end
    local base = string.sub(modelId, 4)                  -- strip "md_"
    local cut = string.find(base, "_", 1, true)
    if cut then base = string.sub(base, 1, cut - 1) end
    return importBase[base]
end

local function joinField(list, field)
    local out = {}
    for _, e in ipairs(list or {}) do out[#out + 1] = tostring(e[field]) end
    return table.concat(out, ", ")
end

-- Equipment details (range, keywords) by item name, from config/equipment.json. The export
-- only has names and types; this table was read from Trench Companion's battlekit pages.
local equipment = nil

-- How each equipment type is shown: symbol, colour, whether its range is listed, and the
-- order of the groups. Matches the stat blocks Niklas uses on his models.
local EQUIP_STYLE = {
    ["melee weapon"]  = {order = 1, symbol = "✞", color = "fa8231", range = true},
    ["ranged weapon"] = {order = 2, symbol = "⊕", color = "C966E5", range = true},
    ["equipment"]     = {order = 3, symbol = "✜", color = "f7b731"},
    ["shield"]        = {order = 4, symbol = "☩", color = "fa8231"},
    ["armour"]        = {order = 5, symbol = "☩", color = "b2b7be"},
    ["grenade"]       = {order = 6, symbol = "✢", color = "fa8231"},
    ["special"]       = {order = 7, symbol = "✜", color = "fa8231"},
}

local function upperList(list)
    local out = {}
    for _, k in ipairs(list or {}) do out[#out + 1] = string.upper(k) end
    return table.concat(out, ", ")
end

-- Nickname: the player's name, the model type, the stat line and the keywords.
local function nameBlock(m)
    return "[b]☩☩ " .. tostring(m.name or m["model-name"]) .. " ☩☩[/b]\n"
        .. "(" .. tostring(m["model-name"]) .. ")\n"
        .. "[b][89E1E3]" .. tostring(m["stat-move"] or "-") .. "[-][/b] | [b][fa8231]Mel. " .. tostring(m["stat-melee"] or "-")
        .. "D[-][/b] | [b][C966E5]Ran. " .. tostring(m["stat-ranged"] or "-") .. "D[-][/b] | [b][b2b7be]Arm. "
        .. tostring(m["stat-armour"] or "-") .. "[-][/b]\n"
        .. joinField(m.keywords, "keyword-name")
end

-- Description: equipment grouped by type (with range and keywords from the equipment table),
-- then abilities and upgrades, then advancements and injuries.
local function describe(m)
    local items = {}
    for i, e in ipairs(m.equipment or {}) do
        local style = EQUIP_STYLE[e["equipment-type"]] or EQUIP_STYLE["equipment"]
        items[#items + 1] = {e = e, style = style, i = i}
    end
    table.sort(items, function(a, b)
        if a.style.order ~= b.style.order then return a.style.order < b.style.order end
        return a.i < b.i
    end)
    local lines = {}
    for _, it in ipairs(items) do
        local name = tostring(it.e["equipment-name"])
        lines[#lines + 1] = "[b][" .. it.style.color .. "]" .. it.style.symbol .. " " .. name .. "[-][/b]"
        local info = equipment and equipment[name]
        if info then
            local detail = {}
            if it.style.range and info.r then detail[#detail + 1] = info.r end
            if info.k then detail[#detail + 1] = upperList(info.k) end
            if #detail > 0 then lines[#lines + 1] = table.concat(detail, " | ") end
        end
    end
    -- A group of lists separated from what comes before by one blank line.
    -- parts = {{list, field, colour, symbol}, ...}
    local function group(parts)
        local first = true
        for _, p in ipairs(parts) do
            for _, x in ipairs(p[1] or {}) do
                if first and #lines > 0 then lines[#lines + 1] = "" end
                first = false
                lines[#lines + 1] = "[b][" .. p[3] .. "]" .. p[4] .. " " .. tostring(x[p[2]]) .. "[-][/b]"
            end
        end
    end
    group({{m.abilities, "ability-name", "0fb9b1", "✧"}, {m.upgrades, "upgrade-name", "618DF4", "✹"}})
    group({{m.advancements, "advancement-name", "20bf6b", "△"}})
    group({{m.injuries, "injury-name", "eb3b5a", "✖"}})
    return table.concat(lines, "\n")
end

-- Which catalog models a warband member may get: the first non-empty of
--   1. models picked for imports of the chosen subfaction (i contains it),
--   2. models made for that subfaction (s contains it),
--   3. models picked for vanilla imports (i contains a vanilla key),
--   4. vanilla models,  5. any model of the unit.
-- theme = the chosen subfaction or nil. vanillaKeys: {"_"} for a faction's own units; for
-- hired mercenaries the warband's faction id first (its maintainer pick), then "_".
local function importPicks(all, theme, vanillaKeys)
    local function where(test)
        local out = {}
        for _, e in ipairs(all) do
            if test(e) then out[#out + 1] = e end
        end
        return out
    end
    local steps = {}
    if theme then
        steps[#steps + 1] = function(e) return contains(e.i, theme) end
        steps[#steps + 1] = function(e) return contains(e.s, theme) end
    end
    for _, k in ipairs(vanillaKeys) do
        steps[#steps + 1] = function(e) return contains(e.i, k) end
    end
    steps[#steps + 1] = isVanilla
    for _, test in ipairs(steps) do
        local list = where(test)
        if #list > 0 then return list end
    end
    return all
end

-- Stand-in for a member the catalog has no model for (homebrew, new units): a 32 mm base with a
-- question mark. It is a warband member like the others, so any model dropped on it replaces it.
local STANDIN_SIZE = 32 / 25.4
local function standIn()
    local art = labels["base:?"]
    local scale = STANDIN_SIZE / 2   -- a round Custom_Tile is 2" wide at scale 1
    return {w = STANDIN_SIZE, d = STANDIN_SIZE, json = JSON.encode({
        Name = "Custom_Tile", Transform = {posX = 0, posY = 0, posZ = 0, rotX = 0, rotY = 0, rotZ = 0, scaleX = scale, scaleY = 1, scaleZ = scale},
        ColorDiffuse = {r = 0.25, g = 0.23, b = 0.2}, Locked = false, Grid = false, Snap = false, Autoraise = true, Sticky = true, Tooltip = true,
        CustomImage = {ImageURL = art and (ART_BASE .. art .. ".png") or ICONS["default"], ImageSecondaryURL = "", ImageScalar = 1, WidthScale = 0,
                       CustomTile = {Type = 2, Thickness = 0.15, Stackable = false, Stretch = true}},
    })}
end

-- Spawns a whole warband on one platform labelled with its name. Each warband member gets a
-- catalog model of its unit (found by its Trench Companion model id, whatever faction is open
-- in the console); copies of the same unit get different models where the catalog has several.
-- The export doesn't name the warband's subfaction, so models come from the vanilla picks.
-- Mercenaries get the warband's faction (the most common one) for their activation icon.
-- Nobody is left out: a member without a catalog model gets a stand-in base (standIn).
local function importWarband(warband, done)
    local members, missing, order = {}, {}, {}   -- missing: name -> number of stand-ins
    local function noteMissing(m)
        local name = tostring(m["model-name"] or m["model-id"])
        if not missing[name] then order[#order + 1] = name end
        missing[name] = (missing[name] or 0) + 1
    end
    local factionVotes = {}
    for _, m in ipairs(warband.models or {}) do
        local hit = type(m["model-id"]) == "string" and matchModel(m["model-id"]) or nil
        members[#members + 1] = {m = m, hit = hit}
        if hit and hit.f ~= MERC then factionVotes[hit.f] = (factionVotes[hit.f] or 0) + 1 end
    end
    local warbandFaction, best = nil, 0
    for f, n in pairs(factionVotes) do
        if n > best then warbandFaction, best = f, n end
    end

    -- Download each needed unit file once, then build the block.
    local units, seen = {}, {}
    for _, mb in ipairs(members) do
        local key = mb.hit and unitKey(mb.hit.f, mb.hit.unit.id)
        if key and not seen[key] then
            seen[key] = true
            units[#units + 1] = mb.hit
        end
    end
    local entriesByKey, i = {}, 0
    local function finish()
        local items, used = {}, {}
        for _, mb in ipairs(members) do
            local e, uid = nil, nil
            if mb.hit then
                local key = unitKey(mb.hit.f, mb.hit.unit.id)
                local merc = mb.hit.f == MERC and warbandFaction ~= nil
                local list = importPicks(entriesByKey[key] or {}, nil, merc and {warbandFaction, "_"} or {"_"})
                if #list > 0 then
                    used[key] = (used[key] or 0) + 1
                    e, uid = list[(used[key] - 1) % #list + 1], mb.hit.unit.id
                end
            end
            if not e then noteMissing(mb.m) end
            items[#items + 1] = {e = e or standIn(), name = nameBlock(mb.m), desc = describe(mb.m),
                                 state = {f = warbandFaction, u = uid, member = true}}
        end
        if #items > 0 then
            local name = tostring(warband["warband-name"] or "Warband")
            queueBlock("warband/" .. tostring(warband["warband-id"] or name), name, items,
                "To swap a model: drop any other model on it (while it stands here)")
        end
        flushQueue(function() done(#items, order, missing) end)
    end
    local function nextUnit()
        i = i + 1
        local hit = units[i]
        if not hit then
            if equipment then finish() return end
            -- Equipment details for the descriptions; without them only names are shown.
            fetch(RAW_BASE .. "config/equipment.json?v=" .. tostring(index.version), function(text)
                local ok, data = pcall(JSON.decode, text or "")
                if ok and type(data) == "table" then equipment = data end
                finish()
            end)
            return
        end
        setStatus("Loading " .. hit.unit.name .. "...")
        fetchUnit(hit.unit, function(entries)
            entriesByKey[unitKey(hit.f, hit.unit.id)] = entries
            nextUnit()
        end)
    end
    nextUnit()
end

-- Destroys one unit's objects from this spawner (key), or with key nil every TC spawned
-- object on the table, whichever spawner made it. Clearing everything also catches models
-- left behind by an older copy of this spawner (e.g. after pasting a new script).
-- A spawned model that a player has taken off its platform is theirs now: clearing leaves
-- it alone and removes the spawn tag, so later clears don't touch it either.
local function standsOnPlatform(obj)
    local p = obj.getPosition()
    local hits = Physics.cast({origin = {p.x, p.y + 0.5, p.z}, direction = {0, -1, 0}, type = 1, max_distance = 3})
    for _, hit in ipairs(hits) do
        if hit.hit_object ~= obj and hit.hit_object.getName() == PLATFORM_NAME then return true end
    end
    return false
end

local function clearSpawned(key, done)
    local wanted = key and (token .. "|" .. key) or nil
    local count = 0
    for _, obj in ipairs(spawnedObjects()) do
        if not wanted or obj.memo == wanted then
            local isModel = obj.getName() ~= PLATFORM_NAME and obj.name ~= "3DText"
            if isModel and not standsOnPlatform(obj) then
                obj.removeTag(SPAWN_TAG)
                obj.memo = ""
            else
                count = count + 1
                queue[#queue + 1] = function()
                    if obj ~= nil then obj.destruct() end   -- destroyed objects compare equal to nil
                end
            end
        end
    end
    if key then blocks[key] = nil else blocks = {} end
    saveState()
    flushQueue(function() done(count) end)
end

-- ============ CATALOG LOADING ============
-- The model script without its comment and blank lines: every model carries a copy, so this
-- makes saves and model loading lighter (36 KB -> 24 KB per model). Only whole comment lines
-- go (a line whose first non-space characters are "--"); code is left as it is.
local function stripComments(text)
    local out, p = {}, 1
    while p <= #text do
        local nl = string.find(text, "\n", p, true) or (#text + 1)
        local line = string.sub(text, p, nl - 1)
        local first = string.match(line, "^%s*(%S%S?)")
        if first and first ~= "--" then out[#out + 1] = line end
        p = nl + 1
    end
    return table.concat(out, "\n") .. "\n"
end
-- TTS 2.0 asks the host before a script may use the internet; until then nothing loads.
local CONNECT_HELP = "Please allow the connection to GitHub (the models and updates come from there): click the "
    .. "shield icon at the bottom left, then Allow Always, then Reload catalog here."

-- Homebrew factions (importOnly) are in the menu only when turned on in Settings. The warband
-- import doesn't look at this: it always finds their units.
local function buildMenuFactions()
    menuFactions = {}
    for _, f in ipairs(index.factions) do
        if not f.importOnly or homebrewOn[f.id] then menuFactions[#menuFactions + 1] = f end
    end
end

local function applyIndex(text)
    local ok, data = pcall(JSON.decode, text)
    if not ok or type(data) ~= "table" or type(data.factions) ~= "table" or #data.factions == 0 then
        setStatus("Catalog index could not be read.")
        return
    end
    index, factionById, unitCache = data, {}, {}
    for _, f in ipairs(data.factions) do factionById[f.id] = f end
    buildMenuFactions()
    buildImportIndex()
    if sel.f and not factionById[sel.f] then sel.f, sel.sub = nil, nil end
    if sel.f and #(factionById[sel.f].subfactions or {}) == 0 then sel.sub = nil end   -- shows no variants to change it
    setStatus("Catalog version " .. tostring(data.version) .. " loaded. Pick a faction on the left, then click units to spawn them.")
    fetch(ART_BASE .. "labels.json?v=" .. os.time(), function(json)
        local read, list = pcall(JSON.decode, json or "")
        if not read or type(list) ~= "table" then return end   -- plain buttons then
        labels = list
        loadAssets()
        render()
    end)
    -- The model script is fetched with a timestamp: it can change without a catalog update.
    fetch(RAW_BASE .. "tts/model.lua?v=" .. os.time(), function(text)
        if not text then
            modelScript, modelScriptJson = nil, nil
            setStatus("Catalog loaded, but the model script could not be loaded: models spawn without it.")
            return
        end
        modelScript = stripComments(text)
        modelScriptJson = JSON.encode(modelScript)
    end)
end

local function loadIndex(catalogVersion)
    fetch(RAW_BASE .. "catalog/index.json?v=" .. tostring(catalogVersion or os.time()), function(text, err)
        if not text then
            setStatus("Could not connect (" .. err .. "). " .. CONNECT_HELP)
            return
        end
        applyIndex(text)
    end)
end

-- Replaces this object with the same one running the published script, on load when
-- version.json announces a newer spawner. It is respawned from its own data like the models in
-- the Extend UI area. No script is edited, and this file must never contain the functions that
-- do that, not even in a comment: TTS 2.0 stops scripts that spawn or install such code until
-- the host allows it. If the update fails, this version goes on and loads the catalog.
local function selfUpdate(v)
    setStatus("Updating spawner to version " .. v.spawner .. "...")
    fetch(RAW_BASE .. v.spawnerUrl .. "?v=" .. v.spawner, function(text)
        -- The new script must itself declare the version that version.json announces, or this
        -- would update again and again (GitHub can serve the old file for a few minutes).
        if not text or not string.find(text, "SPAWNER_VERSION = " .. v.spawner, 1, true) then
            loadIndex(v.catalog)
            return
        end
        local data = self.getData()
        data.LuaScript, data.LuaScriptState = text, onSave()
        -- Spawned first: nothing of this script runs once its object is gone. The new object
        -- gets another GUID, which doesn't matter (spawned objects carry the token).
        spawnObjectData({data = data, position = self.getPosition(), rotation = self.getRotation()})
        self.destruct()
    end)
end

local function loadCatalog()
    index = nil
    loadId = loadId + 1
    local thisLoad = loadId
    setStatus("Loading catalog...")
    -- While TTS waits for the host's permission no answer comes at all, not even an error.
    Wait.time(function()
        if self ~= nil and not index and thisLoad == loadId then
            setStatus("Not connected yet. " .. CONNECT_HELP)
        end
    end, 6)
    -- version.json is tiny and fetched with a timestamp so a new catalog is seen immediately;
    -- the other files are fetched with the catalog version, so GitHub's cache can serve them.
    fetch(RAW_BASE .. "catalog/version.json?v=" .. os.time(), function(text)
        local ok, v = pcall(JSON.decode, text or "")
        if not ok or type(v) ~= "table" then v = {} end
        if type(v.spawner) == "number" and v.spawner > SPAWNER_VERSION and v.spawnerUrl then
            selfUpdate(v)
        else
            loadIndex(v.catalog)
        end
    end)
end

-- Console click handlers by action name (ui_click).
local ACTIONS = {}

-- ============ CONSOLE ACTIONS ============
local function notBusy()
    if busy then setStatus("Still busy, try again in a moment.") end
    return not busy
end

-- A faction icon opens its unit list; clicking the open one closes it.
function ACTIONS.faction(fid)
    listMode = "units"
    if sel.f == fid then
        sel.f, sel.sub = nil, nil
        setStatus("Pick a faction.")
    else
        sel.f, sel.sub = fid, nil
        setStatus(factionById[fid].name .. ": click a unit to spawn it, click it again to remove it.")
    end
    saveState()
end

function ACTIONS.sub(id)
    sel.sub = (id ~= "" and id) or nil
    saveState()
    local fe, dimmed = factionById[sel.f], false
    for _, u in ipairs(fe and fe.units or {}) do
        local count, fallback = unitCount(u)
        dimmed = dimmed or (fallback and count > 0)
    end
    setStatus("Click a unit to spawn it, click it again to remove it."
        .. (dimmed and " Dimmed units have no models of their own for this subfaction: you get the vanilla ones." or ""))
end

-- key = "faction/unit".
function ACTIONS.unit(key)
    if not notBusy() or not index then return end
    local slash = string.find(key or "", "/", 1, true)
    if not slash then return end
    local fe, uid = factionById[string.sub(key, 1, slash - 1)], string.sub(key, slash + 1)
    if not fe then return end
    busy = true
    if blocks[key] then
        clearSpawned(key, function(n)
            busy = false
            setStatus("Removed " .. n .. " object(s).")
        end)
        return
    end
    for _, u in ipairs(fe.units) do
        if u.id == uid then
            spawnUnits({{f = fe.id, unit = u}}, function(n)
                busy = false
                setStatus("Spawned " .. n .. " model(s) of " .. u.name .. ".")
            end)
            return
        end
    end
    busy = false
end

ACTIONS["all"] = function()
    if not notBusy() or not index then return end
    local fe = factionById[sel.f]
    if not fe then return end
    local units = {}
    for _, u in ipairs(fe.units) do
        if unitCount(u) > 0 and not blocks[unitKey(fe.id, u.id)] then units[#units + 1] = {f = fe.id, unit = u} end
    end
    if #units == 0 then setStatus("Everything in this faction is already spawned.") return end
    busy = true
    spawnUnits(units, function(n)
        busy = false
        setStatus("Spawned " .. n .. " model(s) from " .. fe.name .. ".")
    end)
end

function ACTIONS.clear()
    if not notBusy() then return end
    busy = true
    clearSpawned(nil, function(n)
        busy = false
        setStatus("Removed " .. n .. " object(s).")
    end)
end

-- Import and Settings swap the list column; clicking them again goes back to the units.
function ACTIONS.import()
    if listMode == "import" then listMode = "units" render() return end
    if not notBusy() then return end
    listMode, importText = "import", ""
    setStatus('In Trench Companion: Export Warband, export style "TTS JSON", Copy to Clipboard. '
        .. "Then paste it into the import box.")
end

-- Extend UI shows / hides its drop area; the faction defaults to the one open in the console.
function ACTIONS.extend()
    extendOn = not extendOn
    if extendOn and not extendF then extendF = sel.f or (menuFactions[1] and menuFactions[1].id) end
    saveState()
    setStatus(extendOn and "Put your models into the Extend UI area, pick a faction there, then press "
        .. "Apply script (or Remove all scripts)." or "Extend UI area hidden.")
end

function ACTIONS.extendf(fid)
    extendF = fid
    saveState()
    render()
end

function ACTIONS.settings()
    listMode = (listMode == "settings") and "units" or "settings"
    render()
end

function ACTIONS.reload() listMode = "units" loadCatalog() end

function ACTIONS.scripts()
    scriptsOn = not scriptsOn
    saveState()
    setStatus(scriptsOn and "New models get the model script (activation, dice, range rings)."
        or "New models spawn without scripts.")
end

-- Shows / hides a homebrew faction in the menu.
function ACTIONS.homebrew(fid)
    homebrewOn[fid] = not homebrewOn[fid] or nil
    if not homebrewOn[fid] then
        if sel.f == fid then sel.f, sel.sub = nil, nil end
        if extendF == fid then extendF = nil end
    end
    buildMenuFactions()
    if extendOn and not extendF then extendF = menuFactions[1] and menuFactions[1].id end
    saveState()
    setStatus(factionById[fid].name .. (homebrewOn[fid] and " is now in the faction list on the left."
        or " is hidden from the faction list. Importing its warbands still works."))
end

-- XML clicks: the element's id is "<action>" or "<action>:<arg>".
function ui_click(player, value, id)
    local colon = string.find(id or "", ":", 1, true)
    local action, arg = id, nil
    if colon then action, arg = string.sub(id, 1, colon - 1), string.sub(id, colon + 1) end
    local fn = ACTIONS[action]
    if fn then
        local ok, err = pcall(fn, arg)
        if not ok then setStatus("Error: " .. tostring(err)) end
    end
end


-- ============ EXTEND UI AREA ============
-- Two buttons act on every figure lying in the area (nothing happens on drop):
--   Apply script:  remove all scripts, then give each the TC model script with the picked faction
--   Remove scripts: remove all scripts
-- Each model is respawned from its own data with every script and UI stripped, the model, its
-- attached parts and its states alike (source mods often script attached parts too). So a model that already ran the model
-- script starts fresh (new id; destroying the old one releases its dice).
local function inExtendArea(pos)
    local l, s = self.positionToLocal(pos), self.getScale()
    local x, y = -l.x * s.x, -l.z * s.z   -- the console's coordinates (see toWorld)
    local ax, top = areaOrigin()
    return x >= ax and x <= ax + EXT_W and y >= top + EXT_GAP and y <= top + EXT_GAP + EXT_D
end

local function figuresInArea()
    local out = {}
    for _, o in ipairs(getAllObjects()) do
        if o ~= self and FIGURES[o.name] and inExtendArea(o.getPosition()) then out[#out + 1] = o end
    end
    return out
end

local SCRIPT_TAGS = {[MODEL_TAG] = true, TCUIOperative = true}   -- added by the model script

local function stripScripts(d)
    d.LuaScript, d.LuaScriptState, d.XmlUI = "", "", ""
    if type(d.Tags) == "table" then
        local tags = {}
        for _, t in ipairs(d.Tags) do
            if not SCRIPT_TAGS[t] then tags[#tags + 1] = t end
        end
        d.Tags = tags
    end
    for _, c in ipairs(d.ChildObjects or {}) do stripScripts(c) end
    for _, st in pairs(d.States or {}) do stripScripts(st) end
end

-- withScript: give the model script (faction extendF) after stripping.
local function rescript(withScript)
    if not notBusy() then return end
    if withScript and not modelScript then
        setStatus("The model script isn't loaded (no connection?). Try Settings > Reload catalog.")
        return
    end
    local figures = figuresInArea()
    if #figures == 0 then
        setStatus("No models in the Extend UI area. Put them in, then press the button again.")
        return
    end
    local fe = factionById[extendF]
    busy = true
    for _, obj in ipairs(figures) do
        queue[#queue + 1] = function()
            if obj == nil then return end   -- deleted meanwhile
            local d = obj.getData()
            stripScripts(d)
            if withScript then
                d.LuaScript = modelScript
                d.LuaScriptState = JSON.encode({f = extendF, taken = true})
            end
            local pos, rot = obj.getPosition(), obj.getRotation()
            obj.destruct()
            spawnObjectData({data = d, position = pos, rotation = rot})
        end
    end
    flushQueue(function()
        busy = false
        setStatus(withScript
            and ("Removed all scripts from " .. #figures .. " model(s) and gave them the TC model script ("
                .. (fe and fe.name or "no faction") .. " activation icon).")
            or ("Removed all scripts from " .. #figures .. " model(s)."))
    end)
end

function ACTIONS.extendapply() rescript(true) end
function ACTIONS.extendremove() rescript(false) end

-- ============ WARBAND IMPORT CALLBACKS (XML) ============
-- Trench Companion's TTS export (JSON) as a table, or nil if the text isn't a complete one.
local function readExport(text)
    if not string.find(text, "^%s*{") then return nil end
    local ok, data = pcall(JSON.decode, text)
    if not ok or type(data) ~= "table" or type(data.models) ~= "table" or #data.models == 0 then return nil end
    return data
end

function ui_importCancel()
    listMode, importText = "units", ""
    setStatus("Import cancelled.")
end

function ui_importText(player, value) importText = value or "" end

function ui_importGo()
    if busy then return end
    local warband = readExport(importText)
    if not warband then
        setStatus("That isn't a complete Trench Companion export. There: Export Warband, export style \"TTS JSON\", "
            .. "Copy to Clipboard. Then paste all of it into the import box. (TTS versions before 2.0 cut long texts off.)")
        return
    end
    listMode, importText, busy = "units", "", true
    importWarband(warband, function(n, order, missing)
        busy = false
        local text = "Imported " .. n .. " model(s) of " .. tostring(warband["warband-name"]) .. "."
            .. " Don't like a model? Spawn its unit and drop another model on it (or one of your own "
            .. "from the Extend UI area) while it's still on the platform."
        if #order > 0 then
            local parts = {}
            for _, name in ipairs(order) do parts[#parts + 1] = name .. (missing[name] > 1 and (" x" .. missing[name]) or "") end
            text = text .. " No model yet, so a \"?\" base stands in: " .. table.concat(parts, ", ") .. "."
        end
        setStatus(text)
    end)
end

-- ============ SAVE / LOAD ============
function onSave()
    return JSON.encode({token = token, blocks = blocks, f = sel.f, sub = sel.sub, extendOn = extendOn, extendF = extendF,
                        scriptsOn = scriptsOn, homebrewOn = homebrewOn})
end

-- Each step runs protected and reports its name, so a failure in TTS says where it happened
-- instead of a bare "Object reference not set to an instance of an object".
local function step(name, fn)
    local ok, err = pcall(fn)
    if not ok then
        status = "Error in " .. name .. ": " .. tostring(err)
        print("[TC Spawner] " .. status)
        render()
    end
    return ok
end

function onLoad(saved_data)
    step("reading saved state", function()
        if saved_data and saved_data ~= "" then
            local data = JSON.decode(saved_data)
            if type(data) == "table" then
                token = data.token
                if type(data.blocks) == "table" then blocks = data.blocks end
                sel.f, sel.sub = data.f, data.sub
                extendOn, extendF = data.extendOn == true, data.extendF
                if data.scriptsOn == false then scriptsOn = false end
                if type(data.homebrewOn) == "table" then homebrewOn = data.homebrewOn end
            end
        end
    end)
    if not token then
        math.randomseed(os.time())
        token = "tcm" .. os.time() .. math.random(100000, 999999)
        saveState()
    end
    loadAssets()
    step("loading the catalog", loadCatalog)
end
