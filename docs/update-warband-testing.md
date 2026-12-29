# Installing and testing "Update warband"

For someone new to Tabletop Simulator (TTS) modding. Steps marked **(unverified)** describe TTS menus or
behaviour that this repo's files don't confirm: wording may differ in your version.

"The repo folder" is where this project is on your PC. Run every command from there.

## 1. Back up, and use a separate test save

1. Close TTS.
2. Copy your whole `Saves` folder somewhere else. It also holds `Saved Objects`.
   - Linux (native TTS): `~/.local/share/Tabletop Simulator/Saves`
   - Windows: `Documents/My Games/Tabletop Simulator/Saves`

   On Linux, for example:

   ```
   cp -r "$HOME/.local/share/Tabletop Simulator/Saves" "$HOME/tts-saves-backup"
   ```
3. Do everything below in a save of its own, e.g. "TC update test". Never overwrite a real game's save. **(unverified)** In
   TTS: Games > Save & Load > Save Game, and give it a new name.

## 2. Automated tests

**Without TTS** (needs `lua`; takes a moment):

```
lua tools/test_update.lua
```

A pass ends with `33 passed, 0 failed`.

**In the live game:**

1. Terminal 1, and leave it running:

   ```
   python tools/tts_bridge.py listen
   ```

   It should say `Listening on 127.0.0.1:39998` and `Serving ... on http://127.0.0.1:8765`.
2. Start TTS and open an **empty** game with a table. The test makes its own objects and removes them.
   Don't run it in a real game.
3. Terminal 2:

   ```
   python tools/tts_spawner_test.py
   ```
4. TTS asks whether the script may connect to `127.0.0.1:8765`. That is your own PC. Allow it. The first run
   may fail while it waits for you: run the test again.
5. A pass is a `PASS` line for every check and `0 failed` on the last line. The new checks start with
   `update:`. Two other checks also start that way: they test the spawner's own automatic update.
   `SKIP clear all` means other spawned models were on the table.

`no answer from TTS` or `Connection refused` means that terminal 1 isn't running or no game is loaded.

## 3. Install it by hand

Don't use `python tools/tts_bridge.py push`: TTS 2.0 stops scripts that change other objects' scripts.

1. **Stop the listener** (Ctrl+C in terminal 1). While it runs, TTS can send scripts to it instead of opening
   the in-game editor.
2. Load the TC Miniatures Workshop mod and save it as your test save (section 1).
3. **(unverified)** Right-click the spawner (the tile with the Sword Saint art) > Scripting > Scripting Editor.
   Make sure the tab is the spawner's, **not Global**. Its script starts with `-- TC MINIATURES - SPAWNER`.
4. Open `tts/spawner.lua` from the repo folder in a text editor, select all and copy.
5. In the TTS editor select all, paste over it, then press **Save & Play**. The table reloads.
6. If TTS asks for internet access to GitHub, choose **Allow Always**. No question, but the status says "Not
   connected yet"? Click the shield icon at the bottom left, allow it, then **Reload catalog** on the console.
7. The status says "Catalog version ... loaded", and there is a new **Update** icon under the spawner.

**Automatic updates:** this script still looks at the original project for updates. When a newer spawner is
published there, yours replaces itself with it on load and Update warband is gone. Paste it again if that
happens. Pointing `RAW_BASE` at your own fork stops it.

## 4. Keep it

- **The table:** save the game again under your test name.
- **The spawner alone, for other games:** **(unverified)** right-click it > Save Object, and name it. Later: Objects >
  Saved Objects > click it. Clear all first: the spawner remembers the platforms it had on the table, so a copy
  saved with some would leave gaps for them in a new game.

## 5. Checklist

The Update area is to the right of the Extend UI area and beyond the spawn area. Its right edge is about 34"
from the spawner, so leave room on the table.

**Set up**

- [ ] In Trench Companion make a small warband: a few members with **their own names**, two unnamed ones of the same
      type with different equipment, and one you will remove. Save.
- [ ] Export Warband, style "TTS JSON", Copy to Clipboard. Make a code on the page shown under **Import**, then import it.
- [ ] Take all models off the platform. Their activation icons appear.
- [ ] Drop a die on one, put a token on one (if you have one that these models accept), and activate one.

**Change and update**

- [ ] In Trench Companion: change one named member's equipment, add a member, remove one. Export and make a new code.
- [ ] Click **Update** and put **all** the warband's models into the area. Nothing happens yet. A model left outside
      counts as missing and gets a second copy.
- [ ] Paste the new code and press **Update warband**.

**Check**

- [ ] The changed member has its new equipment in its description, and the same place, look, die, token and
      activation as before. Picking it up still carries the die.
- [ ] The new member stands on a new platform that doesn't overlap another.
- [ ] The removed member's model is still there, and the status (or the chat) lists it as "Not in the code".
- [ ] The two unnamed members are fine: at most one of them changed.

**Duplicates, errors, saving**

- [ ] Change the equipment of **both** unnamed members, make a code and update: both stay as they are and are listed
      under "Can't tell apart". No extra models appear.
- [ ] Paste `hello` and press the button: "That isn't a warband code", nothing changed.
- [ ] Take all models out and update with a good code: "No models in the Update area", nothing changed. Put them back and
      press again without pasting: it works.
- [ ] Save, load the save, and update once more with another change. It still works, dice included.
- [ ] Clear all: models on platforms go, models you took off stay. Update those once more: they are still matched.
- [ ] Still working as before: a normal import, swapping a model on the import platform, and Extend UI.

## 6. When something goes wrong

**Where errors are:** in the chat, and in the console (the `~` key **(unverified)**). The spawner's own errors start
with `[TC Spawner]`. For a file with all of them, run the listener (section 2) and repeat the problem: everything is
written to `tts.log` in the repo folder.

| You see | Do this |
|---|---|
| "Still busy" that never ends | An error stopped a job. Copy it from the chat, then save and load the game. |
| "belongs to ..., so nothing was changed" | The code is for another warband, or the models weren't imported from one. |
| Members spawned twice | Their models weren't in the area, were from another warband, or you renamed the member in Trench Companion (a new name counts as a new member). Delete the extra ones. |
| "Can't tell apart" | Give those members their own names in Trench Companion. The models on the table still have the old name, so this once edit their name in TTS to match, or delete them and update again. |
| The Update icon is gone | The automatic update replaced the script (section 3). Paste it again. |

**What to send for help:** the error text, the status text, what you did just before, the old and new code,
and `tts.log` if you have it. The codes contain your warband's name and members.

**Go back to the original:**

- Load the Workshop mod again: it still has the original spawner.
- Or paste the original script as in section 3. This writes it to a file and changes nothing in the repo folder's
  scripts: `git show ae8b388:tts/spawner.lua > spawner-original.lua`
- Your games: close TTS and copy your backup of `Saves` back.
