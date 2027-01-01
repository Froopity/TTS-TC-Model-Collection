"""Regression test for tts/spawner.lua in a running Tabletop Simulator (through the bridge).

    python tools/tts_bridge.py listen        (in the background, as for debugging)
    python tools/tts_spawner_test.py [--keep]

Serves this repo folder on http://127.0.0.1:8765 and spawns its own test hub running the
local tts/spawner.lua pointed at it, so it tests the local catalog and scripts before anything
is pushed. Checks: catalog load, spawning a unit (platform, label, models with tag, memo,
stripped model script, faction), reload keeps the unit, clicking it again removes it, warband
import (legacy/example-export-new-antioch.json and example-export-synod.json), the Extend UI area, Update warband, and Clear all (skipped if
other spawned objects are on the table: Clear all removes every spawned object), and the
automatic update (an older version replaces itself on load). Removes
everything it made unless --keep is given.
"""

import argparse
import copy
import functools
import http.server
import json
import re
import sys
import threading
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import tts_test as t   # lua(), check(), long_string(), results

ROOT = Path(__file__).resolve().parent.parent
PORT = 8765
HUB_ART = "https://cdnb.artstation.com/p/assets/images/images/022/892/925/large/mike-franchina-sword-saint-female.jpg?1577126961"
UNIT = ("mercenaries", "observer")   # a small unit
GROUPED = ("new-antioch", "combat-medic")   # few models, several themes (theme headings)


class QuietHandler(http.server.SimpleHTTPRequestHandler):
    def log_message(self, *args):
        pass


def serve():
    """Serves the repo; None if the port is taken (the bridge listener already serves it)."""
    handler = functools.partial(QuietHandler, directory=str(ROOT))
    try:
        server = http.server.ThreadingHTTPServer(("127.0.0.1", PORT), handler)
    except OSError:
        return None
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return server


def warband_code(sample="example-export-new-antioch.json"):
    """The converter page's code (docs/index.html makeCode) for a sample export in legacy/."""
    return make_code(json.loads((ROOT / "legacy" / sample).read_text(encoding="utf-8")))


def make_code(exp):
    """(code, number of models) for an export."""
    strings, index = [], {}

    def s(x):
        x = "" if x is None else str(x)
        if x not in index:
            index[x] = len(strings)
            strings.append(x)
        return index[x]

    def names(lst, field):
        return [s(e.get(field)) for e in (lst or [])]

    models = [[s(m.get("model-id")), s(m.get("model-name")), s(m.get("name")), s(m.get("stat-move")),
               s(m.get("stat-melee")), s(m.get("stat-ranged")), s(m.get("stat-armour")),
               [[s(e.get("equipment-name")), s(e.get("equipment-type"))] + names(e.get("equipment-abilities"), "ability-name")
                for e in (m.get("equipment") or [])],
               names(m.get("abilities"), "ability-name"), names(m.get("upgrades"), "upgrade-name"),
               names(m.get("advancements"), "advancement-name"), names(m.get("injuries"), "injury-name"),
               names(m.get("keywords"), "keyword-name")] for m in exp["models"]]
    return "TCM1" + json.dumps({"n": exp.get("warband-name") or "Warband", "i": exp.get("warband-id"),
                                "s": strings, "m": models}, separators=(",", ":"), ensure_ascii=False), len(models)


def wait_for(fn, timeout=60, step=0.5):
    end = time.time() + timeout
    value = fn()
    while not value and time.time() < end:
        time.sleep(step)
        value = fn()
    return value


