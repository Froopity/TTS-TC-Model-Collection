"""Cuts the spawner console's unit and subfaction plates (console/*.png) and their list
(console/labels.json).

    python tools/make_console_art.py

They are images because TTS has only Arial for its interface, and they should look like the
faction icons next to them: black rounded tiles with rough white linocut lines. White, because the
spawner tints them in the faction's colour. Names come from catalog/index.json. Run it after adding
or renaming a faction, subfaction or unit, then commit console/. A name without an image still
works: the spawner shows a plain button.

Needs Edge or Chrome and the font EB Garamond (it stops if not). File names contain a hash of what
is on them, because TTS keeps images by address.
"""

import base64
import hashlib
import json
import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "console"
LOOK = 12       # raise after changing how things are drawn, so files get new names
BROWSERS = [r"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe",
            r"C:\Program Files\Google\Chrome\Application\chrome.exe"]
FONT = "EBGaramond-VariableFont_wght.ttf"
FONT_DIRS = [Path(os.environ.get("LOCALAPPDATA", "")) / "Microsoft" / "Windows" / "Fonts", Path(r"C:\Windows\Fonts")]

# Sizes in inches, the same as UNIT_W, UNIT_H, SUB_W, SUB_H, NUM_W in tts/spawner.lua.
SIZE = {"unit": (3.55, 0.56), "sub": (3.0, 0.77), "all": (3.55, 0.56), "num": (0.55, 0.56), "base": (2, 2)}

