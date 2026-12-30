> [!CAUTION]
> # 🛑 DO NOT CONTACT ME IN GAME ABOUT THIRD-PARTY CONTENT OR ADD-ONS 🛑
> **This means no tells, no party chat, no linkshell chat. Do not bring it up in game at all.**

# Crucible

**Gear A/B testing for FFXI.** Does that new piece really beat what you have? Crucible finds out.

Pick a weapon skill or spell and two sets. Each time you use it, GearSwap puts on **set A**, then **set B**, then A again, and so on. Crucible writes down the damage and tells you which set hits harder, and by how much.

## What you need

* Windower 4
* GearSwap, with a job lua (Selindrile, Mote or your own: all work)

## Install

1. Put this folder in `Windower/addons/Crucible` (with GitHub Desktop, clone it there).
2. In game: `//lua l crucible`
3. Type `//cru install`. This copies one small file, `Crucible-GearSwap.lua`, into `GearSwap/libs`.
4. Open your job lua (or a globals file that every job uses) and add this line near the top:

   ```lua
   include('Crucible-GearSwap.lua')
   ```

5. `//gs reload`

When it works, the Crucible window's title says **GearSwap linked** after you press Start.

## How to test

1. `//cru` (or click the **Cru** button) to open the window.
2. Click **Action** and pick a weapon skill or spell. **Last used** picks the last one you did.
3. Pick **set A** and **set B**. Choose any set from your lua (the list shows the ones that go with your action first), or **Wear now** to use exactly what you have on.
4. Click **Start**, then go fight.
5. Watch the numbers. After at least 5 uses of each set, Crucible gives a verdict:
   * **A wins** or **B wins**: the gap is real.
   * **Leaning**: probably, but keep going.
   * **Too close to call**: no clear difference yet. If it stays that way, the two sets are about the same.
6. Click **Stop** when you're done. Your normal gear rules take over right away.

## Getting a fair answer

* **Same fight, same buffs.** Test both sets on the same kind of monster with the same buffs. Crucible takes turns A, B, A, B, so both sets see the same fight, as long as nothing changes.
* **TP matters for weapon skills.** More TP means more damage. Crucible shows each set's average TP, warns you if they're far apart, and splits the results by TP.
* **Bursts are kept apart.** For spells, magic bursts and normal casts are shown separately, so a lucky burst doesn't tip the result.
* **Misses don't count as zero.** Misses and resists are listed on their own, so they don't drag the damage average down.
* **More uses = a surer answer.** 5 each is the minimum. 15 to 20 each is better.

## What it will never do

* **Swap weapons.** Main, sub and ranged are never changed, because that would cost you TP. Crucible tests armor.
* **Override defense.** While a GearSwap defense mode is on (Sel's F10 and friends), nothing is swapped and nothing is counted.
* **Run by itself.** A test never starts on its own after a reload, login or job change. Press Start again.

## Commands

| Command | What it does |
|---|---|
| `//cru` | Open or close the window |
| `//cru install` | Copy the GearSwap part into `GearSwap/libs` |
| `//cru action <name>` | Pick what to test, e.g. `//cru action Savage Blade` |
| `//cru last` | Test your last weapon skill or spell |
| `//cru a <set>` / `//cru b <set>` | Pick a set by name, e.g. `//cru a precast.WS.Savage Blade.Acc` |
| `//cru wear a` / `//cru wear b` | Use what you're wearing right now |
| `//cru start` / `//cru stop` | Start or stop the test |
| `//cru swap` | Switch A and B |
| `//cru reset` | Clear the numbers (the sets stay) |
| `//cru print` | Results in the chat log |
| `//cru history` | Your last 30 tests |
| `//cru button [on\|off\|reset]` | The **Cru** button that opens the window |

## Files

Crucible only writes into its own `data` folder (settings, the running test, past results, and the list of your set names), plus the one file `//cru install` copies into `GearSwap/libs`.

## License

MIT. See [LICENSE](LICENSE).