def count(memo_part, model_only=True):
    tag = "o.hasTag('TCM_Model')" if model_only else "true"
    return t.lua(f"""local n = 0
for _, o in ipairs(getAllObjects()) do
    if {tag} and string.find(o.memo or '', {json.dumps(memo_part)}, 1, true) then n = n + 1 end
end return n""")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--keep", action="store_true", help="don't remove the test objects")
    args = parser.parse_args()
    server = serve()
    script = (ROOT / "tts" / "spawner.lua").read_text(encoding="utf-8").replace(
        "https://raw.githubusercontent.com/Froopity/TTS-TC-Model-Collection/main/", f"http://127.0.0.1:{PORT}/")
    # In a game infected with the self-spreading "Spawning object" script everything spawned
    # catches it (and its hooks slow every spawn down), so the Extend checks can't pass there.
    infected = t.lua("""local n = 0 for _, o in ipairs(getObjects()) do
    if string.find(o.getLuaScript() or '', '--[[Object base' .. ' code]]', 1, true) then n = n + 1 end
end return n""")
    if infected:
        print(f"STOP: {infected} object(s) carry the 'Spawning object' virus. Clean it (TTS 2.0: chat > "
              "Permissions > Clean Script), save and load the game again, then rerun this test.")
        sys.exit(1)
    others = t.lua("local n = 0 for _, o in ipairs(getAllObjects()) do if o.hasTag('TCM_Spawned') then n = n + 1 end end return n")
    hub = None
    try:
        hub = run(script, others == 0)
    finally:
        if hub and not args.keep:
            t.lua(f"""local hub = getObjectFromGUID('{hub}')
local token = hub and JSON.decode(hub.script_state).token or 'none'
for _, o in ipairs(getAllObjects()) do
    if o.hasTag('TCM_Test') or string.find(o.memo or '', token, 1, true) == 1 then o.destruct() end
end
if hub then hub.destruct() end return 0""")
        if server:
            server.shutdown()
    failed = t.results.count(False)
    print(f"\n{len(t.results) - failed} passed, {failed} failed")
    sys.exit(1 if failed else 0)


