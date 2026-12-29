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
    UI = {setXml = function(x) xml = x end, setCustomAssets = function() end},
    getScale = function() return Vector(1.5, 1, 1.5) end,
    getRotation = function() return Vector(0, 0, 0) end,
    getPosition = function() return Vector(0, 1, 0) end,
    positionToWorld = function(v) return Vector(v.x * 1.5, v.y + 1, v.z * 1.5) end,
    positionToLocal = function(v) return Vector(v.x / 1.5, v.y - 1, v.z / 1.5) end,
}

-- ============ HELPERS ============
local function member(name, kind, id, gear)
    return {name = name, kind = kind, id = id, gear = gear or {}}
end
local function yeoman(name, ...) return member(name, "Yeoman", "md_yeoman", {...}) end

-- What docs/index.html makes from an export.
local function code(id, members, wname)
    local s, at = {}, {}
    local function idx(x)
        if not at[x] then at[x] = #s s[#s + 1] = x end
        return at[x]
    end
    local ms = {}
    for _, m in ipairs(members) do
        local gear = {}
        for _, g in ipairs(m.gear) do gear[#gear + 1] = {idx(g), idx("melee weapon")} end
        ms[#ms + 1] = {idx(m.id), idx(m.kind), idx(m.name), idx('6"'), idx("+0"), idx("+0"), idx("0"), gear, {}, {}, {}, {}, {idx("ELITE")}}
    end
    return "TCM1" .. JSON.encode({n = wname or "Testers", i = id, s = s, m = ms})
end

local function status()
    local a = xml:find('fontSize="26">', 1, true)
    return (xml:sub(a + 14, xml:find("</Text>", a, true) - 1):gsub("&quot;", '"'):gsub("&amp;", "&"))
end
local function figures(memo)
    local out = {}
    for _, o in ipairs(objects) do
        if o.name:sub(1, 7) == "Custom_" and (not memo or o.memo == memo) then out[#out + 1] = o end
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
-- The Match models questions. A row's mark has the colour its model glows in.
local function asks() return xml:match(">Match models %((.-)%)<") end
local function press(id) ui_click({color = "Red"}, nil, id) settle() end
local function answer(what) press("match" .. what .. ":" .. asks():match("^%d+")) end
local function rowOf(o)
    local want = o.glow and string.format("#%02X%02X%02X", math.floor(o.glow[1] * 255), math.floor(o.glow[2] * 255), math.floor(o.glow[3] * 255))
    local at = want and xml:find('color="' .. want .. '"', 1, true)
    return at and xml:match('id="matchpick:(%d+:%d+)"', at)
end
local function pick(o) press("matchpick:" .. (rowOf(o) or error("no row for this model"))) end
local function glowing()
    local n = 0
    for _, o in ipairs(objects) do if o.glow then n = n + 1 end end
    return n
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
import(code(1, {yeoman("Ann", "Club"), yeoman("Bob", "Club"), yeoman("Cid", "Club"), yeoman("Dan", "Club"), yeoman("Eve", "Club")}))
check("import: five members", #figures() == 5, status())
local memo = figures()[1].memo
local ann, bob, cid, dan, eve = named("Ann")[1], named("Bob")[1], named("Cid")[1], named("Dan")[1], named("Eve")[1]
local new = code(1, {yeoman("Ann", "Sword"), yeoman("Bob", "Sword"), yeoman("Cid", "Sword"), yeoman("Dan", "Sword"), yeoman("Fay", "Sword")})

local before = snapshot()
update(new)
check("empty area: nothing changes", snapshot() == before and status():find("No models in", 1, true), status())
toArea({ann, bob, cid, dan, eve})
before = snapshot()
for name, bad in pairs({text = "hello", empty = "", ["broken JSON"] = "TCM1{oops", ["cut off"] = new:sub(1, 80), ["no members"] = 'TCM1{"s":[],"m":[]}'}) do
    update(bad)
    check("bad code (" .. name .. "): nothing changes", snapshot() == before and status():find("isn't a warband code", 1, true), status())
end
offline["config/equipment.json"] = true   -- already loaded by the import: must not matter
bob.memo, cid.memo, dan.memo = "", "othertoken|warband/1", memo:gsub("warband/1", "warband/2")
local state, pos = ann.state, ann.pos
before = snapshot()
update(new)
check("match: a new member and an unmatched model: asks, nothing changed yet", asks() == "1 of 2" and snapshot() == before, status())
answer("rest")
check("match: the rest as new ends it", not asks() and glowing() == 0)
offline = {}
check("update: changed equipment, same object and state", named("Ann")[1] == ann and has(ann, "Sword") and not has(ann, "Club")
    and ann.state == state and ann.pos == pos)
check("update: blank memo matched and left blank", has(bob, "Sword") and bob.memo == "")
check("update: other spawner's model matched, memo kept", has(cid, "Sword") and cid.memo == "othertoken|warband/1")
check("update: other warband's model left alone, the member spawned", has(dan, "Club") and #named("Dan") == 2, #named("Dan"))
check("update: removed member's model stays as it is", named("Eve")[1] == eve and has(eve, "Club"))
check("update: new member spawned with the warband memo", #named("Fay") == 1 and named("Fay")[1].memo == memo)
check("update: nothing else spawned", #figures() == 7, #figures())
check("update: report", status() == "Updated: Ann (Yeoman), Bob (Yeoman), Cid (Yeoman). Spawned: Dan (Yeoman), Fay (Yeoman). "
    .. "Not in the code: Eve (Yeoman). Other warband: Dan (Yeoman).", status())
local b, n = blocks()
local b1, b2 = b["warband/1"], b["warband/1#2"]
check("block key: both platforms recorded, no overlap", n == 2 and b1 and b2 and (b1.x + b1.w <= b2.x or b2.x + b2.w <= b1.x
    or b1.z + b1.d <= b2.z or b2.z + b2.d <= b1.z), n)
import(new)
_, n = blocks()
check("block key: importing the warband again adds a third", n == 3, n)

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
import(code(1, big))
ui_click(nil, nil, "update")
settle()
toArea(figures())
big[15] = yeoman("Big15", "Club")
update(code(1, big))
local extra = blocks()["warband/1#2"]
check("area: a new member's platform is below it, not beside it", extra.x == 0
    and extra.z > blocks().update.z and not overlap(extra, blocks().update), 1.5 - extra.z - extra.d)

-- Several with the same name and type.
fresh()
check("area: Clear all keeps it", blocks().update ~= nil)
ui_click(nil, nil, "update")
import(code(1, {yeoman("Ann", "Club")}))
ui_click(nil, nil, "update")
settle()
local a = blocks().update
check("area: opened with a platform on the table it goes below that", a.x == 0 and not overlap(a, blocks()["warband/1"]))
fresh()
local same = {yeoman("Yeoman", "Club"), yeoman("Yeoman", "Axe"), yeoman("Yeoman", "Sword")}
import(code(1, same))
local y = named("Yeoman")
toArea(y)
update(code(1, {yeoman("Yeoman", "Sword"), yeoman("Yeoman", "Spear"), yeoman("Yeoman", "Club")}))
check("duplicates: unchanged ones pair, the last one left is the changed one", #figures() == 3 and has(y[1], "Club")
    and has(y[2], "Spear") and has(y[3], "Sword"), status())
check("duplicates: that guess is in the report", status():find("assumed the same model: Yeoman.", 1, true), status())

-- Case 1: two changed. y has Club, Spear, Sword; Club stays.
local two = code(1, {yeoman("Yeoman", "Club"), yeoman("Yeoman", "Mace"), yeoman("Yeoman", "Pike")})
before = snapshot()
update(two)
check("two changed: asks with both models, each in its own colour", asks() == "1 of 2" and glowing() == 2 and not y[1].glow
    and rowOf(y[2]) ~= rowOf(y[3]), asks())
check("two changed: the rows show what would change", xml:find(">Gains Mace<", 1, true)
    and xml:find(">Loses Spear<", 1, true) and xml:find(">Loses Sword<", 1, true))
check("two changed: the member's stats, keywords and equipment are shown", xml:find(">6&quot; | Mel. +0D | Ran. +0D | Arm. 0<", 1, true)
    and xml:find(">ELITE<", 1, true) and xml:find(">Mace<", 1, true) and not xml:find(">Pike<", 1, true))
check("two changed: nothing changes while asking", snapshot() == before)
press("matchcancel")
check("cancel: nothing changed, nothing glows, code kept", snapshot() == before and not asks() and glowing() == 0
    and xml:find("Your last code is kept", 1, true), status())
press("updatego")
check("cancel: Update warband starts again", asks() == "1 of 2", asks())
press("settings")
check("other icons end the questions", not asks() and glowing() == 0 and snapshot() == before and xml:find("Model scripts", 1, true))
press("settings")
press("updatego")
local row = "matchpick:" .. rowOf(y[3])
press(row)
check("two changed: the second one follows from the first", not asks() and has(y[2], "Pike") and has(y[3], "Mace")
    and #figures() == 3, status())
press(row)
check("a late click does nothing", not asks() and has(y[3], "Mace"))

-- Skip, Back and double clicks.
local three = code(1, {yeoman("Yeoman", "Axe"), yeoman("Yeoman", "Bow"), yeoman("Yeoman", "Whip")})
before = snapshot()
update(three)
ui_click(nil, nil, "matchskip:1") ui_click(nil, nil, "matchskip:1")
settle()
check("a double click answers one question", asks() == "2 of 3", asks())
answer("back")
check("back: asks the first again", asks() == "1 of 3" and glowing() == 3, asks())
pick(y[1])
check("a picked model isn't offered again", asks() == "2 of 3" and not y[1].glow and glowing() == 2, asks())
answer("back")
check("back: a picked model is offered again", y[1].glow ~= nil and glowing() == 3)
answer("skip") answer("skip") answer("skip")
check("skip: nothing changed or spawned, reported", snapshot() == before and status():find("Skipped: Yeoman x3.", 1, true), status())

-- Case 2: more models than members. Case 3: more members than models.
update(code(1, {yeoman("Yeoman", "Net")}))
pick(y[2])
check("more models: only the picked one changes", has(y[2], "Net") and has(y[1], "Club") and has(y[3], "Mace") and #figures() == 3
    and status():find("Not in the code: Yeoman x2.", 1, true), status())
fresh()
import(code(1, {yeoman("Yeoman", "Club")}))
y = named("Yeoman")
toArea(y)
update(code(1, {yeoman("Yeoman", "Axe"), yeoman("Yeoman", "Bow")}))
pick(y[1])
check("more members: the picked one is updated, the other spawned", has(y[1], "Axe") and #figures() == 2, status())
fresh()
import(code(1, {yeoman("Yeoman", "Club")}))
y = named("Yeoman")
toArea(y)
update(code(1, {yeoman("Yeoman", "Axe"), yeoman("Yeoman", "Bow")}))
answer("new")
check("more members: first one new, the other gets the model", has(y[1], "Bow") and #figures() == 2, status())
fresh()
import(code(1, {yeoman("Yeoman", "Club")}))
y = named("Yeoman")
toArea(y)
update(code(1, {yeoman("Yeoman", "Axe"), yeoman("Yeoman", "Bow")}))
answer("skip")
check("skip: the next of the same kind is still asked", asks() == "2 of 2" and y[1].glow ~= nil, asks())
press("matchcancel")

-- Case 5: renamed. Case 6: renamed and promoted. Case 7: renamed by hand in TTS.
fresh()
import(code(1, {yeoman("Yeoman", "Club"), yeoman("Bob", "Club"), yeoman("Cid", "Club")}))
y, bob, cid = named("Yeoman")[1], named("Bob")[1], named("Cid")[1]
toArea(figures())
cid.nick = "[b]Cid[/b] the\nBrave"
update(code(1, {yeoman("Ismael", "Club"), member("Lieutenant", "Lieutenant", "md_lieutenant", {"Sword"}), yeoman("Cid", "Club")}))
check("renamed: all unmatched models are offered", asks() == "1 of 3" and glowing() == 3 and xml:find(">Cid the<", 1, true), asks())
check("renamed: same equipment is said so", xml:find("Same equipment and abilities", 1, true))
pick(y) pick(bob) pick(cid)
check("renamed: each keeps its model, none spawned", #figures() == 3 and named("Ismael")[1] == y and named("Lieutenant")[1] == bob
    and named("Cid")[1] == cid, status())
cid.nick = "Cid"
toArea({cid})
bob.pos, y.pos = Vector(50, 1, 50), Vector(50, 1, 50)
update(code(1, {yeoman("Cid", "Axe")}))
check("renamed by hand: enough to know the warband", asks() == "1 of 1", status())
pick(cid)
check("renamed by hand: gets its name back", named("Cid")[1] == cid and has(cid, "Axe"))

-- Case 8: identical models, one changed.
fresh()
import(code(1, {yeoman("Yeoman", "Club"), yeoman("Yeoman", "Club"), yeoman("Yeoman", "Club")}))
y = named("Yeoman")
toArea(y)
local twinCode = code(1, {yeoman("Yeoman", "Club"), yeoman("Yeoman", "Club"), yeoman("Yeoman", "Sword")})
for i = 1, 3 do
    update(twinCode)
    check("twins: all three are offered (" .. i .. ")", asks() == "1 of 1" and glowing() == 3, status())
    pick(y[i])
    local clubs = 0
    for _, o in ipairs(y) do if has(o, "Club") then clubs = clubs + 1 end end
    check("twins: only the picked one changes (" .. i .. ")", has(y[i], "Sword") and clubs == 2 and #figures() == 3, status())
    y[i].desc = y[i % 3 + 1].desc
end
update(code(1, {yeoman("Yeoman", "Club"), yeoman("Yeoman", "Club")}))
check("twins: one only removed: not asked", not asks() and status():find("Not in the code: Yeoman.", 1, true), status())

-- More models than colours.
fresh()
local crowd = {}
for i = 1, 11 do crowd[i] = yeoman("Yeoman", "Gear" .. i) end
import(code(1, crowd))
y = named("Yeoman")
toArea(y)
update(code(1, {yeoman("Yeoman", "Net")}))
check("pages: as many models as colours on the first", glowing() == 8 and xml:find("page 1 of 2", 1, true), glowing())
answer("more")
check("pages: the rest on the second", glowing() == 3 and asks() == "1 of 1", glowing())
local late
for _, o in ipairs(y) do if o.glow then late = o end end
pick(late)
check("pages: a model of the second page can be picked", has(late, "Net") and #figures() == 11 and glowing() == 0)

-- An extra one when the others are unchanged.
fresh()
import(code(1, {yeoman("Yeoman", "Club"), yeoman("Yeoman", "Spear"), yeoman("Yeoman", "Sword")}))
toArea(figures())
update(code(1, {yeoman("Yeoman", "Club"), yeoman("Yeoman", "Spear"), yeoman("Yeoman", "Sword"), yeoman("Yeoman", "Sword")}))
check("duplicates: an extra one is new when the others are unchanged", #figures() == 4, #figures())

-- The same name with another type.
fresh()
import(code(1, {yeoman("Ann", "Club"), yeoman("Bob", "Club"), yeoman("", "Club")}))
toArea(figures())
local lieutenant = function(name) return member(name, "Lieutenant", "md_lieutenant", {"Sword"}) end
ann, bob = named("Ann")[1], named("Bob")[1]
update(code(1, {lieutenant("Ann"), lieutenant("Bob"), member("Bob", "Trench Cleric", "md_trenchcleric"), lieutenant("")}))
check("name only: Bob isn't unique: asked, the same name first", asks() == "1 of 3" and rowOf(bob) == "1:1", asks())
pick(bob) answer("rest")
check("name only: a promoted member keeps its model", #named("Ann") == 1 and ann.nick:find("(Lieutenant)", 1, true))
check("name only: Bob's model is the picked one, the other Bob is new", #named("Bob") == 2 and bob.nick:find("(Lieutenant)", 1, true), status())
check("name only: an empty name matches nothing, its member is new", #figures() == 5, #figures())

-- Not in the catalog, and downloads that fail.
fresh()
local odd = member("Odd", "Oddity", "md_nosuchmodel")
import(code(1, {yeoman("Ann", "Club")}))
ann = named("Ann")[1]
toArea({ann})
update(code(1, {yeoman("Ann", "Axe"), odd}))
check("catalog: an unknown new member is reported", has(ann, "Axe") and status():find("Not in the catalog: Oddity", 1, true), status())
ann.nick = ann.nick:gsub("Ann", "Odd"):gsub("Yeoman", "Oddity")
update(code(1, {member("Odd", "Oddity", "md_nosuchmodel", {"Sword"})}))
check("catalog: an unknown member with a model is updated", has(ann, "Sword") and status() == "Updated: Odd (Oddity).", status())
offline["catalog/units/new-antioch/combat-engineer.txt"] = true
update(code(1, {odd, member("Eng", "Combat Engineer", "md_combatengineer")}))
check("download: a failed one is reported, not dropped", status():find("Could not download: Eng", 1, true), status())
offline = {}
check("busy: cleared after all that", not xml:find("Still busy", 1, true))

-- Models that don't belong here; a long report.
before = snapshot()
update(code(9, {yeoman("Ann", "Axe")}))
check("wrong warband: nothing changes", snapshot() == before and status():find("belongs to Testers", 1, true), status())
local many = {}
for i = 1, 14 do many[i] = yeoman("Member with a long name " .. i, "Club") end
fresh()
import(code(1, many))
toArea(figures())
update(code(1, many))
check("report: long ones go to the chat", status() == "Updated: 14. The names are in the chat." and #chat == 1
    and chat[1]:find("Red: ", 1, true) == 1 and chat[1]:find("long name 14", 1, true), status())

-- Without the equipment table descriptions would lose their details.
offline["config/equipment.json"] = true
local saved = onSave()
dofile("tts/spawner.lua")
onLoad(saved)
settle()
before = snapshot()
update(code(1, {yeoman("Member with a long name 1", "Sword")}))
check("equipment not loaded: nothing changes", snapshot() == before and status():find("equipment details", 1, true), status())

-- ============ COMPARISON BOARD: RULES ============
-- The codes in tests/, played as moves on the board. The rules are local functions, so the script
-- is loaded with a line behind it that hands them out.
offline = {}
objects = {}
local function readFile(path) local f = assert(io.open(path, "rb")) local text = f:read("a") f:close() return text end
local R = assert(load(readFile("tts/spawner.lua") .. "\nreturn {decode = decodeWarband, read = readFigures, match = matchFigures, "
    .. "new = newBoard, place = placeOnBoard, sort = sortBoard}", "@tts/spawner.lua"))()
onLoad("")
settle()
import(readFile("tests/00-base.txt"))
local baseObjects = figures()

-- A board for a code: b, its result r (refreshed by move), and pieces by name or gear.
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

local B = board("01-several-changed")
local m1, m2, flame, shotgun = B.b.ms[1], B.b.ms[2], B.fig("Flamethrower"), B.fig("Automatic Shotgun")
check("board 1: two incoming, two alive, nothing moves yet", #B.b.ms == 2 and #B.b.figs == 2 and B.at(m1) == "incoming"
    and B.at(flame) == "alive" and not B.r.ready)
B.move(m1, shotgun)
check("board 1: the other pair follows", B.at(m2) == flame and B.r.ready and #B.r.pairs == 2)
B.move(m1, "incoming")
check("board 1: taking it back takes the other back too", B.at(m1) == "incoming" and B.at(m2) == "incoming" and not B.r.ready)
B.move(m1, flame)
B.move(m2, flame)
check("board 1: a second one on the same model sends the first back", B.at(m2) == flame and B.at(m1) == "incoming")
B.move(m1, "recruit")
check("board 1: both decided, the other model is dead", B.at(shotgun) == "grave" and B.r.ready and #B.r.new == 1 and #B.r.gone == 1)
B.move(shotgun, "alive")
check("board 1: moved back to Alive it is kept", B.at(shotgun) == "alive" and B.r.ready and B.r.kept[1] == shotgun and #B.r.gone == 0)

B = board("02-more-models-than-members")
m1, flame, shotgun = B.b.ms[1], B.fig("Flamethrower"), B.fig("Automatic Shotgun")
B.move(m1, shotgun)
check("board 2: the survivor gets the update, the other is dead", B.at(flame) == "grave" and B.r.ready and B.r.pairs[1].fig == shotgun)
B = board("02-more-models-than-members")
m1, flame, shotgun = B.b.ms[1], B.fig("Flamethrower"), B.fig("Automatic Shotgun")
B.move(flame, "grave")
check("board 2: burying one gives the other the update", B.at(m1) == shotgun and B.r.ready)
B.move(shotgun, "grave")
check("board 2: burying both makes the member a recruit", B.at(m1) == "recruit" and B.r.ready and #B.r.gone == 2)
B.move(shotgun, "alive")
check("board 2: digging one up again undoes that", B.at(m1) == shotgun and B.r.ready)
B.move(m1, "incoming")
check("board 2: a member put back in Incoming stays there", B.at(m1) == "incoming" and not B.r.ready)

B = board("03-more-members-than-models")
local ms = B.b.ms
B.move(ms[1], B.fig("Flamethrower"))
check("board 3: two still open for one model: nothing guessed", B.at(ms[2]) == "incoming" and B.at(ms[3]) == "incoming")
B.move(ms[3], B.fig("Automatic Shotgun"))
check("board 3: no model left: the last one is a recruit", B.at(ms[2]) == "recruit" and B.r.ready)
B = board("03-more-members-than-models")
ms = B.b.ms
B.move(ms[2], "recruit")
B.move(ms[1], B.fig("Automatic Shotgun"))
check("board 3: a recruit first, then the last pair follows", B.at(ms[3]) == B.fig("Flamethrower") and B.r.ready)

B = board("04-promoted-name-not-unique")
ms = B.b.ms
B.move(ms[1], B.fig("Submachine Gun"))
check("board 4: another type isn't guessed, not even as the last one", B.at(ms[2]) == "incoming" and not B.r.ready)
B.move(ms[2], B.fig("Shotgun"))
check("board 4: placed by hand", B.r.ready and #B.r.pairs == 2 and #B.r.gone == 0)

for _, file in ipairs({"05-renamed", "06-renamed-and-promoted"}) do
    B = board(file)
    local m, f = B.b.ms[1], B.b.figs[1]
    check("board " .. file .. ": asked", #B.b.ms == 1 and #B.b.figs == 1 and B.at(m) == "incoming")
    B.move(m, "recruit")
    check("board " .. file .. ": as a recruit the old model is dead", B.at(f) == "grave" and B.r.ready)
    B.move(m, f)
    check("board " .. file .. ": beside the model it is that one", B.at(m) == f and B.at(f) == "alive" and #B.r.gone == 0)
end

local bobObject = named("Bob")[1]
local bobName = bobObject.nick
bobObject.nick = "Big Bob"
B = board("07-renamed-by-hand")
B.move(B.b.ms[1], B.b.figs[1])
check("board 7: a model renamed by hand can be matched", B.b.figs[1].obj == bobObject and B.r.ready and #B.r.pairs == 1)
bobObject.nick = bobName

for i = 1, 2 do
    B = board("08a-identical-one-changed")
    local m, f, other = B.b.ms[1], B.b.figs[i], B.b.figs[3 - i]
    check("board 8a: both twins are there, one incoming, no guess", #B.b.figs == 2 and #B.b.ms == 1 and not B.r.ready)
    B.move(m, f)
    check("board 8a: the other twin stays as it is, not dead (" .. i .. ")", B.at(other) == "alive" and #B.r.gone == 0
        and #B.r.kept == 0 and #B.r.pairs == 2 and B.r.ready)
end
B.move(B.b.figs[1], "grave")
B.move(B.b.figs[2], "grave")
check("board 8a: both buried: both members are recruits", #B.r.new == 2 and #B.r.gone == 2 and B.r.ready)
B = board("08b-identical-one-removed")
check("board 8b, 9: nothing to ask", #B.match.ms == 0 and #board("09-dead-and-recruited").match.ms == 0)

-- Random moves on a board with everything at once: whatever a player does, every piece has one
-- place, the player's own choices hold, and Done accounts for every member and model once.
math.randomseed(7)
local bad = nil
for round = 1, 300 do
    local files = {"01-several-changed", "02-more-models-than-members", "03-more-members-than-models",
                   "04-promoted-name-not-unique", "08a-identical-one-changed"}
    B = board(files[round % #files + 1])
    if round % 2 == 0 then   -- more open pieces: this file's and the renamed ones
        for _, extra in ipairs({"05-renamed", "06-renamed-and-promoted"}) do
            local E = board(extra)
            B.b.ms[#B.b.ms + 1] = E.b.ms[1]
            B.b.figs[#B.b.figs + 1] = E.b.figs[1]
        end
        B.r = R.sort(B.b)
    end
    for _ = 1, 12 do
        local piece, where
        if math.random() < 0.7 then
            piece = B.b.ms[math.random(#B.b.ms)]
            where = ({"recruit", "incoming", B.b.figs[math.random(#B.b.figs)]})[math.random(3)]
        else
            piece, where = B.b.figs[math.random(#B.b.figs)], math.random() < 0.5 and "alive" or "grave"
        end
        B.move(piece, where)
        if B.at(piece) ~= where then bad = "the last move doesn't hold" end
        local seen, count = {}, 0
        for _, p in ipairs(B.r.pairs) do
            if seen[p.fig] or seen[p.m] or B.at(p.fig) ~= "alive" then bad = "a model or member used twice, or a dead one" end
            seen[p.fig], seen[p.m], count = true, true, count + 2
        end
        for _, list in ipairs({B.r.new, B.r.gone, B.r.kept}) do
            for _, x in ipairs(list) do
                if seen[x] then bad = "in two lists" end
                seen[x], count = true, count + 1
            end
        end
        local open = 0
        for _, m in ipairs(B.b.ms) do if B.at(m) == "incoming" then open = open + 1 end end
        if B.r.ready ~= (open == 0) then bad = "ready is wrong" end
        if count + open ~= #B.b.ms + #B.b.exact + #B.b.figs then bad = "a piece is missing" end
        for x, pin in pairs(B.b.pins) do
            if B.at(x) ~= pin then bad = "an earlier choice was overruled" end
        end
    end
end
check("board: 3600 random moves keep every rule", not bad, bad)

print("\n" .. passed .. " passed, " .. failed .. " failed")
os.exit(failed == 0 and 0 or 1)
