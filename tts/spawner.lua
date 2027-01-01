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

local SPAWNER_VERSION = 27

-- ===================== CONFIG =====================
local RAW_BASE  = "https://raw.githubusercontent.com/Froopity/TTS-TC-Model-Collection/main/"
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

-- Extend UI area: above the spawn area (away from the player), sized to stay on the published
-- table: that ends about 16" right of the hub and 11" behind it (measured Dec 2026). Any model
-- dropped into it gets the model script (tts/model.lua) with the faction picked in it.
local EXT_GAP    = 2.0       -- between the spawn area's top edge and the Extend area (platforms are 2" high and hide what's just behind them)
local EXT_LEFT   = 3.5       -- its left edge, from the hub's centre
local EXT_W      = 12
local EXT_D      = 6
local COL_EXT    = "#E0B050"
-- Update area: a tall, narrow area at the left of the spawn area, below the Extend UI area.
-- Warband members put into it are updated in place from a new export. While shown it is a
-- block like the platforms (blocks.update), so neither ever covers the other.
local UPD_W      = 8
local UPD_D      = 15
local STATUS_FIT = 220       -- characters that fit the status box; longer reports go to the chat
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
-- Comparison board (see its sections): sizes in inches.
local BOARD = {
    TAG    = "TCM_Board_Piece",      -- its platform and the incoming models (never a player's model)
    NAME   = "TC comparison board",  -- not PLATFORM_NAME: Clear all deletes models standing on those, and
    GRAVE  = "TC graveyard",         -- models dropped on a warband member there are swapped in
    MARGIN = 0.5,
    GAP    = 0.4,                    -- between its sections
    HEAD   = 0.6,                    -- room for a section's name
    GRAVE_COLOR = {0.17, 0.08, 0.07},
    GLOW   = {0.24, 0.78, 0.31},     -- possible matches of the model on Compare
}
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
-- "faction/unit" (or "warband/<id>", "warband/<id>#2"...) -> {x, z, w, d}: the platform of a
-- unit on the table, in layout units. blocks.update is the Update area while it's shown. A unit is on the table exactly when it has a block; saved with the state.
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
local updateText   = ""      -- the export pasted there (like importText)
local board        = nil     -- the open comparison board (see COMPARISON BOARD)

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

-- The Extend UI area's left edge (x) and its edge toward the player, spawner-relative.
local function extendArea()
    return EXT_LEFT, hubBounds().z / 2 + EXT_GAP
end

-- The same for the Update area, or nil while it's hidden.
local function updateArea()
    local b = blocks.update
    if not b then return nil end
    local ax, top = areaOrigin()
    return ax + b.x, top - b.z - UPD_D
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
local boardWarning   -- see COMPARISON BOARD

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
    local lift = "0"   -- height of what is drawn, in UI units (negative = up)
    local function n(v) return string.format("%.1f", v * 100) end
    local function put(tag, x, y, w, h, attrs, inner)
        out[#out + 1] = '<' .. tag .. ' position="' .. n(x) .. ' ' .. n(y) .. ' ' .. lift .. '" width="' .. n(w) .. '" height="' .. n(h)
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
        -- {action, name, art if not its own}: two art names with one URL left the second one blank.
        local actions = {{"import", "Import"}, {"update", "Update", "import"}, {"extend", "Extend UI"}, {"settings", "Settings"}, {"clear", "Clear all"}}
        for i, a in ipairs(actions) do
            local x = -hw + ACTION / 2 + (i - 1) * (ACTION + 0.25)
            put("Button", x, ay, ACTION, ACTION, 'id="' .. a[1] .. '" onClick="ui_click" image="a_' .. (a[3] or a[1]) .. '" colors="' .. COL_ICON .. '"')
            text(x, ay - ACTION / 2 - 0.15, ACTION + 0.25, 0.28, a[2], 'fontSize="20" alignment="MiddleCenter"'
                .. ((listMode == a[1] or (a[1] == "extend" and extendOn)
                    or (a[1] == "update" and blocks.update)) and ' color="#E0B050"' or ''))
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

    -- Areas to put models into (x = left edge, y0 = edge toward the player). Their fill, frame
    -- and texts don't take clicks (raycastTarget false), so models standing there can still be
    -- picked up.
    local function area(ax, y0, w, d)
        local cx, cy = ax + w / 2, y0 + d / 2
        local deco = 'raycastTarget="false" color="' .. COL_EXT .. '"'
        put("Panel", cx, cy, w, d, 'raycastTarget="false" color="#E0B05018"')
        put("Panel", cx, y0, w, 0.06, deco)
        put("Panel", cx, y0 + d, w, 0.06, deco)
        put("Panel", ax, cy, 0.06, d, deco)
        put("Panel", ax + w, cy, 0.06, d, deco)
    end

    -- Extend UI area above the spawn area.
    if index and extendOn then
        local ax, y0 = extendArea()
        local cx = ax + EXT_W / 2
        area(ax, y0, EXT_W, EXT_D)
        text(cx, y0 + EXT_D - 0.4, EXT_W - 0.5, 0.5, "Extend UI: put your models in here",
            'raycastTarget="false" fontSize="34" fontStyle="Bold" alignment="MiddleLeft"')
        text(cx, y0 + EXT_D - 0.92, EXT_W - 0.5, 0.56, "Apply script removes all their scripts and gives them the TC "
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

    -- Update area: the controls at its far end, the rest free for models.
    if index and blocks.update then
        local ax, y0 = updateArea()
        local cx, far = ax + UPD_W / 2, y0 + UPD_D
        area(ax, y0, UPD_W, UPD_D)
        text(cx, far - 0.4, UPD_W - 0.5, 0.5, "Update warband",
            'raycastTarget="false" fontSize="34" fontStyle="Bold" alignment="MiddleLeft"')
        text(cx, far - 1.4, UPD_W - 0.5, 1.5, "Put all models in here and paste the new TC export JSON.",
            'raycastTarget="false" fontSize="22" alignment="UpperLeft"')
        put("InputField", cx, far - 2.45, UPD_W - 0.5, ROW_H, 'id="updateBox" fontSize="20" lineType="SingleLine" '
            .. 'onEndEdit="ui_updateText"')
        row(ax + 0.25 + 1.3, far - 3, 2.6, ROW_H, "updatego", COL_ALL, "Update warband")
        -- The box is read once in onEndEdit, like the import box. Re-rendering empties it, so an
        -- export that is still remembered is mentioned beside the button.
        if updateText ~= "" then
            text(ax + 3 + 1.4, far - 3, 2.8, 0.5, "Your last export is kept: press the button, or paste another.",
                'raycastTarget="false" fontSize="18" color="' .. COL_EXT .. '" alignment="MiddleLeft"')
        end
    end

    -- Comparison board: drawn just above its platform. b* = its coordinates (x to the right, z
    -- toward the player, from its top left corner).
    if index and board and board.L then
        local L, r = board.L, board.r
        local ax, top = areaOrigin()
        local x0, y0 = ax + board.x, top - board.z
        local uiY = self.getPosition().y - uiHeight() / 100 * sc.y
        lift = string.format("%.1f", -(platformTop() + 0.04 - uiY) * 100 / sc.y)
        local still = 'raycastTarget="false" '
        local function btext(bx, bz, w, h, str, size, attrs)   -- bx, bz = its top left corner
            text(x0 + bx + w / 2, y0 - bz - h / 2, w, h, str, still .. 'alignment="UpperLeft" fontSize="' .. size .. '" ' .. (attrs or ''))
        end
        local function frame(b, color, t)
            local cx, cy = x0 + b.x + b.w / 2, y0 - b.z - b.h / 2
            for _, e in ipairs({{cx, cy + b.h / 2, b.w + t, t}, {cx, cy - b.h / 2, b.w + t, t},
                                {cx - b.w / 2, cy, t, b.h}, {cx + b.w / 2, cy, t, b.h}}) do
                put("Panel", e[1], e[2], e[3], e[4], still .. 'color="' .. color .. '"')
            end
        end
        local function section(b, name)
            frame(b, COL_EXT, 0.05)
            btext(b.x, b.z - 0.5, math.max(b.w, 3), 0.48, name, 34, 'fontStyle="Bold" color="' .. COL_EXT .. '"')
        end
        section(L.cmp, "Compare")
        section(L.incoming, "Incoming")
        section(L.alive, "Survivors")
        section(L.recruit, "New recruits")
        section(L.grave, "Graveyard")
        section(L.same, "Matched")
        if not board.compare then
            btext(L.cmp.x + L.cmp.w + 0.2, L.cmp.z + L.cmp.h / 2 - 0.15, 2.4, 0.35, "Drop a model here", 22, 'color="#A89F92"')
        end
        -- Name and, while comparing, what would change, under the model at (bx, bz).
        local function caption(piece, name, bx, bz, w)
            btext(bx, bz, w, 0.3, name, 22, 'fontStyle="Bold"')
            local t = board.texts[piece]
            if t then
                btext(bx, bz + 0.29, w, 0.27, t[1], 19, 'color="#8FD694"')
                btext(bx, bz + 0.56, w, 0.27, t[2], 19, 'color="#F09A8A"')
            end
        end
        for _, list in ipairs({board.rules.figs, board.rules.ms}) do
            for _, piece in ipairs(list) do
                local slot = board.slot[piece]
                if slot then
                    local b, wide = L.place(slot.section, slot.i), slot.section == "alive" or slot.section == "incoming"
                    if slot.section == "alive" then   -- room for its incoming model
                        frame({x = b.x + L.S + 0.2, z = b.z + 0.1, w = L.S - 0.05, h = L.S - 0.05}, "#5A514B", 0.03)
                    end
                    if board.compare ~= piece then
                        if wide then
                            caption(piece, board.names[piece], b.x + 0.12, b.z + L.S + 0.06, (slot.section == "alive" and L.T or L.I) - 0.2)
                        else
                            btext(b.x + 0.05, b.z + L.S + 0.04, L.S - 0.05, 0.45, board.names[piece], 18,
                                board.renew[piece] and 'color="#8FD694"' or "")
                        end
                    end
                end
            end
        end
        local by, warning = y0 - L.D + BOARD.MARGIN + 0.3, boardWarning()
        put("Button", x0 + L.grave.x + 0.95, by, 1.9, 0.6, 'id="boarddone" onClick="ui_click" onMouseEnter="ui_doneEnter" '
            .. 'onMouseExit="ui_doneExit" fontSize="30" colors="' .. (warning and COL_ON or COL_ALL) .. '"', "Done")
        put("Button", x0 + L.grave.x + 2.8, by, 1.6, 0.6, 'id="boardcancel" onClick="ui_click" fontSize="26" colors="' .. COL_ROW .. '"', "Cancel")
        if warning then
            put("Panel", x0 + L.grave.x + 1.8, by + 0.85, 3.6, 0.9, 'id="boardwarn" active="false" ' .. still .. 'color="' .. COL_BOX .. '"',
                '<Text width="' .. n(3.4) .. '" height="' .. n(0.8) .. '" alignment="MiddleLeft" fontSize="20" color="#F09A8A">'
                .. xmlEscape(warning) .. '</Text>')
        end
        lift = "0"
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
-- isn't known up front, so it is scaled to the wanted size once it exists. other: name, color
-- and tag for the platforms that aren't spawn platforms (comparison board, graveyard).
local function spawnPlatform(pos, width, depth, memo, other)
    other = other or {}
    local c = other.color or PLATFORM_COLOR
    spawnObjectData({
        data = {
            Name         = "BlockSquare",
            Nickname     = other.name or PLATFORM_NAME,
            Transform    = {posX = pos.x, posY = pos.y, posZ = pos.z, rotX = 0, rotY = self.getRotation().y,
                            rotZ = 0, scaleX = 1, scaleY = 1, scaleZ = 1},
            ColorDiffuse = {r = c[1], g = c[2], b = c[3]},
            Locked       = true,
            Tooltip      = false,
            Grid         = false,
            Snap         = false,
            Tags         = {other.tag or SPAWN_TAG},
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
-- edge. A block wider than the area gets a row of its own. leftOnly: only spots at the area's
-- left edge (the Update area and warbands spawned while it's shown: further right is off the table).
local function findSpot(w, d, leftOnly)
    local left = 0
    local xs, zs = {left}, {0}
    for _, b in pairs(blocks) do
        xs[#xs + 1] = b.x + b.w + BLOCK_GAP
        zs[#zs + 1] = b.z + b.d + BLOCK_GAP
    end
    if leftOnly then xs = {left} end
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
-- memoKey: what the objects' memo names instead of key (a warband's second platform).
local function queueBlock(key, label, items, note, memoKey)
    local memo = token .. "|" .. (memoKey or key)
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
    -- Beside the Update area a warband's platform would be off the table: it goes below instead.
    local bx, bz = findSpot(width, depth, memoKey ~= nil and blocks.update ~= nil)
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

-- Equipment details (range, keywords) by item name, from config/equipment.json. The export
-- only has names and types; this table was read from Trench Companion's battlekit pages.
local equipment = nil

-- The texts on a warband's models. In a block of its own: Lua allows 200 local names per script,
-- and only these are used outside.
local memberName, nameBlock, readName, describe
do

local function joinField(list, field)
    local out = {}
    for _, e in ipairs(list or {}) do out[#out + 1] = tostring(e[field]) end
    return table.concat(out, ", ")
end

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

-- What stands around the player's name in the nickname (readName finds it by them).
local NAME_OPEN, NAME_CLOSE = "[b]☩☩ ", " ☩☩[/b]"

function memberName(m) return tostring(m.name or m["model-name"]) end

-- Nickname: the player's name, the model type, the stat line and the keywords.
function nameBlock(m)
    return NAME_OPEN .. memberName(m) .. NAME_CLOSE .. "\n"
        .. "(" .. tostring(m["model-name"]) .. ")\n"
        .. "[b][89E1E3]" .. tostring(m["stat-move"] or "-") .. "[-][/b] | [b][fa8231]Mel. " .. tostring(m["stat-melee"] or "-")
        .. "D[-][/b] | [b][C966E5]Ran. " .. tostring(m["stat-ranged"] or "-") .. "D[-][/b] | [b][b2b7be]Arm. "
        .. tostring(m["stat-armour"] or "-") .. "[-][/b]\n"
        .. joinField(m.keywords, "keyword-name")
end

-- The player's name and the model type from a nickname built by nameBlock, or nil if it isn't one.
function readName(nickname)
    if string.sub(nickname, 1, #NAME_OPEN) ~= NAME_OPEN then return nil end
    local sep = NAME_CLOSE .. "\n("
    local a = string.find(nickname, sep, #NAME_OPEN + 1, true)
    local b = a and string.find(nickname, ")\n", a + #sep, true)
    if not b then return nil end
    return string.sub(nickname, #NAME_OPEN + 1, a - 1), string.sub(nickname, a + #sep, b - 1)
end

-- Description: equipment grouped by type (with range and keywords from the equipment table),
-- then abilities and upgrades, then advancements and injuries.
function describe(m)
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

end   -- of the texts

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

-- The parts below are shared by the import and by Update warband.

-- The id in the memo of a warband's objects ("<token>|warband/<id>"): Trench Companion's, or
-- the warband's name if the export has none.
local function warbandId(warband)
    return tostring(warband["warband-id"] or warband["warband-name"] or "Warband")
end

-- The faction most members belong to. Mercenaries get it for their activation icon.
local function warbandFaction(models)
    local votes, faction, best = {}, nil, 0
    for _, m in ipairs(models) do
        local hit = type(m["model-id"]) == "string" and matchModel(m["model-id"]) or nil
        if hit and hit.f ~= MERC then votes[hit.f] = (votes[hit.f] or 0) + 1 end
    end
    for f, n in pairs(votes) do
        if n > best then faction, best = f, n end
    end
    return faction
end

-- Finds each member's unit by its Trench Companion model id, whatever faction is open in the
-- console. Returns {m = member, hit = its unit, or nil if the catalog has none} for each.
local function resolveMembers(models)
    local members = {}
    for _, m in ipairs(models) do
        members[#members + 1] = {m = m, hit = type(m["model-id"]) == "string" and matchModel(m["model-id"]) or nil}
    end
    return members
end

-- Downloads each unit file the members need once, then calls done(unit key -> entries). A unit
-- whose download failed has no entries.
local function loadUnits(members, done)
    local units, seen, entriesByKey, i = {}, {}, {}, 0
    for _, mb in ipairs(members) do
        local key = mb.hit and unitKey(mb.hit.f, mb.hit.unit.id)
        if key and not seen[key] then
            seen[key] = true
            units[#units + 1] = mb.hit
        end
    end
    local function nextUnit()
        i = i + 1
        local hit = units[i]
        if not hit then done(entriesByKey) return end
        setStatus("Loading " .. hit.unit.name .. "...")
        fetchUnit(hit.unit, function(entries)
            entriesByKey[unitKey(hit.f, hit.unit.id)] = entries
            nextUnit()
        end)
    end
    nextUnit()
end

-- Loads the equipment details for the descriptions (once), then calls done(loaded).
local function loadEquipment(done)
    if equipment then done(true) return end
    fetch(RAW_BASE .. "config/equipment.json?v=" .. tostring(index.version), function(text)
        local ok, data = pcall(JSON.decode, text or "")
        if ok and type(data) == "table" then equipment = data end
        done(equipment ~= nil)
    end)
end

-- Gives each member a catalog model of its unit; copies of the same unit get different models
-- where the catalog has several. The export doesn't name the warband's subfaction, so models
-- come from the vanilla picks. Returns queueBlock items, and {m, hit} for the members without a
-- model. With standIns those get an item too: a stand-in base.
local function memberItems(members, entriesByKey, faction, standIns)
    local items, failed, used = {}, {}, {}
    for _, mb in ipairs(members) do
        local e, uid = nil, nil
        if mb.hit then
            local key = unitKey(mb.hit.f, mb.hit.unit.id)
            local merc = mb.hit.f == MERC and faction ~= nil
            local list = importPicks(entriesByKey[key] or {}, nil, merc and {faction, "_"} or {"_"})
            if #list > 0 then
                used[key] = (used[key] or 0) + 1
                e, uid = list[(used[key] - 1) % #list + 1], mb.hit.unit.id
            end
        end
        if not e then failed[#failed + 1] = mb end
        if e or standIns then
            items[#items + 1] = {m = mb.m, e = e or standIn(), name = nameBlock(mb.m), desc = describe(mb.m),
                                 state = {f = faction, u = uid, member = true}}
        end
    end
    return items, failed
end

-- Puts items on a platform labelled with the warband's name. A warband can have several
-- platforms (imported twice, or members added by an update). Each needs its own entry in
-- blocks, or the earlier platform's place would count as free; the memo is the same for all.
local function queueWarband(warband, items)
    if #items == 0 then return end
    local memoKey = "warband/" .. warbandId(warband)
    local key, n = memoKey, 1
    while blocks[key] do
        n = n + 1
        key = memoKey .. "#" .. n
    end
    queueBlock(key, tostring(warband["warband-name"] or "Warband"), items,
        "To swap a model: drop any other model on it (while it stands here)", memoKey)
end

-- Spawns a whole warband on one platform. Nobody is left out: a member without a catalog model
-- gets a stand-in base (standIn).
local function importWarband(warband, done)
    local models = warband.models or {}
    local members = resolveMembers(models)
    loadUnits(members, function(entriesByKey)
        -- Without the equipment details only the names are shown.
        loadEquipment(function()
            local items, failed = memberItems(members, entriesByKey, warbandFaction(models), true)
            local order, missing = {}, {}   -- missing: name -> number of stand-ins
            for _, mb in ipairs(failed) do
                local name = tostring(mb.m["model-name"] or mb.m["model-id"])
                if not missing[name] then order[#order + 1] = name end
                missing[name] = (missing[name] or 0) + 1
            end
            queueWarband(warband, items)
            flushQueue(function() done(#items, order, missing) end)
        end)
    end)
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
    if key then blocks[key] = nil else blocks = {update = blocks.update} end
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
local closeBoard   -- see COMPARISON BOARD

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
    if board then closeBoard(true) end
    -- Graveyard platforms (any spawner's, like the rest). The models on them are the player's.
    for _, obj in ipairs(getAllObjects()) do
        if obj.hasTag(BOARD.TAG) then obj.destruct() end
    end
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

-- Update shows / hides the area for updating a warband already on the table.
function ACTIONS.update()
    if blocks.update then
        blocks.update = nil
    else
        local x, z = findSpot(UPD_W, UPD_D, true)
        blocks.update = {x = x, z = z, w = UPD_W, d = UPD_D}
    end
    saveState()
    setStatus(blocks.update and "Put all models of the warband into the Update area, paste its new export there, then press "
        .. "Update warband." or "Update area hidden.")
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
-- Handlers get the argument and the player who clicked.
function ui_click(player, value, id)
    local colon = string.find(id or "", ":", 1, true)
    local action, arg = id, nil
    if colon then action, arg = string.sub(id, 1, colon - 1), string.sub(id, colon + 1) end
    local fn = ACTIONS[action]
    if fn then
        local ok, err = pcall(fn, arg, player)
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

-- The figures lying in an area of the console: ax = left edge, y0 = edge toward the player.
local function figuresIn(ax, y0, w, d, standIns)
    local out, s = {}, self.getScale()
    for _, o in ipairs(getAllObjects()) do
        if o ~= self and (FIGURES[o.name] or (standIns and o.name == "Custom_Tile" and string.find(o.getName(), "☩☩ ", 1, true))) then
            local l = self.positionToLocal(o.getPosition())
            local x, y = -l.x * s.x, -l.z * s.z   -- the console's coordinates (see toWorld)
            if x >= ax and x <= ax + w and y >= y0 and y <= y0 + d then out[#out + 1] = o end
        end
    end
    return out
end

do   -- a block, for the same reason as the models' texts (Lua's 200 local names)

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
    local ax, y0 = extendArea()
    local figures = figuresIn(ax, y0, EXT_W, EXT_D)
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

end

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

-- ============ UPDATE WARBAND ============
-- Models of a warband on the table get their new name and rules from a new export. They are never
-- respawned, so position, look, dice, tokens and activation stay. Nothing is ever deleted.

-- Two models nobody can tell apart by their texts.
local function twins(a, b) return a ~= b and a.nick == b.nick and a.desc == b.desc end

local function unchanged(fig, m) return fig.desc == describe(m) and fig.nick == nameBlock(m) end

-- Finds the model of each member. figures = {{obj, name, type, desc}}, models = the export's members.
-- Returns
--   pairs: {{fig =, m =, exact = nothing changed, sure = exact, or a name of its own nobody else has}}
--   figs:  figures without a member
--   ms:    members without a figure, those with a figure of the same name first
-- Pairs are suggestions: the player sees and corrects them on the comparison board.
local function matchFigures(figures, models)
    local result = {pairs = {}, figs = {}, ms = {}}
    local function pair(fig, m)
        result.pairs[#result.pairs + 1] = {fig = fig, m = m, exact = unchanged(fig, m)}
    end
    local function add(list, more)
        for _, x in ipairs(more) do list[#list + 1] = x end
    end

    -- Puts figures and members with the same key together, in order of appearance.
    local function grouped(figs, ms, key)
        local groups, byKey = {}, {}
        local function groupOf(name, kind)
            local k = key(name, kind)
            if not byKey[k] then
                byKey[k] = {name = name, figs = {}, ms = {}}
                groups[#groups + 1] = byKey[k]
            end
            return byKey[k]
        end
        for _, f in ipairs(figs) do
            local g = groupOf(f.name, f.type)
            g.figs[#g.figs + 1] = f
        end
        for _, m in ipairs(ms) do
            local g = groupOf(memberName(m), tostring(m["model-name"]))
            g.ms[#g.ms + 1] = m
        end
        return groups
    end

    -- 1. Same name and type. Of several, those with unchanged rules belong together; a single
    -- one left on both sides is the one that changed, unless it has a twin that stayed the same
    -- (then only the player knows which of them changed).
    local restFigs, restMs = {}, {}
    for _, g in ipairs(grouped(figures, models, function(name, kind) return name .. "\n" .. kind end)) do
        local several, twin = #g.figs > 0 and #g.ms > 0 and #g.figs + #g.ms > 2, false
        if several then
            local left, same = {}, {}
            for _, m in ipairs(g.ms) do
                local found = nil
                for i, f in ipairs(g.figs) do
                    if not found and unchanged(f, m) then found = i end
                end
                if found then
                    same[#same + 1] = table.remove(g.figs, found)
                    pair(same[#same], m)
                else
                    left[#left + 1] = m
                end
            end
            g.ms = left
            for _, f in ipairs(same) do
                if g.figs[1] and twins(f, g.figs[1]) then twin = true end
            end
        end
        if #g.figs == 1 and #g.ms == 1 and not twin then
            pair(g.figs[1], g.ms[1])
        elseif #g.figs > 0 and #g.ms > 0 then
            add(result.figs, g.figs)
            add(result.ms, g.ms)
        else
            add(restFigs, g.figs)
            add(restMs, g.ms)
        end
    end

    -- 2. The same name with another type (a promotion), if only one model and one member in all
    -- have that name. An empty name says nothing.
    local figCount, mCount, new = {}, {}, {}
    for _, f in ipairs(figures) do figCount[f.name] = (figCount[f.name] or 0) + 1 end
    for _, m in ipairs(models) do mCount[memberName(m)] = (mCount[memberName(m)] or 0) + 1 end
    for _, g in ipairs(grouped(restFigs, restMs, function(name) return name end)) do
        local both = #g.figs > 0 and #g.ms > 0 and g.name ~= ""
        if both and figCount[g.name] == 1 and mCount[g.name] == 1 then
            pair(g.figs[1], g.ms[1])
        else
            add(result.figs, g.figs)
            add(both and result.ms or new, g.ms)
        end
    end
    add(result.ms, new)
    -- A name the player gave says who it is, if only one model and one member have it.
    for _, p in ipairs(result.pairs) do
        local name = p.fig.name
        p.sure = p.exact or (name ~= "" and name ~= p.fig.type and name == memberName(p.m)
            and name ~= tostring(p.m["model-name"]) and figCount[name] == 1 and mCount[name] == 1)
    end
    return result
end

-- Sorts the objects in the Update area: members (may belong to warband id), renamed (its memo, but
-- a player changed the name), others (another warband's), ignored (no warband models). The token
-- in the memo doesn't matter, the model can come from another spawner; the memo is empty once
-- Clear all has let go of a model.
local function readFigures(objects, id)
    local members, renamed, others, ignored = {}, {}, {}, {}
    local mark = "|warband/"
    for _, obj in ipairs(objects) do
        local memo, nickname = obj.memo or "", obj.getName()
        local at = string.find(memo, mark, 1, true)
        local name, kind = readName(nickname)
        local fig = {obj = obj, nick = nickname, name = name or nickname, type = kind, desc = obj.getDescription(), pos = obj.getPosition()}
        local list = ignored
        if at and string.sub(memo, at + #mark) ~= id then
            list = others
        elseif name and (at or memo == "") then
            list = members
        elseif at then
            list = renamed
        end
        list[#list + 1] = fig
    end
    return members, renamed, others, ignored
end

-- "Ismael (Yeoman)", or just the name where it is the type (members without a name of their own).
local function who(name, kind)
    if name == "" then return kind or "no name" end
    return (kind and kind ~= name) and (name .. " (" .. kind .. ")") or name
end

-- The report: short with names if it fits the status box; else only numbers there and the
-- names in the chat of the player who pressed the button. sections = {{title, names}, ...}
local function report(player, sections)
    local full, short = {}, {}
    for _, s in ipairs(sections) do
        local names, counts = {}, {}
        for _, n in ipairs(s[2]) do
            if not counts[n] then names[#names + 1] = n end
            counts[n] = (counts[n] or 0) + 1
        end
        for i, n in ipairs(names) do
            if counts[n] > 1 then names[i] = n .. " x" .. counts[n] end
        end
        if #names > 0 then
            full[#full + 1] = s[1] .. ": " .. table.concat(names, ", ") .. "."
            short[#short + 1] = s[1] .. ": " .. #s[2] .. "."
        end
    end
    local text = table.concat(full, " ")
    if #text <= STATUS_FIT then setStatus(text) return end
    setStatus(table.concat(short, " ") .. " The names are in the chat.")
    local lines = "Update warband:\n" .. table.concat(full, "\n")
    if player and player.color then printToColor(lines, player.color) else print(lines) end
end

function ui_updateText(player, value) updateText = value or "" end

-- Moves a player's model to pos. Its dice are locked objects of their own (their memo is the id
-- in the model's state): they move along, unless the model is carrying them itself.
local function moveModel(obj, pos)
    local from = obj.getPosition()
    local ok, st = pcall(function() return obj.hasTag(MODEL_TAG) and obj.getTable("state") end)
    if ok and type(st) == "table" and st.id then
        for _, o in ipairs(getAllObjects()) do
            if o.type == "Dice" and o.memo == st.id then
                local p = o.getPosition()
                o.setPositionSmooth({p.x + pos.x - from.x, p.y + pos.y - from.y, p.z + pos.z - from.z}, false, true)
            end
        end
    end
    obj.setPositionSmooth({pos.x, pos.y, pos.z}, false, true)
end

-- A figure's place on a platform: as high above it as it stood above the table (fig.pos, taken
-- when the update began; models differ in where their pivot is).
local function onPlatformAt(fig, x, z)
    return layoutToWorld(x, z, fig.pos.y + PLATFORM_HEIGHT + 0.05)
end

-- Room for a w x d block right of the Update area, further right if something is there.
local function besideArea(w, d)
    local a = blocks.update
    if not a then return findSpot(w, d, true) end
    local x, moved = a.x + a.w + BLOCK_GAP, true
    while moved do
        moved = false
        for _, b in pairs(blocks) do
            if x < b.x + b.w + BLOCK_GAP and b.x < x + w + BLOCK_GAP and a.z < b.z + b.d + BLOCK_GAP and b.z < a.z + d + BLOCK_GAP then
                x, moved = b.x + b.w + BLOCK_GAP, true
            end
        end
    end
    return x, a.z
end

-- The room a model needs, from its footprint.
local function slotSize(widest) return math.max(1.3, math.min(widest, 2.5)) + 0.3 end

local function footprint(obj)
    local size = obj.getBounds().size
    return math.max(size.x, size.z)
end

-- Moves dead models to a platform of their own. Nothing else about them changes.
local function queueGraveyard(warband, figs)
    local alive, widest = {}, 0
    for _, f in ipairs(figs) do
        if f.obj ~= nil then
            alive[#alive + 1] = f
            widest = math.max(widest, footprint(f.obj))
        end
    end
    if #alive == 0 then return end
    local label = "Graveyard"
    local S = slotSize(widest)
    local cols = math.min(#alive, math.floor(MAX_ROW_WIDTH / S))
    local w = math.max(cols * S, #label * LABEL_CHAR) + 2 * PLATFORM_MARGIN
    local d = math.ceil(#alive / cols) * S + LABEL_DEPTH + 2 * PLATFORM_MARGIN
    local x, z = besideArea(w, d)
    local base = "grave/" .. warbandId(warband)
    local key, n = base, 1
    while blocks[key] do
        n = n + 1
        key = base .. "#" .. n
    end
    blocks[key] = {x = x, z = z, w = w, d = d}
    local memo, top = token .. "|" .. base, platformTop()
    queue[#queue + 1] = function()
        spawnPlatform(layoutToWorld(x + w / 2, z + d / 2, top - PLATFORM_THICKNESS / 2), w, d, memo,
            {name = BOARD.GRAVE, color = BOARD.GRAVE_COLOR, tag = BOARD.TAG})
        return 5
    end
    queue[#queue + 1] = function()
        spawnLabel(label, layoutToWorld(x + w / 2, z + d - PLATFORM_MARGIN - LABEL_DEPTH / 2, top + 0.05), memo)
    end
    for i, f in ipairs(alive) do
        local px = x + w / 2 + ((i - 1) % cols - (cols - 1) / 2) * S
        local pz = z + PLATFORM_MARGIN + (math.floor((i - 1) / cols) + 0.5) * S
        queue[#queue + 1] = function() if f.obj ~= nil then moveModel(f.obj, onPlatformAt(f, px, pz)) end end
    end
    saveState()
end

-- Last step of an update. job = {warband, others, ignored, looks = member -> the item it was shown
-- as on the board, after = called once nothing stands on the board any more}, result = sortBoard's.
local function applyUpdate(job, result, player)
    local warband = job.warband
    busy = true
    setStatus("Updating " .. tostring(warband["warband-name"] or "Warband") .. "...")
    local members = resolveMembers(result.new)
    loadUnits(members, function(entriesByKey)
        local items, failed = memberItems(members, entriesByKey, warbandFaction(warband.models))
        -- A recruit keeps the look it had on the board.
        for _, it in ipairs(items) do
            local look = job.looks and job.looks[it.m]
            if look then it.e = look.e end
        end
        local updated, deleted, spawned = {}, {}, {}
        local writes = {}   -- of the matched ones, those with changes
        for _, p in ipairs(result.pairs) do writes[#writes + 1] = p end
        for _, p in ipairs(result.same) do if not unchanged(p.fig, p.m) then writes[#writes + 1] = p end end
        for _, p in ipairs(writes) do
            queue[#queue + 1] = function()
                local list = updated
                if p.fig.obj == nil then
                    list = deleted
                else
                    p.fig.obj.setName(nameBlock(p.m))
                    p.fig.obj.setDescription(describe(p.m))
                end
                list[#list + 1] = who(memberName(p.m), p.m["model-name"])
            end
        end
        queueGraveyard(warband, result.gone)
        if job.after then queue[#queue + 1] = job.after end
        queueWarband(warband, items)
        flushQueue(function()
            busy, updateText = false, ""
            local function names(list)
                local out = {}
                for _, f in ipairs(list) do out[#out + 1] = who(f.name, f.type) end
                return out
            end
            local function memberNames(list)
                local out = {}
                for _, m in ipairs(list) do out[#out + 1] = who(memberName(m), m["model-name"]) end
                return out
            end
            for _, it in ipairs(items) do spawned[#spawned + 1] = who(readName(it.name)) end
            local uncatalogued, notLoaded = {}, {}
            for _, mb in ipairs(failed) do
                if mb.hit then notLoaded[#notLoaded + 1] = mb.m
                else uncatalogued[#uncatalogued + 1] = tostring(mb.m["model-name"] or mb.m["model-id"]) end
            end
            report(player, {
                {"Updated", updated}, {"Spawned", spawned}, {"Left in Incoming", memberNames(result.waiting)},
                {"To the graveyard", names(result.gone)}, {"Kept, not in the export", names(result.kept)},
                {"Model deleted meanwhile", deleted}, {"Not in the catalog", uncatalogued},
                {"Could not download", memberNames(notLoaded)}, {"Other warband", names(job.others)},
                {"Not a warband model", names(job.ignored)},
            })
        end)
    end)
end

-- ============ COMPARISON BOARD: RULES ============
-- Where every model of an update stands. The board opens with suggestions; from then on only the
-- player's moves count, and only what is certain follows from them. That is worked out from
-- scratch after each move, so taking a move back also takes back what followed from it.
-- Pieces: figures (the player's models) and members of the export (shown as "incoming" models).
--   rules = {figs, ms, home, pins}
--   home[member] = the figure that is surely its model: nothing changed, or the same unique name
--   pins[member] = a figure (is that model), "recruit" or "incoming" (put back: stays there)
--   pins[figure] = "alive" (stays in the warband) or "grave"

-- One line of a description: its text without codes and symbol, and its colour if it is an item
-- ("[b][colour]symbol name[-][/b]", see describe); the detail lines under items have none.
local function readLine(line)
    if string.sub(line, 1, 4) == "[b][" then
        local space, stop = string.find(line, " ", 1, true), string.find(line, "[-]", 1, true)
        if space and stop then return string.sub(line, space + 1, stop - 1), string.sub(line, 5, 10) end
    end
    return line, nil
end

-- The items of a description (equipment, abilities, ...), names only.
local function itemsOf(desc)
    local list = {}
    for line in string.gmatch(desc, "[^\n]+") do
        local name, color = readLine(line)
        if color then list[#list + 1] = name end
    end
    return list
end

-- What list has that other hasn't (counting repeats).
local function without(list, other)
    local count, out = {}, {}
    for _, x in ipairs(other) do count[x] = (count[x] or 0) + 1 end
    for _, x in ipairs(list) do
        if (count[x] or 0) > 0 then count[x] = count[x] - 1 else out[#out + 1] = x end
    end
    return out
end

-- How likely figure f is member m: nil = no reason to think so. Same type or the same name of its
-- own, and something in common; two different names of their own are two people.
local function likeness(f, m)
    local name, kind = memberName(m), tostring(m["model-name"])
    local named, wasNamed = name ~= kind and name ~= "", f.name ~= f.type and f.name ~= ""
    -- A model renamed by hand (no type) may still have the member's name in it.
    local sameName = named and (f.name == name or (not f.type and string.find(f.name, name, 1, true) ~= nil))
    if named and wasNamed and not sameName then return nil end
    if not sameName and f.type ~= kind then return nil end
    local old, new = itemsOf(f.desc), itemsOf(describe(m))
    local common = #old - #without(old, new)
    if common == 0 and not sameName then return nil end
    return (sameName and 2 or 0) + (f.type == kind and 1 or 0) + common / math.max(#old, #new, 1)
end

-- The rules for matchFigures' result, with its pairs and further likely ones as suggestions.
local function newBoard(match)
    local rules = {figs = {}, ms = {}, home = {}, pins = {}}
    -- Of the open ones, a pair is suggested if neither side has another as likely partner. An
    -- unchanged model with an open twin is just as likely as that twin.
    local figs, ms = {}, {}
    for _, f in ipairs(match.figs) do figs[#figs + 1] = f end
    for _, m in ipairs(match.ms) do ms[#ms + 1] = m end
    for _, p in ipairs(match.pairs) do
        local twin = false
        for _, f in ipairs(match.figs) do twin = twin or twins(p.fig, f) end
        if p.exact and twin then figs[#figs + 1] = p.fig end
    end
    local score, used = {}, {}
    for i, f in ipairs(figs) do
        score[i] = {}
        for j, m in ipairs(ms) do score[i][j] = likeness(f, m) end
    end
    local function best(i, j)   -- nobody else is as likely for either of them
        for k in ipairs(ms) do
            if k ~= j and not used[ms[k]] and (score[i][k] or 0) >= score[i][j] then return false end
        end
        for k in ipairs(figs) do
            if k ~= i and not used[figs[k]] and (score[k][j] or 0) >= score[i][j] then return false end
        end
        return true
    end
    local again = true
    while again do
        again = false
        for i, f in ipairs(figs) do
            for j, m in ipairs(ms) do
                if score[i][j] and not used[f] and not used[m] and best(i, j) then
                    rules.pins[m], used[f], used[m], again = f, true, true, true
                end
            end
        end
    end
    -- Without a suggestion first: they need the player, so they get the first places.
    for _, want in ipairs({false, true}) do
        for _, f in ipairs(match.figs) do if (used[f] or false) == want then rules.figs[#rules.figs + 1] = f end end
        for _, m in ipairs(match.ms) do if (used[m] or false) == want then rules.ms[#rules.ms + 1] = m end end
    end
    for _, want in ipairs({false, true}) do
        for _, p in ipairs(match.pairs) do
            if (p.sure or false) == want then
                rules.figs[#rules.figs + 1], rules.ms[#rules.ms + 1] = p.fig, p.m
                if p.sure then rules.home[p.m] = p.fig else rules.pins[p.m] = p.fig end
            end
        end
    end
    return rules
end

-- The player put a piece somewhere: a member beside a figure, on "recruit" or "incoming"; a
-- figure on "alive" or "grave", or nil = back to where the rules put it.
local function placeOnBoard(rules, piece, where)
    local pins = rules.pins
    if type(where) == "table" then
        -- One member per model: the one that stood there goes back to Incoming.
        for _, m in ipairs(rules.ms) do
            if m ~= piece and pins[m] == where then pins[m] = "incoming" end
        end
        if pins[where] == "grave" then pins[where] = nil end
    elseif where == "grave" then
        for _, m in ipairs(rules.ms) do
            if pins[m] == piece then pins[m] = nil end
        end
    end
    pins[piece] = where
end

-- Works out where everything stands. Returns
--   at:      member -> a figure (beside that model), "incoming", "recruit" or "same" (surely
--            matched, it isn't shown); figure -> "alive", "same" (surely matched) or "grave"
--   pairs, same, new, waiting: the members: shown beside their model, surely matched ones (they
--            can have changes too), to spawn, undecided
--   gone, kept: the other figures: dead, and those the player keeps although nobody claims them
--   matches: the result is the warband of the export
local function sortBoard(rules)
    local pins, at, taken = rules.pins, {}, {}   -- taken: figure -> its member
    for _, m in ipairs(rules.ms) do
        at[m] = pins[m]
        if type(at[m]) == "table" then taken[at[m]] = m end
    end
    for _, f in ipairs(rules.figs) do at[f] = pins[f] == "grave" and "grave" or "alive" end
    local function isFree(f) return at[f] == "alive" and not taken[f] end

    -- Surely matched members keep their model (beside it if it has changes and the player moved it
    -- to Survivors to see them), or take a free twin of it if the player gave it to
    -- someone else or buried it. If there is none, they need a decision like any other.
    local r = {at = at, pairs = {}, same = {}, new = {}, waiting = {}, gone = {}, kept = {}}
    local function hold(m, f)
        at[m], taken[f] = "same", m
        r.same[#r.same + 1] = {fig = f, m = m}
    end
    for _, m in ipairs(rules.ms) do
        local f = rules.home[m]
        if not at[m] and f and isFree(f) then
            if pins[f] == "alive" and not unchanged(f, m) then at[m], taken[f] = f, m else hold(m, f) end
        end
    end
    for _, m in ipairs(rules.ms) do
        if not at[m] and rules.home[m] then
            for _, f in ipairs(rules.figs) do
                if not at[m] and isFree(f) and twins(f, rules.home[m]) then hold(m, f) end
            end
        end
        at[m] = at[m] or "incoming"
    end

    -- Only what is certain follows by itself. A last member and a last model of the same name and
    -- type are not: one may have died and the other joined, which only the player knows.
    local free = {}
    for _, f in ipairs(rules.figs) do if isFree(f) then free[#free + 1] = f end end
    local waiting = 0
    for _, m in ipairs(rules.ms) do if at[m] == "incoming" then waiting = waiting + 1 end end
    if waiting == 0 then
        -- Everyone in the export has a model or is new: who is left isn't in the warband any more.
        for _, f in ipairs(free) do if not pins[f] then at[f] = "grave" end end
    elseif #free == 0 then
        -- No model left that a waiting member could be.
        for _, m in ipairs(rules.ms) do if at[m] == "incoming" and not pins[m] then at[m] = "recruit" end end
    end

    -- An unchanged model stays with the others while a twin of it is still open (it could be
    -- either), or if the player put it there.
    for _, h in ipairs(r.same) do
        local open = pins[h.fig] == "alive"
        for _, f in ipairs(rules.figs) do open = open or (isFree(f) and twins(f, h.fig)) end
        if not open then at[h.fig] = "same" end
    end
    for _, m in ipairs(rules.ms) do
        if type(at[m]) == "table" then r.pairs[#r.pairs + 1] = {fig = at[m], m = m}
        elseif at[m] == "recruit" then r.new[#r.new + 1] = m
        elseif at[m] == "incoming" then r.waiting[#r.waiting + 1] = m end
    end
    for _, f in ipairs(rules.figs) do
        if at[f] == "grave" then r.gone[#r.gone + 1] = f
        elseif not taken[f] then r.kept[#r.kept + 1] = f end
    end
    r.taken = taken
    r.matches = #r.waiting == 0 and #r.kept == 0
    return r
end

-- ============ COMPARISON BOARD ============
-- A platform that shows a whole update before it happens: every change as a suggestion the player
-- can correct by moving models (rules: see COMPARISON BOARD: RULES). Nothing is written before
-- Done. Columns: Incoming | Compare, Survivors, New recruits | Graveyard and the buttons |
-- Matched, so an incoming model only goes right, then up or down. Incoming models are plain
-- copies from the catalog without a script; the player's own models stand in Survivors, each with
-- room for its incoming model beside it. Matched ones (unchanged, or the same unique name) need no
-- comparing, so they have no incoming model; a green name = it has changes, which show once it is
-- moved to Survivors. The platform is an object; names, frames and buttons are
-- the spawner's own UI drawn at the platform's height (buildXml), so the spawner is locked while
-- the board is open.
-- board = {
--   rules, r        newBoard and the latest sortBoard
--   warband, others, ignored
--   L, x, z         layout and place (layout units, see findSpot)
--   names           piece -> its name
--   items, objs     member -> its catalog item (none: not in the catalog) and its object
--   spot, slot      piece -> where it was last put; {section, number of its place there}
--   compare, was    the piece on Compare, and the pin it had before
--   renew           figure -> true: matched, with changes
--   texts, glowing  piece -> {gains, loses}; objects that are highlighted
--   wasLocked       the spawner was locked before
-- }
-- In a block of its own: Lua allows 200 local names per script, and only these are used outside.
local openBoard, restoreBoard
do

-- Everything an update can change, as short words: name, type, items, stats, keywords.
local function wordsOf(nick, desc)
    local name, kind = readName(nick)
    if not name then return itemsOf(desc) end   -- renamed by hand: only the description can be compared
    local words = {name}
    if kind ~= name then words[2] = kind end
    for _, x in ipairs(itemsOf(desc)) do words[#words + 1] = x end
    -- The nickname's last two lines (see nameBlock): "stat | stat | ..." and "KEYWORD, KEYWORD".
    local lines = {}
    for line in string.gmatch(nick, "[^\n]+") do lines[#lines + 1] = line end
    for part in string.gmatch(lines[3] or "", "[^|]+") do
        words[#words + 1] = string.gsub(string.gsub(string.gsub(part, "%[[%w%-/]+%]", ""), "^%s+", ""), "%s+$", "")
    end
    for part in string.gmatch(lines[4] or "", "[^,]+") do words[#words + 1] = string.gsub(part, "^%s+", "") end
    return words
end

-- What figure f would gain and lose as member m: two lists of words, cut to about fit characters.
local function changes(f, m, fit)
    local old, new = wordsOf(f.nick, f.desc), wordsOf(nameBlock(m), describe(m))
    if not readName(f.nick) then new = itemsOf(describe(m)) end
    local function short(list)
        local text = ""
        for i, x in ipairs(list) do
            if i > 1 and #text + #x > fit then return text .. " +" .. (#list - i + 1) end
            text = text .. (i > 1 and ", " or "") .. x
        end
        return text
    end
    return short(without(new, old)), short(without(old, new))
end

-- A name for a row: one line, without colour codes (names typed by players can have both).
local function plainName(fig)
    local name = string.gsub(string.gsub(who(fig.name, fig.type), "%[[%w%-/]+%]", ""), "\n.*", "")
    return name
end


-- Sections as {x, z, w, h} from the board's top left corner, z toward the player. n = how many
-- pieces the update has: waiting (undecided at the start), alive (changing models), same
-- (matched ones), ms (members that aren't matched). SPARE more fit for matched ones a
-- player moves about; droppedPiece refuses what doesn't fit.
local function boardLayout(n, S)
    local M, G, H = BOARD.MARGIN, BOARD.GAP, BOARD.HEAD
    local L = {S = S, T = math.max(2 * S + 0.2, 3.7), I = math.max(S, 2.4)}   -- T, I = width of a tile / an incoming cell
    local SPARE = 3
    local tiles = n.alive + 1
    local cols = tiles <= 3 and 1 or tiles <= 8 and 2 or tiles <= 15 and 3 or 4
    local rows, th = math.max(2, math.ceil(tiles / cols)), S + 1
    local inCols = math.max(1, math.ceil((n.waiting + 1) / rows))
    local top, band = M + H + S + 0.3 + G + H, rows * th
    local small = S + 0.5   -- a place with just a name under it
    L.tiles = rows * cols
    L.incoming = {x = M, z = top, w = inCols * (L.I + 0.2) - 0.2, h = band}
    L.alive = {x = M + L.incoming.w + G, z = top, w = cols * (L.T + 0.2) - 0.2, h = band}
    L.cmp = {x = L.alive.x, z = M + H, w = S + 0.4, h = S + 0.3}
    local recCols = math.floor(L.alive.w / S)
    L.recruit = {x = L.alive.x, z = top + band + G + H, w = L.alive.w, h = math.ceil((n.ms + SPARE) / recCols) * small}
    local perCol = math.floor(band / small)
    local function narrow(x, count, least)
        return {x = x, z = top, h = band, w = math.max(math.ceil(count / perCol) * S, least)}
    end
    L.grave = narrow(L.alive.x + L.alive.w + G, n.alive + SPARE, 3.6)
    L.same = narrow(L.grave.x + L.grave.w + 3 * G, math.max(n.same, 1), 2.4)
    L.graves = perCol * math.floor(L.grave.w / S)
    L.W, L.D = L.same.x + L.same.w + M, L.recruit.z + L.recruit.h + M
    -- Top left corner of place i of a section, and how a section fills up.
    function L.place(section, i)
        local b = L[section]
        if section == "alive" or section == "incoming" then
            local w = section == "alive" and L.T or L.I
            local across = section == "alive" and cols or inCols
            i = (i - 1) % (rows * across)   -- more than fit (a player took every pair apart): start over
            return {x = b.x + math.floor(i / rows) * (w + 0.2), z = b.z + i % rows * th}
        end
        local across = math.floor(b.w / S)
        return {x = b.x + (i - 1) % across * S, z = b.z + math.floor((i - 1) / across) * small}
    end
    -- Number of the tile at x, z (inside Survivors).
    function L.tileAt(x, z)
        local col = math.max(0, math.min(cols - 1, math.floor((x - L.alive.x) / (L.T + 0.2))))
        return col * rows + math.max(0, math.min(rows - 1, math.floor((z - L.alive.z) / th))) + 1
    end
    return L
end

-- Where a piece stands on the board (its middle).
local function spotOf(piece)
    local L, at = board.L, board.r.at[piece]
    local S = L.S
    if board.compare == piece then return L.cmp.x + L.cmp.w / 2, L.cmp.z + L.cmp.h / 2 end
    local slot = board.slot[type(at) == "table" and at or piece]
    local b = L.place(slot.section, slot.i)
    if type(at) == "table" then return b.x + S * 1.5 + 0.175, b.z + S / 2 + 0.08 end
    local wide = slot.section == "alive" or slot.section == "incoming"
    return b.x + S / 2 + (wide and 0.1 or 0), b.z + S / 2 + 0.08
end

-- An incoming model: the member's catalog model with its new name and rules (point at it to read
-- them), or a plain block if the catalog has none.
local function spawnIncoming(m, x, z)
    local it, memo = board.items[m], token .. "|board"
    local pos = layoutToWorld(board.x + x, board.z + z, platformTop() + SPAWN_HEIGHT)
    if it then
        board.objs[m] = spawnObjectJSON({
            json = string.sub(it.e.json, 1, -2) .. ',"Nickname":' .. JSON.encode(nameBlock(m)) .. ',"Description":'
                .. JSON.encode(describe(m)) .. ',"Memo":' .. JSON.encode(memo) .. ',"Tags":' .. JSON.encode({BOARD.TAG}) .. "}",
            position = pos, rotation = {it.e.rx or 0, self.getRotation().y, it.e.rz or 0}})
    else
        board.objs[m] = spawnObjectData({
            data = {Name = "BlockSquare", Nickname = nameBlock(m), Description = describe(m), Memo = memo, Tags = {BOARD.TAG},
                    Transform = {posX = pos.x, posY = pos.y, posZ = pos.z, rotX = 0, rotY = self.getRotation().y, rotZ = 0,
                                 scaleX = 1, scaleY = 1, scaleZ = 1},
                    ColorDiffuse = {r = 0.36, g = 0.52, b = 0.72}},
            position = pos,
            callback_function = function(obj)
                local size, scale = obj.getBoundsNormalized().size, obj.getScale()
                obj.setScale({scale.x / size.x, scale.y * 0.6 / size.y, scale.z / size.z})
            end})
    end
end

-- The change texts: every pair shows its own. With a piece on Compare, everything it could belong
-- to shows what that would change; those of the same name or type glow (none: all do).
local function boardTexts()
    for _, obj in ipairs(board.glowing) do
        if obj ~= nil then obj.highlightOff() end   -- destroyed objects compare equal to nil
    end
    board.texts, board.glowing = {}, {}
    for _, p in ipairs(board.r.pairs) do board.texts[p.fig] = {changes(p.fig, p.m, 30)} end
    local piece, at = board.compare, board.r.at
    if not piece then return end
    local others, related = {}, {}
    local function add(fig, m, other, obj, fit)
        board.texts[other] = {changes(fig, m, fit)}
        others[#others + 1] = obj
        if (fig.name ~= "" and fig.name == memberName(m)) or fig.type == tostring(m["model-name"]) then related[#related + 1] = obj end
    end
    if board.objs[piece] then   -- a member
        for _, f in ipairs(board.rules.figs) do
            if at[f] == "alive" then add(f, piece, f, f.obj, 30) end
        end
    else
        for _, m in ipairs(board.r.waiting) do add(piece, m, m, board.objs[m], 16) end
    end
    for _, obj in ipairs(#related > 0 and related or others) do
        obj.highlightOn(BOARD.GLOW)
        board.glowing[#board.glowing + 1] = obj
    end
end

-- After every move: works out where everything belongs and moves what isn't there. dropped = the
-- piece the player just let go of (always put straight into its place).
local function refreshBoard(dropped)
    local rules = board.rules
    for i = #rules.figs, 1, -1 do   -- a model deleted meanwhile
        local f = rules.figs[i]
        if f.obj == nil then
            table.remove(rules.figs, i)
            rules.pins[f] = nil
            for _, m in ipairs(rules.ms) do if rules.pins[m] == f then rules.pins[m] = nil end end
            if board.compare == f then board.compare = nil end
        end
    end
    local r = sortBoard(rules)
    board.r, board.renew = r, {}
    for _, p in ipairs(r.same) do board.renew[p.fig] = not unchanged(p.fig, p.m) end

    -- Places: a piece keeps its own while it stays in a section, new ones take the first free.
    for _, list in ipairs({rules.figs, rules.ms}) do
        local used = {}   -- "section:i"
        local function sectionOf(x)
            local a = r.at[x]
            if type(a) == "table" or (list == rules.ms and a == "same") then return nil end
            return a
        end
        for _, x in ipairs(list) do
            local slot, section = board.slot[x], sectionOf(x)
            if slot and slot.section ~= section then board.slot[x] = nil
            elseif slot then used[section .. ":" .. slot.i] = true end
        end
        for _, x in ipairs(list) do
            local section = sectionOf(x)
            if section and not board.slot[x] then
                local i = 1
                while used[section .. ":" .. i] do i = i + 1 end
                board.slot[x], used[section .. ":" .. i] = {section = section, i = i}, true
            end
        end
    end

    local function settle(piece, obj, move)
        local x, z = spotOf(piece)
        local last = board.spot[piece]
        if piece ~= dropped and last and last.x == x and last.z == z then return end
        if obj.held_by_color ~= nil then return end   -- in someone's hand: its drop decides
        board.spot[piece] = {x = x, z = z}
        move(x, z)
    end
    for _, m in ipairs(rules.ms) do
        if r.at[m] == "same" then   -- surely matched: nothing to compare
            if board.objs[m] ~= nil then board.objs[m].destruct() end
            board.objs[m], board.spot[m] = nil, nil
        elseif board.objs[m] == nil then   -- first time, or deleted by a player
            local x, z = spotOf(m)
            board.spot[m] = {x = x, z = z}
            spawnIncoming(m, x, z)
        else
            settle(m, board.objs[m], function(x, z)
                local p = layoutToWorld(board.x + x, board.z + z, platformTop() + SPAWN_HEIGHT)
                board.objs[m].setPositionSmooth({p.x, p.y, p.z}, false, true)
            end)
        end
    end
    for _, f in ipairs(rules.figs) do
        settle(f, f.obj, function(x, z) moveModel(f.obj, onPlatformAt(f, board.x + x, board.z + z)) end)
    end
    boardTexts()
    render()
end

-- Why Done would not end with the warband of the export, or nil if it would.
function boardWarning()
    local r, parts, unknown = board.r, {}, 0
    for _, m in ipairs(r.new) do if not board.items[m] then unknown = unknown + 1 end end
    if #r.waiting > 0 then parts[#parts + 1] = #r.waiting .. " left in Incoming" end
    if #r.kept > 0 then parts[#parts + 1] = #r.kept .. " survivor(s) not in the export" end
    if unknown > 0 then parts[#parts + 1] = unknown .. " recruit(s) not in the catalog" end
    return #parts > 0 and ("Doesn't match the export: " .. table.concat(parts, ", ")) or nil
end

-- Opens the board for job = {warband, others, ignored, match}.
function openBoard(job)
    busy = true
    local rules = newBoard(job.match)
    local members = resolveMembers(rules.ms)
    loadUnits(members, function(entriesByKey)
        local items = memberItems(members, entriesByKey, warbandFaction(job.warband.models))
        board = {rules = rules, warband = job.warband, others = job.others, ignored = job.ignored, names = {},
                 items = {}, objs = {}, spot = {}, slot = {}, texts = {}, glowing = {}, wasLocked = self.getLock()}
        local widest = 1
        for _, it in ipairs(items) do
            board.items[it.m] = it
            if not rules.home[it.m] or not unchanged(rules.home[it.m], it.m) then widest = math.max(widest, it.e.w or 0, it.e.d or 0) end
        end
        for _, m in ipairs(rules.ms) do board.names[m] = plainName({name = memberName(m), type = m["model-name"]}) end
        for _, f in ipairs(rules.figs) do
            board.names[f] = plainName(f)
            if f.obj ~= nil then widest = math.max(widest, footprint(f.obj)) end
        end
        local r = sortBoard(rules)
        local same = 0
        for _, f in ipairs(rules.figs) do if r.at[f] == "same" then same = same + 1 end end
        local L = boardLayout({waiting = #r.waiting, alive = #rules.figs - same, same = same, ms = #rules.ms - same},
            slotSize(widest))
        board.x, board.z = besideArea(L.W, L.D)
        blocks.board = {x = board.x, z = board.z, w = L.W, d = L.D}
        self.setLock(true)
        queue[#queue + 1] = function()
            spawnPlatform(layoutToWorld(board.x + L.W / 2, board.z + L.D / 2, platformTop() - PLATFORM_THICKNESS / 2), L.W, L.D,
                token .. "|board", {name = BOARD.NAME, tag = BOARD.TAG})
            return 5
        end
        flushQueue(function()
            busy = false
            board.L = L
            refreshBoard()
            saveState()
            setStatus("The board to the right shows the update: green is new, red is gone. Models matched by name are on its right. Move models to correct it, then press "
                .. "Done. Nothing changes before that.")
        end)
    end)
end

-- Ends the board. sendBack: every model returns to where it stood (else all but the dead;
-- the platform then stays until removeBoard, so the dead don't fall before they are moved).
local function removeBoard()
    for _, obj in ipairs(getAllObjects()) do
        if obj.hasTag(BOARD.TAG) and obj.memo == token .. "|board" then obj.destruct() end
    end
end

function closeBoard(sendBack)
    local b = board
    board = nil
    for _, obj in ipairs(b.glowing) do
        if obj ~= nil then obj.highlightOff() end
    end
    for _, f in ipairs(b.rules.figs) do
        if f.obj ~= nil and (sendBack or b.r.at[f] ~= "grave") then moveModel(f.obj, f.pos) end
    end
    for _, obj in pairs(b.objs) do
        if obj ~= nil then obj.destruct() end
    end
    self.setLock(b.wasLocked)
    blocks.board = nil
    if sendBack then removeBoard() end
    saveState()
    render()
    return b
end

-- After loading a game that was saved with the board open: the incoming models' data isn't saved,
-- so the board is cleared away and the player's models go back. data = what onSave wrote.
function restoreBoard(data)
    blocks.board = nil
    removeBoard()
    for _, f in ipairs(data.figs or {}) do
        local obj = getObjectFromGUID(f.g)
        if obj ~= nil then moveModel(obj, {x = f.x, y = f.y, z = f.z}) end
    end
    self.setLock(data.locked == true)
    saveState()
end

-- A model was let go somewhere. Off the board, or where it can't be, it goes back to its place.
local function droppedPiece(obj)
    local rules, L, at, guid = board.rules, board.L, board.r.at, obj.getGUID()
    local member, fig = nil, nil
    for _, m in ipairs(rules.ms) do if board.objs[m] ~= nil and board.objs[m].getGUID() == guid then member = m end end
    for _, f in ipairs(rules.figs) do if f.obj ~= nil and f.obj.getGUID() == guid then fig = f end end
    local piece = member or fig
    if not piece then return end

    local l, s = self.positionToLocal(obj.getPosition()), self.getScale()
    local ax, top = areaOrigin()
    local x, z = -l.x * s.x - ax - board.x, top + l.z * s.z - board.z
    local function over(b) return x >= b.x - 0.2 and x <= b.x + b.w + 0.2 and z >= b.z - 0.2 and z <= b.z + b.h + 0.2 end

    -- Leaving Compare gives a piece back the pin it had, unless it's placed below.
    local function leaveCompare()
        local was = board.was
        if type(was) == "table" then   -- the model it stood beside may be gone, dead or taken by now
            local free = board.r.at[was] == "alive"
            for _, m in ipairs(rules.ms) do free = free and rules.pins[m] ~= was end
            if not free then was = "incoming" end
        end
        if board.compare then rules.pins[board.compare] = was end
        board.compare, board.was = nil, nil
    end
    if over(L.cmp) then
        if board.compare ~= piece then
            leaveCompare()
            board.compare, board.was = piece, rules.pins[piece]
            if member then rules.pins[member] = "incoming" end   -- not decided while it's looked at
        end
    else
        if board.compare == piece then leaveCompare() end
        if member then
            if over(L.alive) then
                local tile = L.tileAt(x, z)
                for _, f in ipairs(rules.figs) do
                    local slot = board.slot[f]
                    if at[f] == "alive" and f.obj ~= nil and slot and slot.section == "alive" and slot.i == tile then
                        placeOnBoard(rules, member, f)
                    end
                end
            elseif over(L.recruit) then
                placeOnBoard(rules, member, "recruit")
            elseif over(L.incoming) and (at[member] ~= "incoming" or rules.pins[member]) then
                placeOnBoard(rules, member, "incoming")
            end
        elseif over(L.grave) or (over(L.alive) and at[fig] ~= "alive") then
            local where, n = over(L.grave) and "grave" or "alive", 0
            for _, f in ipairs(rules.figs) do if f ~= fig and at[f] == where then n = n + 1 end end
            if n < (where == "grave" and L.graves or L.tiles) then
                placeOnBoard(rules, fig, where)
            else
                setStatus("No room there.")
            end
        elseif over(L.same) then
            for _, m in ipairs(rules.ms) do
                if rules.home[m] == fig then   -- as at the start: with its own member
                    for _, other in ipairs(rules.ms) do
                        if other == m or rules.pins[other] == fig then rules.pins[other] = nil end
                    end
                    placeOnBoard(rules, fig, nil)
                end
            end
        end
    end
    refreshBoard(piece)
end

-- Every drop on the table arrives here, so without a board it costs nothing.
function onObjectDrop(player_color, obj)
    if not board or not board.L or busy or obj == nil then return end
    local ok, err = pcall(droppedPiece, obj)
    if not ok then setStatus("Error: " .. tostring(err)) end
end

function ACTIONS.boarddone(_, player)
    if not board or not notBusy() then return end
    refreshBoard()   -- something may have been deleted since the last move
    local r = board.r
    local b = closeBoard(false)
    applyUpdate({warband = b.warband, others = b.others, ignored = b.ignored, looks = b.items, after = removeBoard}, r, player)
end

-- The warning beside Done while the mouse is on it. The text is always in the panel, only hidden:
-- drawing the panel again would replace the button under the mouse.
local function showWarning(on)
    if board and board.L then pcall(function() self.UI.setAttribute("boardwarn", "active", on and "true" or "false") end) end
end
function ui_doneEnter() showWarning(true) end
function ui_doneExit() showWarning(false) end

function ACTIONS.boardcancel()
    if not board or not notBusy() then return end
    closeBoard(true)
    setStatus("Cancelled: nothing was changed, all models are back where they stood. The export is kept: press Update warband to "
        .. "start again.")
end

end   -- of the comparison board

function ACTIONS.updatego(_, player)
    if not notBusy() or not index or not blocks.update then return end
    if board then
        setStatus("Finish the comparison board first (Done or Cancel).")
        return
    end
    local warband = readExport(updateText)
    if not warband then
        updateText = ""
        setStatus("That isn't a complete Trench Companion export, so nothing was changed. There: Export Warband, export style "
            .. "\"TTS JSON\", Copy to Clipboard. Then paste all of it into the Update area.")
        return
    end
    local wname = tostring(warband["warband-name"] or "Warband")
    local ax, y0 = updateArea()
    local objects = figuresIn(ax, y0, UPD_W, UPD_D, true)
    if #objects == 0 then
        setStatus("No models in the Update area, so nothing was changed. Put the models of " .. wname
            .. " in, then press Update warband again.")
        return
    end
    local figures, renamed, others, ignored = readFigures(objects, warbandId(warband))
    -- Without this check an export for the wrong warband would spawn that whole warband.
    if #figures + #renamed == 0 then
        setStatus("No model in the Update area belongs to " .. wname .. ", so nothing was changed. Is it the right export?")
        return
    end

    busy = true
    setStatus("Updating " .. wname .. "...")
    -- Needed before matching: descriptions are compared, and must not lose their details.
    loadEquipment(function(loaded)
        busy = false
        if not loaded then
            setStatus("Could not load the equipment details, so nothing was changed. Try again in a moment.")
            return
        end
        local match = matchFigures(figures, warband.models)
        for _, f in ipairs(renamed) do match.figs[#match.figs + 1] = f end
        local changed = #match.figs + #match.ms
        for _, p in ipairs(match.pairs) do if not p.exact then changed = changed + 1 end end
        if changed == 0 then
            updateText = ""
            setStatus("Nothing to update: all " .. #match.pairs .. " models of " .. wname .. " are as in the export.")
            return
        end
        openBoard({warband = warband, others = others, ignored = ignored, match = match})
    end)
end

-- ============ SAVE / LOAD ============
-- Of an open board only what is needed to clear it away (see restoreBoard).
local function savedBoard()
    if not board then return nil end
    local figs = {}
    for _, f in ipairs(board.rules.figs) do
        if f.obj ~= nil then figs[#figs + 1] = {g = f.obj.getGUID(), x = f.pos.x, y = f.pos.y, z = f.pos.z} end
    end
    return {figs = figs, locked = board.wasLocked}
end

function onSave()
    return JSON.encode({token = token, blocks = blocks, f = sel.f, sub = sel.sub, extendOn = extendOn, extendF = extendF,
                        scriptsOn = scriptsOn, homebrewOn = homebrewOn, board = savedBoard()})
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
                blocks.board = nil
                -- The other objects may still be loading.
                if type(data.board) == "table" then Wait.frames(function() restoreBoard(data.board) end, 60) end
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
