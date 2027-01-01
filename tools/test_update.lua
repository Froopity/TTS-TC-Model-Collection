-- Offline test of "Update warband" in tts/spawner.lua (no TTS needed). Run from the repo folder:
--
--     lua tools/test_update.lua
--
-- Runs the real spawner script with stand-ins for the TTS functions it uses and the local
-- catalog, imports warbands, moves their models into the Update area and updates them. It checks
-- which models are matched, spawned and reported. It can't show how TTS itself behaves (real
-- scripts, dice, physics, XML UI): that is what tools/tts_spawner_test.py is for.

local passed, failed = 0, 0
local function check(name, ok, detail)
    if ok then passed = passed + 1 else failed = failed + 1 end
    print((ok and "PASS " or "FAIL ") .. name .. ((not ok and detail ~= nil) and ("  (" .. tostring(detail) .. ")") or ""))
end

-- ============ JSON (TTS has it built in) ============
JSON = {}
local ESC = {['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t"}
function JSON.encode(v)
    if type(v) == "string" then return '"' .. v:gsub('[%c"\\]', function(c) return ESC[c] or string.format("\\u%04x", c:byte()) end) .. '"' end
    if type(v) ~= "table" then return v == nil and "null" or tostring(v) end
    local out = {}
    if #v > 0 or next(v) == nil then
        for _, x in ipairs(v) do out[#out + 1] = JSON.encode(x) end
        return "[" .. table.concat(out, ",") .. "]"
    end
    for k, x in pairs(v) do out[#out + 1] = JSON.encode(tostring(k)) .. ":" .. JSON.encode(x) end
    return "{" .. table.concat(out, ",") .. "}"
end
function JSON.decode(s)
    local p = 1
    local function ws() p = s:find("[^ \t\r\n]", p) or #s + 1 end
    local value
    local function str()
        local out = {}
        p = p + 1
        while true do
            local a = s:find('["\\]', p) or error("open string")
            out[#out + 1] = s:sub(p, a - 1)
            if s:sub(a, a) == '"' then p = a + 1 return table.concat(out) end
            local c = s:sub(a + 1, a + 1)
            p = a + 2
            if c == "u" then
                out[#out + 1] = utf8.char(tonumber(s:sub(p, p + 3), 16))
                p = p + 4
            else out[#out + 1] = ({n = "\n", t = "\t", r = "\r", b = "\b", f = "\f"})[c] or c end
        end
    end
    function value()
        ws()
        local c = s:sub(p, p)
        if c == '"' then return str() end
        if c == "{" or c == "[" then
            local out, n, close = {}, 0, c == "{" and "}" or "]"
            p = p + 1
            ws()
            while s:sub(p, p) ~= close do
                local k
                if c == "{" then ws() k = str() ws() p = p + 1 else n = n + 1 k = n end
                out[k] = value()
                ws()
                if s:sub(p, p) == "," then p = p + 1 ws() elseif s:sub(p, p) ~= close then error("bad JSON at " .. p) end
            end
            p = p + 1
            return out
        end
        local word = s:match("^[%w%.%+%-]+", p) or error("bad JSON at " .. p)
        p = p + #word
        if word == "true" then return true elseif word == "false" then return false elseif word == "null" then return nil end
        return tonumber(word) or error("bad JSON word " .. word)
    end
    return value()
end

-- ============ TTS STAND-INS ============
local objects, guid, xml, chat, offline = {}, 0, "", {}, {}
local timers = {}
Wait = {frames = function(fn) timers[#timers + 1] = fn end, time = function() end}
local function settle()
    for _ = 1, 10000 do
        if #timers == 0 then return end
        table.remove(timers, 1)()
    end
    error("never finished")
end

function Vector(x, y, z) return {x = x, y = y, z = z} end
local function newObject(o)
    guid = guid + 1
    o.guid, o.tags = guid, {}
    o.getName = function() return o.nick or "" end
    o.setName = function(v) o.nick = v end
    o.getDescription = function() return o.desc or "" end
    o.setDescription = function(v) o.desc = v end
    o.getPosition = function() return Vector(o.pos.x, o.pos.y, o.pos.z) end
    o.highlightOn = function(c) o.glow = c end
    o.highlightOff = function() o.glow = nil end
    o.setPositionSmooth = function(v) o.pos = Vector(v[1], v[2], v[3]) end
    o.getGUID = function() return o.guid end
    o.getBounds = function() return {size = Vector(1.26, 1, 1.26)} end
    o.getTable = function(name) return name == "state" and o.state and JSON.decode(o.state) or nil end
    o.hasTag = function(t) return o.tags[t] == true end
    o.addTag = function(t) o.tags[t] = true end
    o.removeTag = function(t) o.tags[t] = nil end
    o.destruct = function() for i, x in ipairs(objects) do if x == o then table.remove(objects, i) end end end
    o.getScale = function() return Vector(1, 1, 1) end
    o.setScale = function() end
    o.getBoundsNormalized = function() return {size = Vector(1, 1, 1)} end
    o.TextTool = {setValue = function() end, setFontSize = function() end, setFontColor = function() end}
    objects[#objects + 1] = o
    return o
end
local function fromData(d, pos)
    pos = pos or Vector(d.Transform.posX, d.Transform.posY, d.Transform.posZ)
    local o = newObject({name = d.Name, nick = d.Nickname, desc = d.Description, memo = d.Memo, state = d.LuaScriptState, pos = pos})
    for _, t in ipairs(d.Tags or {}) do o.tags[t] = true end
    return o
end
function getObjectFromGUID(g) for _, o in ipairs(objects) do if o.guid == g then return o end end end
function getAllObjects() return {table.unpack(objects)} end
function spawnObjectJSON(p) return fromData(JSON.decode(p.json), p.position) end
function spawnObjectData(p)
    local o = fromData(p.data, p.position)
    if p.callback_function then p.callback_function(o) end
    return o
end
function spawnObject(p) p.callback_function(newObject({name = p.type, pos = p.position})) end
Physics = {cast = function() return {} end}
function printToColor(text, color) chat[#chat + 1] = color .. ": " .. text end
WebRequest = {get = function(url, done)
    local path = url:match("/main/([^?]+)")
    local f = not offline[path] and io.open(path, "rb")
    local text = f and f:read("a")
    if f then f:close() end
    Wait.frames(function() done(text and {text = text} or {is_error = true, error = "offline"}) end)
end}
self = {
    UI = {setAttribute = function(id, name, value) uiAttribute = id .. "." .. name .. "=" .. value end, setXml = function(x) xml = x end, setCustomAssets = function() end},
    getScale = function() return Vector(1.5, 1, 1.5) end,
    getRotation = function() return Vector(0, 0, 0) end,
    getLock = function() return self.locked == true end,
    setLock = function(v) self.locked = v end,
    getPosition = function() return Vector(0, 1, 0) end,
    positionToWorld = function(v) return Vector(v.x * 1.5, v.y + 1, v.z * 1.5) end,
    positionToLocal = function(v) return Vector(v.x / 1.5, v.y - 1, v.z / 1.5) end,
}

-- ============ HELPERS ============
local function member(name, kind, id, gear)
    return {name = name, kind = kind, id = id, gear = gear or {}}
end
local function yeoman(name, ...) return member(name, "Yeoman", "md_yeoman", {...}) end

-- A Trench Companion export (style "TTS JSON"), with the fields the spawner reads.
local function export(id, members, wname)
    local ms = {}
    for _, m in ipairs(members) do
        local gear = {}
        for _, g in ipairs(m.gear) do gear[#gear + 1] = {["equipment-name"] = g, ["equipment-type"] = "melee weapon", ["equipment-abilities"] = {}} end
        ms[#ms + 1] = {["model-id"] = m.id, ["model-name"] = m.kind, name = m.name, ["stat-move"] = '6"', ["stat-melee"] = "+0",
                       ["stat-ranged"] = "+0", ["stat-armour"] = "0", equipment = gear, abilities = {}, upgrades = {},
                       advancements = {}, injuries = {}, keywords = {{["keyword-name"] = "ELITE"}}}
    end
    return JSON.encode({["warband-name"] = wname or "Testers", ["warband-id"] = id, models = ms})
end

local function status()
    local a = xml:find('fontSize="26">', 1, true)
    return (xml:sub(a + 14, xml:find("</Text>", a, true) - 1):gsub("&quot;", '"'):gsub("&amp;", "&"))
end
local function blocksNow() return JSON.decode(onSave()).blocks end
local function figures(memo)   -- the players' models (not the board's incoming ones)
    local out = {}
    for _, o in ipairs(objects) do
        if o.name:sub(1, 7) == "Custom_" and not o.tags.TCM_Board_Piece and (not memo or o.memo == memo) then out[#out + 1] = o end
    end
    return out
end
local function named(name)
    local out = {}
    for _, o in ipairs(figures()) do if o.nick:find("☩☩ " .. name .. " ☩☩", 1, true) then out[#out + 1] = o end end
    return out
end
local function has(o, text) return o.desc:find(text, 1, true) ~= nil end
local function toArea(list)   -- the Update area's middle (the spawn area starts at x 7.23, y 1.5)
    local a = JSON.decode(onSave()).blocks.update
    for _, o in ipairs(list) do o.pos = Vector(-(7.23 + a.x + a.w / 2), 1, -(1.5 - a.z - a.d / 2)) end
end
local function snapshot()
    local out = {}
    for _, o in ipairs(objects) do out[#out + 1] = table.concat({o.guid, o.nick or "", o.desc or "", o.memo or "", o.pos.x, o.pos.z}, "|") end
    return table.concat(out, "\n")
end
local function import(c) ui_importText(nil, c) ui_importGo() settle() end
local function update(c)
    chat = {}
    ui_updateText(nil, c)
    ui_click({color = "Red"}, nil, "updatego")
    settle()
end
local function blocks()
    local n, b = 0, JSON.decode(onSave()).blocks
    for k in pairs(b) do if k ~= "update" then n = n + 1 end end
    return b, n
end
local function fresh()
    objects = {}
    ui_click(nil, nil, "clear")
    settle()
end

-- ============ PLAYING THE BOARD ============
local function press(id) ui_click({color = "Red"}, nil, id) settle() end
local function open() return blocksNow().board ~= nil end
-- What stands on the board by its place in the drawn sections: x, z from its top left corner.
local function onBoard(o)
    local b = blocksNow().board
    return -o.pos.x - 7.23 - b.x, 1.5 + o.pos.z - b.z
end
local function section(name)   -- top left corner of a section, from its drawn title
    local x, y, w, h = xml:match('<Text position="(%S+) (%S+) %S+" width="(%S+)" height="(%S+)"[^>]*color="#E0B050">' .. name .. "<")
    assert(x, "no section " .. name)
    local b = blocksNow().board
    return (x - w / 2) / 100 - 7.23 - b.x, 1.5 - (y + h / 2) / 100 - b.z + 0.5
end
local function put(o, x, z)   -- a player drops o at x, z of the board
    local b = blocksNow().board
    o.pos = Vector(-(7.23 + b.x + x), 5, -(1.5 - b.z - z))
    onObjectDrop("Red", o)
    settle()
end
local function apply(c) update(c) if open() then press("boarddone") end end
local function beside(m, model)   -- incoming model m stands beside a model
    local x, z = onBoard(m)
    local mx, mz = onBoard(model)
    return math.abs(z - mz) < 0.01 and x > mx and x - mx < 2.5
end
local function warned() local w = xml:match('id="boardwarn".-<Text[^>]*>(.-)</Text>') return w end
local function drop(o, name)
    local x, z = section(name)
    put(o, x + 0.8, z + 0.8)
end
local function dropBeside(o, model)   -- on the free spot beside a model in Survivors
    local x, z = onBoard(model)
    put(o, x + 1.6, z)
end
local function whereIs(o)
    local x, z = onBoard(o)
    local best, name = nil, nil
    for _, n in ipairs({"Incoming", "Compare", "Survivors", "New recruits", "Graveyard", "Matched"}) do
        local sx, sz = section(n)
        if x >= sx and z >= sz and (not best or sx + sz > best) then best, name = sx + sz, n end
    end
    return name
end
local function incoming(text)   -- the incoming models, or the one with this in its description
    local out = {}
    for _, o in ipairs(objects) do
        if o.memo and o.memo:find("|board", 1, true) and o.nick:find("☩☩", 1, true) and (not text or o.desc:find(text, 1, true)
            or o.nick:find(text, 1, true)) then out[#out + 1] = o end
    end
    return text and out[1] or out
end
local function glowing()
    local n = 0
    for _, o in ipairs(objects) do if o.glow then n = n + 1 end end
    return n
end
-- ============ TESTS ============
dofile("tts/spawner.lua")
onLoad("")
settle()
check("load: catalog loaded", status():find("loaded", 1, true), status())
ui_click(nil, nil, "update") ui_click(nil, nil, "extend")
settle()
check("area: shown, with box and button", xml:find('id="updateBox"', 1, true) and xml:find('id="updatego"', 1, true))
check("area: state is saved", JSON.decode(onSave()).blocks.update ~= nil)

-- The published table ends about 16" right of the hub's centre and 11" behind it.
local function frames()
    local out = {}
    for x, y, w, h in xml:gmatch('<Panel position="(%S+) (%S+) 0" width="(%S+)" height="(%S+)" raycastTarget="false" color="#E0B05018"') do
        out[#out + 1] = {l = (x - w / 2) / 100, r = (x + w / 2) / 100, near = (y - h / 2) / 100, far = (y + h / 2) / 100}
    end
    return out[1], out[2]
end
local ext, upd = frames()
check("area: Extend UI is on the table", ext.r < 16 and ext.far < 11, ext.r .. " / " .. ext.far)
check("area: Update is tall, below Extend UI and on the table", upd.far < ext.near and upd.l >= ext.l and upd.r <= ext.r
    and upd.far - upd.near > upd.r - upd.l, upd.l .. " / " .. upd.r)

-- Changed, new and removed members; other spawner, blank memo, other warband.
import(export(1, {yeoman("Ann", "Club"), yeoman("Bob", "Club"), yeoman("Cid", "Club"), yeoman("Dan", "Club"), yeoman("Eve", "Club")}))
check("import: five members", #figures() == 5, status())
local memo = figures()[1].memo
local ann, bob, cid, dan, eve = named("Ann")[1], named("Bob")[1], named("Cid")[1], named("Dan")[1], named("Eve")[1]
local new = export(1, {yeoman("Ann", "Sword"), yeoman("Bob", "Sword"), yeoman("Cid", "Sword"), yeoman("Dan", "Sword"), yeoman("Fay", "Sword")})

local before = snapshot()
update(new)
check("empty area: nothing changes", snapshot() == before and status():find("No models in", 1, true), status())
toArea({ann, bob, cid, dan, eve})
before = snapshot()
for name, bad in pairs({text = "hello", empty = "", ["broken JSON"] = "{oops", ["cut off"] = new:sub(1, 80), ["no members"] = '{"models":[]}'}) do
    update(bad)
    check("bad code (" .. name .. "): nothing changes", snapshot() == before and status():find("isn't a complete Trench Companion export", 1, true), status())
end
offline["config/equipment.json"] = true   -- already loaded by the import: must not matter
bob.memo, cid.memo, dan.memo = "", "othertoken|warband/1", memo:gsub("warband/1", "warband/2")
local state, pos = ann.state, ann.pos
before = snapshot()
update(new)
local function untouched(list) for _, o in ipairs(list) do if not has(o, "Club") or has(o, "Sword") then return false end end return true end
check("board: opens, nothing is written yet", open() and #incoming() == 2 and self.locked
    and untouched({ann, bob, cid, dan, eve}), status())
check("named: matched without comparing, with a green name", whereIs(ann) == "Matched" and whereIs(bob) == "Matched"
    and whereIs(cid) == "Matched" and incoming("Ann").nick == nil and xml:find('#8FD694">Ann (Yeoman)<', 1, true))
drop(ann, "Survivors")
check("named: moved to Survivors it shows its change", whereIs(ann) == "Survivors" and beside(incoming("Ann"), ann)
    and xml:find(">Sword<", 1, true) and xml:find(">Club<", 1, true) and not xml:find("Gains", 1, true))
drop(incoming("Ann"), "New recruits")
check("named: can be pulled apart", whereIs(incoming("Ann")) == "New recruits" and whereIs(ann) == "Survivors")
drop(ann, "Matched")
check("named: back on Matched it is matched again", whereIs(ann) == "Matched" and incoming("Ann").nick == nil and #incoming() == 2)
check("board: new ones wait while a model nobody claims is left", whereIs(incoming("Fay")) == "Incoming" and whereIs(eve) == "Survivors")
check("board: another warband's model isn't on it", dan.pos.y == 1)
check("warning: it doesn't match the export yet", warned() == "Doesn't match the export: 2 left in Incoming, 1 survivor(s) not in the export", warned())
ui_doneEnter() check("warning: shown on hover", uiAttribute == "boardwarn.active=true", uiAttribute)
ui_doneExit() check("warning: hidden again", uiAttribute == "boardwarn.active=false", uiAttribute)
drop(eve, "Graveyard")
check("board: with the dead one buried the others are recruits", whereIs(incoming("Fay")) == "New recruits" and whereIs(incoming("Dan")) == "New recruits")
check("warning: gone, it matches", not warned())
press("boarddone")
check("board: Done closes it", not open() and #incoming() == 0 and not self.locked)
offline = {}
check("update: changed equipment, same object, state and place", named("Ann")[1] == ann and has(ann, "Sword") and not has(ann, "Club")
    and ann.state == state and ann.pos.x == pos.x and ann.pos.y == pos.y and ann.pos.z == pos.z)
check("update: blank memo matched and left blank", has(bob, "Sword") and bob.memo == "")
check("update: other spawner's model matched, memo kept", has(cid, "Sword") and cid.memo == "othertoken|warband/1")
check("update: other warband's model left alone, the member spawned", has(dan, "Club") and #named("Dan") == 2, #named("Dan"))
check("update: removed member's model keeps its texts", named("Eve")[1] == eve and has(eve, "Club"))
check("update: new member spawned with the warband memo", #named("Fay") == 1 and named("Fay")[1].memo == memo)
check("update: nothing else spawned", #figures() == 7, #figures())
check("update: report", status() == "Updated: Ann (Yeoman), Bob (Yeoman), Cid (Yeoman). Spawned: Dan (Yeoman), Fay (Yeoman). "
    .. "To the graveyard: Eve (Yeoman). Other warband: Dan (Yeoman).", status())
local b, n = blocks()
local b1, b2 = b["warband/1"], b["warband/1#2"]
check("block key: both platforms and the graveyard recorded, no overlap", n == 3 and b["grave/1"] and b1 and b2 and (b1.x + b1.w <= b2.x or b2.x + b2.w <= b1.x
    or b1.z + b1.d <= b2.z or b2.z + b2.d <= b1.z), n)
import(new)
_, n = blocks()
check("block key: importing the warband again adds one", n == 4, n)

local function overlap(p, q)
    return p.x < q.x + q.w and q.x < p.x + p.w and p.z < q.z + q.d and q.z < p.z + p.d
end
local hits = 0
for k, p in pairs(blocks()) do if k ~= "update" and overlap(p, blocks().update) then hits = hits + 1 end end
check("area: platforms spawned while it's shown keep clear of it", hits == 0, hits)

-- A whole warband's platform, the area below it, then the platform for one new member.
fresh()
ui_click(nil, nil, "update")
local big = {}
for i = 1, 14 do big[i] = yeoman("Big" .. i, "Club") end
import(export(1, big))
ui_click(nil, nil, "update")
settle()
toArea(figures())
big[15] = yeoman("Big15", "Club")
apply(export(1, big))
local extra = blocks()["warband/1#2"]
check("area: a new member's platform is below it, not beside it", extra.x == 0
    and extra.z > blocks().update.z and not overlap(extra, blocks().update), 1.5 - extra.z - extra.d)

-- Several with the same name and type.
fresh()
check("area: Clear all keeps it", blocks().update ~= nil)
ui_click(nil, nil, "update")
import(export(1, {yeoman("Ann", "Club")}))
ui_click(nil, nil, "update")
settle()
local a = blocks().update
check("area: opened with a platform on the table it goes below that", a.x == 0 and not overlap(a, blocks()["warband/1"]))
fresh()
local same = {yeoman("Yeoman", "Club"), yeoman("Yeoman", "Axe"), yeoman("Yeoman", "Sword")}
import(export(1, same))
local y = named("Yeoman")
toArea(y)
update(export(1, {yeoman("Yeoman", "Sword"), yeoman("Yeoman", "Spear"), yeoman("Yeoman", "Club")}))
check("one changed: only that one has an incoming model, the others are in Matched", #incoming() == 1 and beside(incoming("Spear"), y[2])
    and whereIs(y[1]) == "Matched" and whereIs(y[3]) == "Matched" and not warned(), status())
press("boarddone")
check("one changed: updated, all back in place", #figures() == 3 and has(y[1], "Club") and has(y[2], "Spear") and has(y[3], "Sword")
    and y[1].pos.y == 1 and y[2].pos.y == 1, status())
before = snapshot()
update(export(1, {yeoman("Yeoman", "Sword"), yeoman("Yeoman", "Spear"), yeoman("Yeoman", "Club")}))
check("nothing changed: no board", not open() and snapshot() == before and status():find("Nothing to update", 1, true), status())

-- Case 1: two changed, nothing in common with the old gear: no suggestion. Club stays.
local two = export(1, {yeoman("Yeoman", "Club"), yeoman("Yeoman", "Mace"), yeoman("Yeoman", "Pike")})
local home2, home3 = y[2].pos, y[3].pos
update(two)
check("two changed: no reason for either: both wait", #incoming() == 2 and whereIs(y[2]) == "Survivors" and whereIs(y[3]) == "Survivors"
    and whereIs(y[1]) == "Matched" and whereIs(incoming("Mace")) == "Incoming" and whereIs(incoming("Pike")) == "Incoming", status())
check("incoming models carry the new name and rules, no script", has(incoming("Mace"), "Mace") and not incoming("Mace").state)
check("the board is drawn at platform height", xml:find(' %-1%d%d%.%d" width="[^"]+" height="[^"]+" id="boarddone"'))
drop(incoming("Mace"), "Compare")
check("compare: both glow and show the difference", glowing() == 2 and y[2].glow and y[3].glow and xml:find('#8FD694">Mace<', 1, true)
    and xml:find('#F09A8A">Spear<', 1, true) and xml:find('#F09A8A">Sword<', 1, true) and whereIs(incoming("Mace")) == "Compare")
drop(y[2], "Compare")
check("compare: a second model takes its place, the first goes back", whereIs(incoming("Mace")) == "Incoming" and whereIs(y[2]) == "Compare"
    and glowing() == 2 and incoming("Pike").glow)
drop(incoming("Pike"), "Compare")
check("compare: the player's model goes back too", whereIs(y[2]) == "Survivors")
dropBeside(incoming("Pike"), y[3])
check("compare: empty again, nothing glows", glowing() == 0 and not xml:find('#8FD694">Mace<', 1, true))
check("the other two are still the player's choice", whereIs(incoming("Mace")) == "Incoming" and whereIs(y[2]) == "Survivors")
drop(y[2], "Graveyard")
check("one buried: the last member is a recruit", whereIs(incoming("Mace")) == "New recruits")
drop(y[2], "Survivors")
check("dug up: the member waits again", whereIs(incoming("Mace")) == "Incoming")
drop(incoming("Mace"), "New recruits")
drop(incoming("Pike"), "Incoming")
check("take one back: only that one", whereIs(incoming("Pike")) == "Incoming" and whereIs(incoming("Mace")) == "New recruits")
press("boardcancel")
check("cancel: everything as before", snapshot() == before and not open() and glowing() == 0 and #incoming() == 0
    and xml:find("Your last export is kept", 1, true), status())
press("updatego")
check("cancel: Update warband starts again", open() and #incoming() == 2)
ui_updateText(nil, two)
press("updatego")
check("the board must be finished before another update", #incoming() == 2 and status():find("Finish the comparison board", 1, true), status())
dropBeside(incoming("Pike"), y[2])
dropBeside(incoming("Mace"), y[3])
press("boarddone")
check("two changed: updated, back in their places", has(y[2], "Pike") and has(y[3], "Mace") and #figures() == 3
    and y[2].pos.x == home2.x and y[2].pos.y == home2.y and y[3].pos.z == home3.z, status())

-- Suggestions come from what stayed the same.
fresh()
import(export(1, {yeoman("Yeoman", "Club", "Helmet"), yeoman("Yeoman", "Axe", "Shield")}))
y = named("Yeoman")
toArea(y)
update(export(1, {yeoman("Yeoman", "Axe", "Rifle"), yeoman("Yeoman", "Club", "Rope")}))
check("suggestion: by the gear they share", beside(incoming("Rope"), y[1]) and beside(incoming("Rifle"), y[2]) and not warned())
drop(incoming("Rope"), "New recruits")
check("suggestion pulled apart: that model is dead now", whereIs(y[1]) == "Graveyard" and not warned())
drop(y[1], "Survivors")
check("dug up: kept, with a warning", whereIs(y[1]) == "Survivors" and warned() == "Doesn't match the export: 1 survivor(s) not in the export", warned())
press("boarddone")
check("Done still works: kept with its old rules, reported", has(y[1], "Helmet") and y[1].pos.y == 1 and #figures() == 3
    and status():find("Kept, not in the export: Yeoman.", 1, true), status())

-- Wrong places; Done with members left over.
update(export(1, {yeoman("Yeoman", "Net"), yeoman("Yeoman", "Bow"), yeoman("Yeoman", "Whip")}))
local net = incoming("Net")
local nx, nz = onBoard(net)
drop(net, "Graveyard")
local ox, oz = onBoard(net)
check("an incoming model can't be buried: it goes back", math.abs(nx - ox) + math.abs(nz - oz) < 0.01)
put(y[1], -20, -20)
check("a model dropped off the board goes back", whereIs(y[1]) == "Survivors")
dropBeside(net, y[1])
press("boarddone")
check("Done with members in Incoming: they are left out and reported", has(y[1], "Net") and has(y[2], "Axe") and #figures() == 3
    and status():find("Left in Incoming: Yeoman x2.", 1, true), status())

-- An unchanged model on the board: buried, or changed after all.
fresh()
import(export(1, {yeoman("Ann", "Club"), yeoman("Bob", "Club")}))
ann, bob = named("Ann")[1], named("Bob")[1]
toArea({ann, bob})
update(export(1, {yeoman("Ann", "Club"), yeoman("Bob", "Axe")}))
check("unchanged: on the right, without an incoming model", whereIs(ann) == "Matched" and #incoming() == 0
    and not xml:find('#8FD694">Ann', 1, true) and xml:find('#8FD694">Bob', 1, true))
drop(ann, "Graveyard")
check("unchanged one buried: its member shows up as a recruit", whereIs(ann) == "Graveyard" and #incoming() == 1
    and whereIs(incoming("Ann")) == "New recruits" and not warned(), warned())
drop(ann, "Matched")
check("unchanged one brought back: as before", whereIs(ann) == "Matched" and #incoming() == 0)
drop(bob, "Survivors")
drop(ann, "Survivors")
dropBeside(incoming("Bob"), ann)
check("someone else on an unchanged model: its own member needs a place", beside(incoming("Bob"), ann) and #incoming() == 2
    and whereIs(incoming("Ann")) == "Incoming" and whereIs(bob) == "Survivors")
press("boardcancel")

-- Case 2: more models than members. Dice move with their model.
fresh()
import(export(1, {yeoman("Yeoman", "Club"), yeoman("Yeoman", "Axe")}))
y = named("Yeoman")
toArea(y)
y[1].state = '{"id":"m1"}'
y[1].addTag("TCM_Model")   -- the model script does this
local die = spawnObjectData({data = {Name = "Die_6", Memo = "m1"}, position = Vector(y[1].pos.x, 4, y[1].pos.z)})
die.type = "Dice"
update(export(1, {yeoman("Yeoman", "Net")}))
check("dice: moved onto the board with their model", die.pos.x == y[1].pos.x and die.pos.y > 5)
dropBeside(incoming("Net"), y[2])
check("more models: the other one goes to the graveyard", whereIs(y[1]) == "Graveyard" and die.pos.x == y[1].pos.x)
press("boarddone")
check("more models: the dead one keeps its rules, on a graveyard platform", has(y[2], "Net") and has(y[1], "Club") and #figures() == 2
    and status():find("To the graveyard: Yeoman.", 1, true) and blocks()["grave/1"] and die.pos.x == y[1].pos.x, status())
local function platforms(name) local k = 0 for _, o in ipairs(objects) do if o.nick == name then k = k + 1 end end return k end
check("more models: the board is gone, the graveyard is there", platforms("TC comparison board") == 0 and platforms("TC graveyard") == 1)
press("clear")
check("Clear all: graveyard platform gone, the dead model stays", platforms("TC graveyard") == 0 and #figures() == 2, #figures())
objects = {}

-- Case 5: renamed. Case 6: promoted under another name. Case 7: renamed by hand in TTS.
import(export(1, {yeoman("Yeoman", "Club"), yeoman("Bob", "Axe"), yeoman("Cid", "Bow")}))
y, bob, cid = named("Yeoman")[1], named("Bob")[1], named("Cid")[1]
toArea(figures())
cid.nick = "[b]Cid[/b] the\nBrave"
local lieutenant = function(name) return member(name, "Lieutenant", "md_lieutenant", {"Sword"}) end
update(export(1, {yeoman("Ismael", "Club"), lieutenant("Lieutenant"), yeoman("Cid", "Bow")}))
check("renamed: suggested by its gear, only the name differs", beside(incoming("Ismael"), y) and xml:find('#8FD694">Ismael<', 1, true))
check("renamed by hand: suggested by the name in it", beside(incoming("Cid"), cid) and xml:find(">Cid the<", 1, true))
check("another name and type: no suggestion", whereIs(incoming("(Lieutenant)")) == "Incoming" and whereIs(bob) == "Survivors")
dropBeside(incoming("(Lieutenant)"), bob)
check("terse difference: type, gear", xml:find('#8FD694">Lieutenant, Sword', 1, true) and xml:find('#F09A8A">Bob, Yeoman, Axe', 1, true))
press("boarddone")
check("renamed: each keeps its model, none spawned", #figures() == 3 and named("Ismael")[1] == y and named("Lieutenant")[1] == bob
    and named("Cid")[1] == cid, status())

-- Case 8: identical models, one changed; one removed.
for i = 1, 3 do
    fresh()
    objects = {}
    import(export(1, {yeoman("Yeoman", "Club"), yeoman("Yeoman", "Club"), yeoman("Yeoman", "Club")}))
    y = named("Yeoman")
    toArea(y)
    update(export(1, {yeoman("Yeoman", "Club"), yeoman("Yeoman", "Club"), yeoman("Yeoman", "Club", "Sword")}))
    if i == 1 then
        check("twins: all three could be it: no suggestion", whereIs(incoming("Sword")) == "Incoming" and whereIs(y[1]) == "Survivors"
            and whereIs(y[2]) == "Survivors" and whereIs(y[3]) == "Survivors" and #incoming() == 1)
    end
    dropBeside(incoming("Sword"), y[i])
    check("twins: the other two are unchanged now (" .. i .. ")", whereIs(y[i % 3 + 1]) == "Matched" and not warned(), warned())
    press("boarddone")
    local plain = 0
    for _, o in ipairs(y) do if not has(o, "Sword") then plain = plain + 1 end end
    check("twins: only the picked one changes, none dead (" .. i .. ")", has(y[i], "Sword") and plain == 2 and #figures() == 3
        and not blocks()["grave/1"], status())
end
apply(export(1, {yeoman("Yeoman", "Club", "Sword"), yeoman("Yeoman", "Club")}))
check("twins: one removed", blocks()["grave/1"] and status():find("To the graveyard: Yeoman.", 1, true), status())

-- A unit that isn't in the catalog: a block stands in for it.
fresh()
objects = {}
import(export(1, {yeoman("Ann", "Club")}))
ann = named("Ann")[1]
toArea({ann})
update(export(1, {member("Odd", "Oddity", "md_nosuchmodel", {"Sword"})}))
check("not in the catalog: a block stands in", incoming("Odd").name == "BlockSquare")
drop(incoming("Odd"), "New recruits")
check("not in the catalog: a recruit gets a warning", warned() == "Doesn't match the export: 1 recruit(s) not in the catalog", warned())
drop(incoming("Odd"), "Incoming")   -- Ann is back from the graveyard then
dropBeside(incoming("Odd"), ann)
press("boarddone")
check("not in the catalog: matched like any other", named("Odd")[1] == ann and #incoming() == 0, status())

-- An imported "?" stand-in (a tile, not a figure) is found in the Update area like any model.
fresh()
objects = {}
import(export(1, {yeoman("Ann", "Club"), member("Odd", "Oddity", "md_nosuchmodel", {"Club"})}))
local tile = named("Odd")[1]
check("stand-in: imported for an unknown unit", tile and tile.name == "Custom_Tile" and status():find("stands in: Oddity.", 1, true), status())
toArea(figures())
apply(export(1, {yeoman("Ann", "Club"), member("Odd", "Oddity", "md_nosuchmodel", {"Sword"})}))
check("stand-in: updated in place", tile and named("Odd")[1] == tile and #named("Odd") == 1 and has(tile, "Sword")
    and status() == "Updated: Odd (Oddity).", status())

-- Many models; saving and loading with the board open.
fresh()
objects = {}
local crowd, changed14 = {}, {}
for i = 1, 14 do crowd[i], changed14[i] = yeoman("Yeoman", "Gear" .. i), yeoman("Yeoman", "Net" .. i) end
import(export(1, crowd))
y = named("Yeoman")
toArea(y)
before = snapshot()
local function clashes(...)
    local places = {}
    for _, list in ipairs({...}) do
        for _, o in ipairs(list) do
            for _, p in ipairs(places) do if math.abs(p.x - o.pos.x) < 1.3 and math.abs(p.z - o.pos.z) < 1.3 then return true end end
            places[#places + 1] = o.pos
        end
    end
    return false
end
update(export(1, changed14))
check("14 undecided: none stand in each other", #incoming() == 14 and not clashes(y, incoming()))
hits = 0
for k, p in pairs(blocks()) do if k ~= "board" and overlap(p, blocks().board) then hits = hits + 1 end end
check("14 models: the board overlaps no platform and not the Update area", hits == 0, hits)
for i = 1, 9 do drop(incoming("Net" .. i .. "[") or incoming("Net" .. i), "New recruits") end
check("14 models: nine recruits have room", not clashes(y, incoming()))
local savedBoardState = onSave()
dofile("tts/spawner.lua")
onLoad(savedBoardState)
settle()
check("loading with an open board: closed, all models back", snapshot() == before and not open() and platforms("TC comparison board") == 0)
for i = 1, 14 do changed14[i] = yeoman("Yeoman", "Gear" .. i, "Rope") end
update(export(1, changed14))
check("14 changed: all suggested, room for all, matches", #incoming() == 14 and not clashes(y, incoming()) and not warned(), warned())
do
    local f = io.open(os.getenv("BOARD_XML") or "/dev/null", "w")
    f:write("<r>" .. xml .. "</r>")
    f:close()
end
press("boardcancel")
fresh()
objects = {}

-- An extra one when the others are unchanged.
fresh()
import(export(1, {yeoman("Yeoman", "Club"), yeoman("Yeoman", "Spear"), yeoman("Yeoman", "Sword")}))
toArea(figures())
apply(export(1, {yeoman("Yeoman", "Club"), yeoman("Yeoman", "Spear"), yeoman("Yeoman", "Sword"), yeoman("Yeoman", "Sword")}))
check("duplicates: an extra one is new when the others are unchanged", #figures() == 4, #figures())

-- The same name with another type.
fresh()
import(export(1, {yeoman("Ann", "Club"), yeoman("Bob", "Club")}))
toArea(figures())
ann, bob = named("Ann")[1], named("Bob")[1]
update(export(1, {lieutenant("Ann"), lieutenant("Bob"), member("Bob", "Trench Cleric", "md_trenchcleric")}))
check("promoted: the same unique name is matched", whereIs(ann) == "Matched" and incoming("Ann").nick == nil)
check("promoted: not when the name isn't unique", whereIs(bob) == "Survivors" and #incoming() == 2 and not beside(incoming("(Trench Cleric)"), bob))
press("boardcancel")

-- Not in the catalog, and downloads that fail.
fresh()
local odd = member("Odd", "Oddity", "md_nosuchmodel")
import(export(1, {yeoman("Ann", "Club")}))
ann = named("Ann")[1]
toArea({ann})
apply(export(1, {yeoman("Ann", "Axe"), odd}))
check("catalog: an unknown new member is reported", has(ann, "Axe") and status():find("Not in the catalog: Oddity", 1, true), status())
ann.nick = ann.nick:gsub("Ann", "Odd"):gsub("Yeoman", "Oddity")
apply(export(1, {member("Odd", "Oddity", "md_nosuchmodel", {"Sword"})}))
check("catalog: an unknown member with a model is updated", has(ann, "Sword") and status() == "Updated: Odd (Oddity).", status())
offline["catalog/units/new-antioch/combat-engineer.txt"] = true
apply(export(1, {odd, member("Eng", "Combat Engineer", "md_combatengineer")}))
check("download: a failed one is reported, not dropped", status():find("Could not download: Eng", 1, true), status())
offline = {}
check("busy: cleared after all that", not xml:find("Still busy", 1, true))

-- Models that don't belong here; a long report.
before = snapshot()
update(export(9, {yeoman("Ann", "Axe")}))
check("wrong warband: nothing changes", snapshot() == before and status():find("belongs to Testers", 1, true), status())
local many = {}
for i = 1, 14 do many[i] = yeoman("Member with a long name " .. i, "Club") end
fresh()
import(export(1, many))
toArea(figures())
for i = 1, 14 do many[i].gear = {"Sword"} end
apply(export(1, many))
check("report: long ones go to the chat", status() == "Updated: 14. The names are in the chat." and #chat == 1
    and chat[1]:find("Red: ", 1, true) == 1 and chat[1]:find("long name 14", 1, true), status())

-- Without the equipment table descriptions would lose their details.
offline["config/equipment.json"] = true
local saved = onSave()
dofile("tts/spawner.lua")
onLoad(saved)
settle()
before = snapshot()
update(export(1, {yeoman("Member with a long name 1", "Sword")}))
check("equipment not loaded: nothing changes", snapshot() == before and status():find("equipment details", 1, true), status())

-- ============ COMPARISON BOARD: RULES ============
-- The exports in tests/, played as moves on the board. The rules are local functions, so the script
-- is loaded with a line behind it that hands them out.
offline = {}
objects = {}
local function readFile(path) local f = assert(io.open(path, "rb")) local text = f:read("a") f:close() return text end
local R = assert(load(readFile("tts/spawner.lua") .. "\nreturn {decode = readExport, read = readFigures, match = matchFigures, "
    .. "new = newBoard, place = placeOnBoard, sort = sortBoard}", "@tts/spawner.lua"))()
onLoad("")
settle()
import(readFile("tests/00-base.txt"))
local baseObjects = figures()

-- A board for an export: b, its result r (refreshed by move), and pieces by name or gear.
local function board(file, text)
    local warband = R.decode(text or readFile("tests/" .. file .. ".txt"))
    local figs, renamed = R.read(baseObjects, "update-test")
    local match = R.match(figs, warband.models)
    for _, f in ipairs(renamed) do match.figs[#match.figs + 1] = f end
    local B = {b = R.new(match), match = match}
    B.r = R.sort(B.b)
    function B.move(piece, where) R.place(B.b, assert(piece), where) B.r = R.sort(B.b) end
    function B.at(piece) return B.r.at[piece] end
    function B.fig(gear, nth)
        for _, f in ipairs(B.b.figs) do
            if f.desc:find(gear, 1, true) then
                nth = (nth or 1) - 1
                if nth == 0 then return f end
            end
        end
    end
    return B
end

local function memberNameOf(m) return m.name end
local function pairOf(B, f) for _, p in ipairs(B.r.pairs) do if p.fig == f then return p.m end end end
local B = board("01-several-changed")
check("exports 1: both Yeomen suggested by the gun they kept", #B.r.pairs == 2 and B.r.matches and #B.r.same == 8
    and pairOf(B, B.fig("Flamethrower")).equipment[1]["equipment-name"] == "Flamethrower")
local flame, shotgun = B.fig("Flamethrower"), B.fig("Automatic Shotgun")
local m1, m2 = pairOf(B, flame), pairOf(B, shotgun)
B.move(m1, shotgun)
check("exports 1: on the other's model: that one is sent back, nothing else follows", B.at(m1) == shotgun and B.at(m2) == "incoming"
    and B.at(flame) == "alive" and not B.r.matches)
B.move(m2, "recruit")
check("exports 1: A replaced, B new, the other dead", B.at(flame) == "grave" and B.r.matches and #B.r.new == 1 and #B.r.gone == 1)

B = board("02-more-models-than-members")
check("exports 2: the survivor suggested, the other dead", B.at(B.fig("Automatic Shotgun")) == "grave" and pairOf(B, B.fig("Flamethrower")) and B.r.matches)
B = board("03-more-members-than-models")
check("exports 3: two suggested, the third is a recruit", #B.r.pairs == 2 and #B.r.new == 1 and #B.r.gone == 0 and B.r.matches)
B = board("04-promoted-name-not-unique")
check("exports 4: the promoted Ismael suggested by his gun", #B.r.pairs == 2 and pairOf(B, B.fig("Submachine Gun"))["model-name"] == "Lieutenant")
B = board("05-renamed")
check("exports 5: the renamed engineer suggested", #B.r.pairs == 1 and memberNameOf(B.r.pairs[1].m) == "Agnes" and B.r.matches)
B = board("06-renamed-and-promoted")
check("exports 6: no suggestion", #B.r.pairs == 0 and #B.r.waiting == 1 and #B.r.kept == 1 and not B.r.matches)
local bobObject = named("Bob")[1]
local bobName = bobObject.nick
bobObject.nick = "Big Bob"
B = board("07-renamed-by-hand")
check("exports 7: the model renamed by hand suggested", #B.r.pairs == 1 and B.r.pairs[1].fig.obj == bobObject)
bobObject.nick = bobName
B = board("08a-identical-one-changed")
check("exports 8a: either twin could be it: no suggestion", #B.r.pairs == 0 and #B.r.waiting == 1 and #B.r.same == 9)
B.move(B.r.waiting[1], B.fig("Reinforced Armour", 2))
check("exports 8a: placed: the other twin is the unchanged one", #B.r.pairs == 1 and #B.r.same == 9 and B.r.matches
    and B.at(B.fig("Reinforced Armour", 1)) == "same")
B = board("08b-identical-one-removed")
check("exports 8b: one dead, nothing to ask", #B.r.gone == 1 and B.r.matches and #B.r.same == 9)
B = board("09-dead-and-recruited")
check("exports 9: suggested or waiting, never done silently", #B.r.pairs + #B.r.waiting == 1)

-- Random moves on a board with everything at once: whatever a player does, every piece has one
-- place, the player's own choices hold, and Done accounts for every member and model once.
math.randomseed(7)
local bad = nil
for round = 1, 300 do
    local files = {"01-several-changed", "02-more-models-than-members", "03-more-members-than-models",
                   "04-promoted-name-not-unique", "08a-identical-one-changed"}
    B = board(files[round % #files + 1])
    for _ = 1, 12 do
        local piece, where
        if math.random() < 0.7 then
            piece = B.b.ms[math.random(#B.b.ms)]
            where = ({"recruit", "incoming", B.b.figs[math.random(#B.b.figs)]})[math.random(3)]
        else
            piece, where = B.b.figs[math.random(#B.b.figs)], math.random() < 0.5 and "alive" or "grave"
        end
        B.move(piece, where)
        if B.at(piece) ~= where and not (where == "alive" and B.at(piece) == "same") then bad = "the last move doesn't hold" end
        local seen, count = {}, 0
        for _, list in ipairs({B.r.pairs, B.r.same}) do
            for _, p in ipairs(list) do
                if seen[p.fig] or seen[p.m] or B.at(p.fig) == "grave" then bad = "a model or member used twice, or a dead one" end
                seen[p.fig], seen[p.m], count = true, true, count + 2
            end
        end
        for _, list in ipairs({B.r.new, B.r.waiting, B.r.gone, B.r.kept}) do
            for _, x in ipairs(list) do
                if seen[x] then bad = "in two lists" end
                seen[x], count = true, count + 1
            end
        end
        if count ~= #B.b.ms + #B.b.figs then bad = "a piece is missing" end
        if B.r.matches ~= (#B.r.waiting == 0 and #B.r.kept == 0) then bad = "matches is wrong" end
        for x, pin in pairs(B.b.pins) do
            if B.at(x) ~= pin then bad = "an earlier choice was overruled" end
        end
    end
end
check("board: 3600 random moves keep every rule", not bad, bad)

print("\n" .. passed .. " passed, " .. failed .. " failed")
os.exit(failed == 0 and 0 or 1)