def run(script, may_clear):
    index = json.loads((ROOT / "catalog" / "index.json").read_text(encoding="utf-8"))
    unit = next(u for f in index["factions"] if f["id"] == UNIT[0] for u in f["units"] if u["id"] == UNIT[1])

    hub = t.lua(f"""local o = spawnObjectData({{data = {{
    Name = 'Custom_Tile', Nickname = 'TC test hub', Tags = {{'TCM_Test'}},
    Transform = {{posX = 0, posY = 2, posZ = 0, rotX = 0, rotY = 180, rotZ = 0, scaleX = 1.5, scaleY = 1, scaleZ = 1.5}},
    CustomImage = {{ImageURL = '{HUB_ART}', ImageSecondaryURL = '', ImageScalar = 1, WidthScale = 0,
                   CustomTile = {{Type = 0, Thickness = 0.2, Stackable = false, Stretch = true}}}},
    LuaScript = {t.long_string(script)}}}}})
return o.getGUID()""")

    def status():
        return t.lua(f"""local x = getObjectFromGUID('{hub}').UI.getXml()
local i = string.find(x, 'fontSize="26">', 1, true)
return i and string.sub(x, i + 14, i + 300) or ''""")

    loaded = wait_for(lambda: "loaded" in status(), timeout=30)
    t.check("load: catalog loaded", bool(loaded), status())
    if not loaded:
        return hub
    time.sleep(2)   # the model script is fetched after the index

    # --- spawn a unit --------------------------------------------------------------------
    key = f"{UNIT[0]}/{UNIT[1]}"
    t.lua(f"ui_click(nil, nil, 'faction:{UNIT[0]}') ui_click(nil, nil, 'unit:{key}') return 0", guid=hub)
    n = wait_for(lambda: count("|" + key) >= unit["count"] and count("|" + key), timeout=60)
    t.check(f"spawn: all {unit['count']} models of {unit['name']}", n == unit["count"], n)
    info = t.lua(f"""local r = {{platform = 0, label = 0}}
for _, o in ipairs(getAllObjects()) do
    if string.find(o.memo or '', '|{key}', 1, true) then
        if o.getName() == 'TC spawn platform' then r.platform = r.platform + 1
        elseif o.name == '3DText' then r.label = r.label + 1
        elseif o.hasTag('TCM_Model') and not r.model then
            local sc = o.getLuaScript()
            r.model = {{tag = o.hasTag('TCM_Spawned'), name = o.getName(), kb = math.floor(#sc / 1024),
                       comments = string.find(sc, '-- ====', 1, true) ~= nil, f = o.getTable('state').f}}
        end
    end
end return r""")
    t.check("spawn: one platform and one label", info["platform"] == 1 and info["label"] == 1, info)
    m = info.get("model") or {}
    t.check("spawn: model has spawn tag and unit name", m.get("tag") and m.get("name") == unit["name"], m)
    t.check("spawn: model script without comments", m.get("kb", 99) < 30 and not m.get("comments"), m)
    t.check("spawn: model faction set", m.get("f") == UNIT[0], m)

    # --- reload keeps the unit; clicking again removes it -----------------------------------
    # TTS 2.0 stops a script reloading an object whose code can edit scripts (the spawner's
    # can), so the hub runs its onLoad again with its saved state instead (what a load does).
    t.lua("onLoad(self.script_state) return 0", guid=hub)
    time.sleep(1)
    wait_for(lambda: "loaded" in status(), timeout=30)
    red = t.lua(f"""local x = getObjectFromGUID('{hub}').UI.getXml()
local i = string.find(x, 'unit:{key}', 1, true)
return i ~= nil and string.find(string.sub(x, i, i + 120), '7F2119', 1, true) ~= nil""")
    t.check("reload: the unit still counts as spawned", red)
    t.lua(f"ui_click(nil, nil, 'unit:{key}') return 0", guid=hub)
    gone = wait_for(lambda: count("|" + key, model_only=False) == 0, timeout=20)
    t.check("remove: clicking the unit again removes everything of it", gone)

    # --- All models: one heading per theme ---------------------------------------------------
    gf, gu = GROUPED
    gunit = next(u for f in index["factions"] if f["id"] == gf for u in f["units"] if u["id"] == gu)
    themes = (1 if gunit.get("any") else 0) + len(gunit.get("subs") or {})
    gkey = f"{gf}/{gu}"
    t.lua(f"ui_click(nil, nil, 'faction:{gf}') ui_click(nil, nil, 'unit:{gkey}') return 0", guid=hub)
    wait_for(lambda: count("|" + gkey) >= gunit["count"], timeout=60)
    time.sleep(1)
    texts = t.lua(f"""local r = {{}}
for _, o in ipairs(getAllObjects()) do
    if o.name == '3DText' and string.find(o.memo or '', '|{gkey}', 1, true) then r[#r + 1] = o.TextTool.getValue() end
end return r""")
    t.check(f"groups: {gunit['name']} has a heading per theme ({themes}) plus its label",
            len(texts or []) == themes + 1 and any("Vanilla (" in x for x in texts), texts)
    t.lua(f"ui_click(nil, nil, 'unit:{gkey}') return 0", guid=hub)
    wait_for(lambda: count("|" + gkey, model_only=False) == 0, timeout=20)

    # --- warband import --------------------------------------------------------------------
    code, members = warband_code()
    t0 = time.time()
    t.lua(f"ui_click(nil, nil, 'import') ui_importText(nil, {t.long_string(code)}) ui_importGo() return 0", guid=hub)
    n = wait_for(lambda: count("|warband/") >= members and count("|warband/"), timeout=90)
    t.check(f"import: {members} warband members", n == members, n)
    print(f"     (import took {time.time() - t0:.1f} s)")
    mem = t.lua("""for _, o in ipairs(getAllObjects()) do
    if o.hasTag('TCM_Model') and string.find(o.memo or '', '|warband/', 1, true) then
        local st = o.getTable('state')
        return {member = st.member, name = o.getName(), desc = o.getDescription()}
    end
end""")
    t.check("import: members dressed (name, description, member)",
            mem["member"] and mem["name"].startswith("[b]") and len(mem["desc"]) > 10, mem)

    # Homebrew (Synod of Strategic Prophecy): every model id of it finds a model of its own
    # units; the faction is in the console's menu only when turned on in Settings.
    code, members = warband_code("example-export-synod.json")
    t.lua(f"ui_click(nil, nil, 'import') ui_importText(nil, {t.long_string(code)}) ui_importGo() return 0", guid=hub)
    n = wait_for(lambda: count("|warband/synod-sample") >= members and count("|warband/synod-sample"), timeout=90)
    t.check(f"import: {members} Synod members", n == members, n)
    units = t.lua("""local out = {}
for _, o in ipairs(getAllObjects()) do
    if o.hasTag('TCM_Model') and string.find(o.memo or '', '|warband/synod-sample', 1, true) then
        local st = o.getTable('state')
        out[#out + 1] = tostring(st.f) .. '/' .. tostring(st.u)
    end
end return out""") or []
    synod = "synod-of-strategic-prophecy/"
    t.check("import: Synod units and faction",
            all(u.startswith(synod) for u in units)
            and all(synod + u in units for u in ("prophetic-tactician", "watcher", "ark-bearer", "sanctified-heavy-infantry",
                                                 "combat-medic", "synod-engineer", "sicarius")), units)
    shown = []
    for _ in range(3):   # off by default, on, off again
        menu = t.lua("return self.UI.getXml()", guid=hub)
        shown.append("faction:new-antioch" in menu and "faction:synod-of-strategic-prophecy" in menu)
        t.lua("ui_click(nil, nil, 'homebrew:synod-of-strategic-prophecy') return 0", guid=hub)
        time.sleep(1)
    t.lua("ui_click(nil, nil, 'homebrew:synod-of-strategic-prophecy') return 0", guid=hub)   # off again
    t.check("menu: homebrew faction only when turned on in Settings", shown == [False, True, False], shown)

    # --- Extend UI area ---------------------------------------------------------------------------
    copy = t.lua(f"""local src
for _, o in ipairs(getAllObjects()) do
    if o.hasTag('TCM_Model') and string.find(o.memo or '', '|warband/', 1, true) then src = o break end
end
local d = src.getData()
-- A stand-in for a source mod's model: its own script on the model and on an attached part.
d.LuaScript, d.LuaScriptState, d.XmlUI, d.Memo, d.Tags, d.Nickname = 'SOURCE_MARKER = 1', '', '', '', {{'TCM_Test'}}, 'Extend test'
if d.ChildObjects and d.ChildObjects[1] then d.ChildObjects[1].LuaScript = 'SOURCE_MARKER = 2' end
local hub = getObjectFromGUID('{hub}')
local s = hub.getScale()
local w = hub.positionToWorld(Vector(-9 / s.x, 0, -6 / s.z))
return spawnObjectData({{data = d, position = {{w.x, w.y + 1, w.z}}}}).getGUID()""")
    t.lua("ui_click(nil, nil, 'extend') ui_click(nil, nil, 'extendf:trench-pilgrims') return 0", guid=hub)
    time.sleep(2)

    def extend_state():
        return t.lua("""for _, o in ipairs(getAllObjects()) do
    if o.getName() == 'Extend test' then
        local d, st = o.getData(), o.getTable('state')
        local child = ''
        for _, c in ipairs(d.ChildObjects or {}) do child = child .. (c.LuaScript or '') end
        return {model = o.hasTag('TCM_Model'), f = st and st.f, source = string.find(d.LuaScript or '', 'SOURCE_MARKER', 1, true) ~= nil,
                child = child, script = #(d.LuaScript or '')}
    end
end return {}""") or {}

    t.lua(f"if onObjectDrop then onObjectDrop('White', getObjectFromGUID('{copy}')) end return 0", guid=hub)
    time.sleep(2)
    t.check("extend: dropping alone changes nothing", extend_state().get("source") is True, extend_state())
    t.lua("ui_click(nil, nil, 'extendapply') return 0", guid=hub)
    ext = wait_for(lambda: (lambda s: s if s.get("model") else None)(extend_state()), timeout=15) or extend_state()
    t.check("extend: Apply script replaces all scripts with the model script (picked faction)",
            ext.get("model") and ext.get("f") == "trench-pilgrims" and not ext.get("source") and ext.get("child") == "", ext)
    t.lua("ui_click(nil, nil, 'extendremove') return 0", guid=hub)
    time.sleep(3)
    ext = extend_state()
    t.check("extend: Remove all scripts leaves a plain model", ext.get("script") == 0 and not ext.get("model"), ext)
    t.lua("ui_click(nil, nil, 'extendapply') return 0", guid=hub)   # Clear all below checks it stays
    time.sleep(3)

    update_checks(hub, status)

    # --- Clear all ----------------------------------------------------------------------------
    if may_clear:
        t.lua("ui_click(nil, nil, 'clear') return 0", guid=hub)
        cleared = wait_for(lambda: t.lua(
            "local n = 0 for _, o in ipairs(getAllObjects()) do if o.hasTag('TCM_Spawned') then n = n + 1 end end return n") == 0,
            timeout=20)
        t.check("clear all: nothing spawned left", cleared)
        kept = t.lua("for _, o in ipairs(getAllObjects()) do if o.getName() == 'Extend test' then return true end end return false")
        t.check("clear all: the Extend model (not spawned) stays", kept)
    else:
        print("SKIP clear all: other spawned objects are on the table")

    # --- automatic update -----------------------------------------------------------------------
    # A second hub pretending to be an older version replaces itself on load.
    version = json.loads((ROOT / "catalog" / "version.json").read_text(encoding="utf-8"))["spawner"]
    current = f"SPAWNER_VERSION = {version}"
    t.check("update: version.json announces the local spawner's version", current in script, version)
    t.lua(f"""local d = getObjectFromGUID('{hub}').getData()
d.GUID, d.LuaScriptState, d.Nickname = nil, '{{"token":"tcmupdatetest"}}', 'TC update test'
d.LuaScript = {t.long_string(script.replace(current, "SPAWNER_VERSION = 1"))}
return spawnObjectData({{data = d, position = {{0, 2, 6}}}}).getGUID()""")
    new = wait_for(lambda: t.lua(f"""local n, r = 0, nil
for _, o in ipairs(getObjects()) do if o.getName() == 'TC update test' then n, r = n + 1, o end end
if n ~= 1 or not string.find(r.getLuaScript(), '{current}', 1, true) then return false end
return JSON.decode(r.script_state).token"""), timeout=20)
    t.check("update: replaces itself on load, same token", new == "tcmupdatetest", new)
    return hub