PAGE = r"""<!doctype html><meta charset="utf-8"><body><script>
const JOBS = __JOBS__, FONT = "__FONT__", PX = 200;
let seed = 7; const rnd = () => (seed = (seed * 16807) % 2147483647) / 2147483647;
function canvas(W, H) { const c = document.createElement("canvas"); c.width = Math.round(W); c.height = Math.round(H); return c; }
function noise(w, h, cell) {
  const gw = Math.ceil(w / cell) + 2, g = Array.from({length: gw * (Math.ceil(h / cell) + 2)}, rnd), r = new Float32Array(w * h);
  for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) {
    const fx = x / cell, fy = y / cell, ix = fx | 0, iy = fy | 0, u = fx - ix, v = fy - iy, a = g[iy*gw+ix], b = g[iy*gw+ix+1], c = g[(iy+1)*gw+ix], d = g[(iy+1)*gw+ix+1];
    r[y*w+x] = a + (b-a)*u + (c-a)*v + (a-b-c+d)*u*v; }
  return r;
}
// Linocut: the drawing's edges become ragged, and the print gets a few specks.
function cut(c, rough) {
  const W = c.width, H = c.height, o = canvas(W, H), x = o.getContext("2d"); x.filter = "blur(1.6px)"; x.drawImage(c, 0, 0);
  const d = x.getImageData(0, 0, W, H), n = noise(W, H, 5), f = noise(W, H, 2.2), s = noise(W, H, 9);
  for (let i = 0; i < W*H; i++) { const a = d.data[i*4+3] / 255 + (n[i] - .5) * rough + (f[i] - .5) * rough * .6 - Math.max(0, s[i] - .93) * 6 * rough;
    d.data[i*4] = d.data[i*4+1] = d.data[i*4+2] = 255; d.data[i*4+3] = Math.max(0, Math.min(1, (a - .5) * 3.2 + .5)) * 255; }
  x.putImageData(d, 0, 0); return o;
}
function diamond(x, cx, cy, rx, ry) { x.beginPath(); x.moveTo(cx, cy-ry); x.quadraticCurveTo(cx+rx*.25, cy-ry*.25, cx+rx, cy); x.quadraticCurveTo(cx+rx*.25, cy+ry*.25, cx, cy+ry);
  x.quadraticCurveTo(cx-rx*.25, cy+ry*.25, cx-rx, cy); x.quadraticCurveTo(cx-rx*.25, cy-ry*.25, cx, cy-ry); x.fill(); }
function frame(x, W, H, sub) {           // lines with gaps for diamonds, and brackets at the ends
  const i = 11, L = (...p) => { x.beginPath(); p.forEach(([a, b], k) => k ? x.lineTo(a, b) : x.moveTo(a, b)); x.stroke(); };
  const k = sub ? 24 : 17, g = 17; x.lineWidth = 4.6; x.lineJoin = "miter";
  for (const [sx, sy] of [[1,1],[-1,1],[1,-1],[-1,-1]]) {
    const X = a => sx > 0 ? a : W - a, Y = b => sy > 0 ? b : H - b;
    L([X(W/2 - (sub ? g : 0)), Y(i)], [X(i + k), Y(i)], [X(i + k*.62), Y(i + k*.62)], [X(i), Y(i + k)], [X(i), Y(H/2 - g + 2)]);
    diamond(x, X(i + 3), Y(i + 3), 8, 8);
    if (sub) { x.lineWidth = 2.6; L([X(W/2 - 40), Y(i + 9)], [X(i + k + 8), Y(i + 9)]); x.lineWidth = 4.6; }
  }
  diamond(x, i + 1, H/2, 8, 13); diamond(x, W - i - 1, H/2, 8, 13);
  if (sub) { diamond(x, W/2, i + 1, 13, 8); diamond(x, W/2, H - i - 1, 13, 8); }
}
function type(x, str, px, max) {         // small capitals, shrunk to fit; returns the lines
  for (;; px *= .96) {
    x.font = `700 ${px}px EBG`; x.fontVariantCaps = "small-caps"; x.letterSpacing = px * .035 + "px";
    const o = []; let l = "";
    for (const w of str.split(" ")) { const t = l ? l + " " + w : w; if (l && x.measureText(t).width > max.w) { o.push(l); l = w; } else l = t; }
    o.push(l);
    if (o.length <= (px < 43 ? 2 : max.lines) && o.every(t => x.measureText(t).width <= max.w)) return [o, px];
  }
}
function draw(j) {
  const W = Math.round(j.w * PX), H = Math.round(j.h * PX), ink = canvas(W, H), x = ink.getContext("2d");
  x.fillStyle = x.strokeStyle = "#fff"; x.textBaseline = "alphabetic";
  const out = canvas(W, H), o = out.getContext("2d");
  if (j.style === "num") {
    const [l, px] = type(x, j.text, 58, {w: W - 14, lines: 1}); x.textAlign = "center"; x.fillText(l[0], W/2, H/2 + px * .31); return cut(ink, .36);
  }
  if (j.style === "base") {              // stand-in for a unit the catalog doesn't know
    o.fillStyle = "#0b0a0a"; o.fillRect(0, 0, W, H); const m = W/2;
    x.lineWidth = 9; x.beginPath(); x.arc(m, m, W*.43, 0, 7); x.stroke(); x.lineWidth = 5; x.beginPath(); x.arc(m, m, W*.33, 0, 7); x.stroke();
    for (let k = 0; k < 24; k++) { const a = k * Math.PI / 12; x.save(); x.translate(m + Math.cos(a)*W*.38, m + Math.sin(a)*W*.38); x.rotate(a); k % 6 ? diamond(x, 0, 0, 6, 9) : diamond(x, 0, 0, 17, 15); x.restore(); }
    x.font = "800 190px EBG"; x.textAlign = "center"; x.fillText("?", m, m + 62); o.drawImage(cut(ink, .6), 0, 0); return out;
  }
  const sub = j.style === "sub", unit = j.style === "unit";
  o.fillStyle = "#000"; o.beginPath(); o.roundRect(0, 0, W, H, 20); o.fill();
  if (j.on) {                            // chosen / on the table: the plate printed in full, the drawing cut out
    x.beginPath(); x.roundRect(7, 7, W - 14, H - 14, 13); x.fill(); x.globalCompositeOperation = "destination-out";
  }
  frame(x, W, H, sub);
  const left = 40, right = unit ? 0.71 * PX : 40, [ls, px] = type(x, j.text, sub ? 47 : 52, {w: W - left - right, lines: sub ? 2 : 1});
  if (unit) { const v = W - 0.6 * PX; x.lineWidth = 3.4; x.beginPath(); x.moveTo(v, 27); x.lineTo(v, H - 27); x.stroke(); diamond(x, v, H/2, 6, 10); }
  x.textAlign = unit ? "left" : "center";
  ls.forEach((t, i) => x.fillText(t, unit ? left : W/2, H/2 + px * .27 + (i - (ls.length - 1) / 2) * px * .92));
  o.drawImage(cut(ink, .36), 0, 0); return out;
}
(async () => {
  let error = "";
  try { document.fonts.add(await new FontFace("EBG", `url(data:font/ttf;base64,${FONT})`, {weight: "400 800"}).load()); } catch (e) { error = "" + e; }
  const put = (id, s) => { const p = document.createElement("p"); p.id = id; p.textContent = s; document.body.append(p); };
  if (!error) for (const j of JOBS) put(j.name, draw(j).toDataURL("image/png").split(",")[1]);
  put("done", error || "ok");
})();
</script></body>"""


