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
update(new)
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
before = snapshot()
update(code(1, {yeoman("Yeoman", "Club"), yeoman("Yeoman", "Mace"), yeoman("Yeoman", "Pike")}))
check("duplicates: two changed are left alone, none spawned", snapshot() == before
    and status():find("Can't tell apart, unchanged: Yeoman [2 here, 2 in the code]", 1, true), status())
update(code(1, {yeoman("Yeoman", "Club"), yeoman("Yeoman", "Spear"), yeoman("Yeoman", "Sword"), yeoman("Yeoman", "Sword")}))
check("duplicates: an extra one is new when the others are unchanged", #figures() == 4, #figures())

-- The same name with another type.
fresh()
import(code(1, {yeoman("Ann", "Club"), yeoman("Bob", "Club"), yeoman("", "Club")}))
toArea(figures())
local lieutenant = function(name) return member(name, "Lieutenant", "md_lieutenant", {"Sword"}) end
ann, bob = named("Ann")[1], named("Bob")[1]
update(code(1, {lieutenant("Ann"), lieutenant("Bob"), member("Bob", "Trench Cleric", "md_trenchcleric"), lieutenant("")}))
check("name only: a promoted member keeps its model", #named("Ann") == 1 and ann.nick:find("(Lieutenant)", 1, true))
check("name only: not when the name isn't unique", #named("Bob") == 1 and has(bob, "Club") and status():find("Can't tell apart", 1, true), status())
check("name only: an empty name matches nothing, its member is new", #figures() == 4, #figures())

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

print("\n" .. passed .. " passed, " .. failed .. " failed")
os.exit(failed == 0 and 0 or 1)