def update_checks(hub, status):
    """Update warband: imports a small warband of its own, puts its models into the Update area
    (locked, so nothing moves them) and updates them."""
    sample = json.loads((ROOT / "legacy" / "example-export-new-antioch.json").read_text(encoding="utf-8"))
    yeoman = next(m for m in sample["models"] if m["model-name"] == "Yeoman")

    def member(name, gear):
        m = copy.deepcopy(yeoman)
        m["name"] = "TCMU " + name
        m["equipment"] = [{"equipment-name": gear, "equipment-type": "melee weapon", "equipment-abilities": []}]
        return m

    def code(*members):
        return make_code({"warband-name": "TC update test", "warband-id": "tcmupdate", "models": list(members)})[0]

    def models():
        """Every test member on the table: name -> list of what an update could change."""
        found = t.lua("""local r = {}
for _, o in ipairs(getAllObjects()) do
    local n = o.getName()
    local a = string.find(n, 'TCMU ', 1, true)
    if a and o.hasTag('TCM_Model') then
        local st, d, p = o.getTable('state') or {}, o.getDescription(), o.getPosition()
        local gear = {}
        for _, g in ipairs({'GearOld', 'GearNew', 'GearTwinA', 'GearTwinB'}) do
            if string.find(d, g, 1, true) then gear[#gear + 1] = g end
        end
        r[#r + 1] = {name = string.sub(n, a + 5, string.find(n, ' ', a + 5, true) - 1), guid = o.getGUID(), memo = o.memo or '',
                     gear = table.concat(gear, ','), id = st.id, f = st.f, activated = st.activated == true,
                     x = math.floor(p.x * 10 + 0.5), z = math.floor(p.z * 10 + 0.5)}
    end
end return r""") or []
        out = {}
        for m in sorted(found, key=lambda m: m["guid"]):
            out.setdefault(m["name"], []).append(m)
        return out

    def total():
        return sum(len(v) for v in models().values())

    def press(text):
        t.lua(f"ui_updateText(nil, {t.long_string(text)}) ui_click(nil, nil, 'updatego') return 0", guid=hub)

    t.lua("ui_click(nil, nil, 'update') return 0", guid=hub)
    first = code(member("Changed", "GearOld"), member("Blank", "GearOld"), member("Foreign", "GearOld"),
                 member("Other", "GearOld"), member("Gone", "GearOld"), member("Twin", "GearTwinA"), member("Twin", "GearTwinB"))
    second = code(member("Changed", "GearNew"), member("Blank", "GearNew"), member("Foreign", "GearNew"),
                  member("Other", "GearNew"), member("Fresh", "GearNew"), member("Twin", "GearOld"), member("Twin", "GearNew"))
    t.lua(f"ui_importText(nil, {t.long_string(first)}) ui_importGo() return 0", guid=hub)
    n = wait_for(lambda: total() == 7, timeout=60)
    t.check("update: test warband imported", bool(n), status())
    if not n:
        return
    wait_for(lambda: "Imported" in status(), timeout=20)
    time.sleep(3)   # the models settle and measure themselves

    before = models()
    press(second)
    time.sleep(2)
    t.check("update: an empty area changes nothing", models() == before and "No models in" in status(), status())

    t.lua(f"""local hub, i = getObjectFromGUID('{hub}'), 0
local s, b = hub.getScale(), JSON.decode(hub.script_state).blocks.update
for _, o in ipairs(getAllObjects()) do
    local n = o.getName()
    if string.find(n, 'TCMU ', 1, true) and o.hasTag('TCM_Model') then
        -- The Update area's place in the spawn area, which starts at x 7.2, y 1.5 (console
        -- coordinates). Three models a row, below the controls.
        local x, y = 7.2 + b.x + 1.3 + (i % 3) * 1.6, 1.5 - b.z - 4.2 - math.floor(i / 3) * 1.8
        local w = hub.positionToWorld(Vector(-x / s.x, 0, -y / s.z))
        i = i + 1
        o.setLock(true)
        o.setPosition({{w.x, w.y + 0.5, w.z}})
        o.addTag('TCM_Test')
        if string.find(n, 'TCMU Changed', 1, true) then o.call('toggleState') end
        if string.find(n, 'TCMU Blank', 1, true) then o.memo = '' end
        if string.find(n, 'TCMU Foreign', 1, true) then o.memo = 'othertoken|warband/tcmupdate' end
        if string.find(n, 'TCMU Other', 1, true) then o.memo = 'othertoken|warband/another' end
    end
end return i""")
    time.sleep(2)
    before = models()
    t.check("update: the test model is activated beforehand", before["Changed"][0]["activated"], before["Changed"])
    press("not a code")
    time.sleep(2)
    t.check("update: a bad code changes nothing", models() == before and "a warband code" in status(), status())

    # The board shows four incoming models, all undecided (both Twins, Other, Fresh); Changed, Blank
    # and Foreign are matched by their names.
    def click(action):
        t.lua(f"ui_click(nil, nil, '{action}') return 0", guid=hub)
        time.sleep(2)

    def incoming():
        """The board's incoming models: (name, gear) and whether a model stands beside each."""
        return t.lua("""local r = {}
for _, o in ipairs(getAllObjects()) do
    if o.hasTag('TCM_Board_Piece') and string.find(o.getName(), 'TCMU ', 1, true) then r[#r + 1] = o.getGUID() end
end return r""") or []

    def drop(what, gear, where):
        """Puts the incoming model with this name and gear at a place (Lua giving hub-relative x, y
        in inches from the hub's centre) and reports the drop, as TTS does for a player."""
        t.lua(f"""local hub = getObjectFromGUID('{hub}')
local s, state = hub.getScale(), JSON.decode(hub.script_state)
local bx, by = 7.2 + state.blocks.board.x, 1.5 - state.blocks.board.z
local function at(o) local l = hub.positionToLocal(o.getPosition()) return -l.x * s.x, -l.z * s.z end
for _, o in ipairs(getAllObjects()) do
    if o.hasTag('TCM_Board_Piece') and string.find(o.getName(), 'TCMU {what}', 1, true)
        and string.find(o.getDescription(), '{gear}', 1, true) then
        local x, y = {where}
        local w = hub.positionToWorld(Vector(-x / s.x, 0, -y / s.z))
        o.setPosition({{w.x, w.y + 4, w.z}})
        hub.call('onObjectDrop', 'White', o)
        return 1
    end
end return 0""")
        time.sleep(2)

    press(second)
    wait_for(lambda: "The board to the right" in status(), timeout=60)
    time.sleep(3)
    t.check("board: opens with the undecided ones, nothing written yet", len(incoming()) == 4
            and [m["gear"] for m in models()["Changed"]] == ["GearOld"], incoming())
    click("boardcancel")
    now = models()
    t.check("board: Cancel puts everything back unchanged", not incoming() and now == before, now)
    click("updatego")   # the code is kept
    wait_for(lambda: "The board to the right" in status(), timeout=30)
    time.sleep(3)
    for twin, gear in zip(before["Twin"], ("GearOld", "GearNew")):
        drop("Twin", gear, f"(function() local x, y = at(getObjectFromGUID('{twin['guid']}')) return x + 1.6, y end)()")
    # New recruits: below Survivors, whose left edge is where the leftmost of these stands.
    guids = ", ".join(f"'{m['guid']}'" for name, ms in before.items() if name != "Other" for m in ms)
    recruits = ("(function() local lx = nil for _, g in ipairs({" + guids + "}) do local x = at(getObjectFromGUID(g)) "
                "lx = math.min(lx or x, x) end return lx + 0.3, by - state.blocks.board.d + 1.2 end)()")
    drop("Other", "GearNew", recruits)
    drop("Fresh", "GearNew", recruits)
    click("boarddone")
    wait_for(lambda: "Updated" in status(), timeout=60)
    wait_for(lambda: total() == 9, timeout=20)
    time.sleep(3)
    after = models()

    def updated(name):
        """Same object, place, memo and script state; only the equipment changed."""
        return after.get(name) == [dict(before[name][0], gear="GearNew")]

    t.check("update: changed equipment, same GUID, place and script state", updated("Changed"), after.get("Changed"))
    t.check("update: blank memo is matched", updated("Blank"), after.get("Blank"))
    t.check("update: another spawner's token is matched", updated("Foreign"), after.get("Foreign"))
    other = after.get("Other", [])
    t.check("update: another warband's model is left alone, the member spawned",
            len(other) == 2 and before["Other"][0] in other, other)
    gone = after.get("Gone", [])
    t.check("update: a member missing from the code moves to the graveyard, otherwise as it was",
            len(gone) == 1 and dict(gone[0], x=0, z=0) == dict(before["Gone"][0], x=0, z=0)
            and (gone[0]["x"], gone[0]["z"]) != (before["Gone"][0]["x"], before["Gone"][0]["z"]), gone)
    twins = after.get("Twin", [])
    t.check("board: both Twins keep their models and get the new equipment",
            [m["guid"] for m in twins] == [m["guid"] for m in before["Twin"]]
            and sorted(m["gear"] for m in twins) == ["GearNew", "GearOld"], twins)
    fresh = after.get("Fresh", [])
    t.check("update: the new member is spawned with the warband memo",
            len(fresh) == 1 and fresh[0]["memo"].endswith("|warband/tcmupdate") and fresh[0]["gear"] == "GearNew", fresh)
    t.check("update: nothing else spawned", sum(len(v) for v in after.values()) == 9, {k: len(v) for k, v in after.items()})
    blocks = t.lua("return JSON.decode(self.script_state).blocks", guid=hub) or {}
    t.check("update: the first platform's place is kept", "warband/tcmupdate" in blocks and "warband/tcmupdate#2" in blocks,
            sorted(blocks))


if __name__ == "__main__":
    main()