def main():
    index = json.loads((ROOT / "catalog" / "index.json").read_text(encoding="utf-8"))
    factions = index["factions"]
    units = [u for f in factions for u in f["units"]]
    texts = {
        "unit": [u["name"] for u in units],
        "sub": ["All models", "Vanilla"] + [s["name"] for f in factions for s in f.get("subfactions") or []],
        "all": ["Spawn all units"],
        "num": [str(n) for n in range(1, max(u["count"] for u in units) + 20)],
        "base": ["?"],
    }
    # Key in labels.json: "<style>:<text>", and "<style>_on:<text>" for chosen / on the table.
    keys, jobs = {}, []
    for style, items in texts.items():
        for text in dict.fromkeys(items):
            for on in (False, True) if style in ("unit", "sub") else (False,):
                key = f"{style}{'_on' if on else ''}:{text}"
                name = f"{style}_{hashlib.md5(f'{LOOK}|{key}'.encode()).hexdigest()[:8]}"
                keys[key] = name
                jobs.append({"name": name, "style": style, "text": text, "on": on, "w": SIZE[style][0], "h": SIZE[style][1]})

    browser = next((b for b in BROWSERS if Path(b).exists()), None)
    font = next((d / FONT for d in FONT_DIRS if (d / FONT).exists()), None)
    if not browser or not font:
        sys.exit("Needs Edge or Chrome, and the font EB Garamond installed.")
    with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as tmp:
        page = Path(tmp) / "art.html"
        page.write_text(PAGE.replace("__JOBS__", json.dumps(jobs)).replace("__FONT__", base64.b64encode(font.read_bytes()).decode()), encoding="utf-8")
        dom = subprocess.run([browser, "--headless", "--disable-gpu", f"--user-data-dir={tmp}/profile", "--virtual-time-budget=60000",
                              "--dump-dom", page.as_uri()], capture_output=True, timeout=120).stdout.decode("utf-8", "replace")
    found = dict(re.findall(r'<p id="([^"]+)">([^<]*)</p>', dom))
    done = found.pop("done", "the page did not finish")
    if done != "ok" or set(found) != set(keys.values()):
        sys.exit(f"Nothing written: {done}, {len(found)} of {len(keys)} images drawn.")
    OUT.mkdir(exist_ok=True)
    for old in OUT.glob("*.png"):
        if old.stem not in found:
            old.unlink()
    for name, data in found.items():
        (OUT / f"{name}.png").write_bytes(base64.b64decode(data))
    (OUT / "labels.json").write_text(json.dumps(keys, ensure_ascii=False, indent=0) + "\n", encoding="utf-8", newline="\n")
    print(f"{len(found)} images, {sum(f.stat().st_size for f in OUT.glob('*.png')) / 1e6:.1f} MB, in {OUT}")


if __name__ == "__main__":
    main()
