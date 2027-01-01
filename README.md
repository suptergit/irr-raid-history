# IRR Raid History

*Your service record in the Intel Center: every raid with hits, kills, map replay and stats.*

A mod for **Incursion: Red River**. It records every raid and adds a **STATS** tab to the Intel Center, the laptop in the hideout. It only reads the game; it does not change gameplay, items or progress.

See [CHANGELOG.md](CHANGELOG.md) for what is new.

## What it shows

### After a raid

A strip on the raid summary screen adds what the game leaves out: body maps of the hits taken and dealt, hits per kill, damage taken and healing in percent of your health, accuracy, your longest kill and more. Small arrows compare with your average, and NEW RECORD marks a personal best.

![The strip on the raid summary screen](docs/images/summary-screen.jpg)

### STATS in the Intel Center

**Overall:** totals and trends over all raids, with a filter per map: extraction rate, kills by faction and body zone, kill distances, hits and damage taken per kill, loot, records over time, and all missions with a search field.

![Overall](docs/images/overall.jpg)

**Raid List:** all raids, newest first, with filters for map and outcome. The selected raid has four views:

- **Summary:** all values, completed missions, cause of death, body maps and the kill list. Click a kill to see its hits, or a body zone to see the kills that belong to it.

  ![Raid List with the Summary of a raid](docs/images/raid-list.jpg)
- **Map:** a replay of your route on the game's own map, at 10x, 30x or 60x. It shows kills, hits taken, your death, medical items, keys, safes and terminals, with the time of day and the weather. Bunker follows your floor. Pick an event in the list to find it on the map and on the timeline. In co-op it also shows the other players, their routes, kills, deaths and revives.

  ![The replay on the map](docs/images/raid-map.jpg)
- **Loadout:** what you carried at the start, drawn like the game's inventory: weapons with attachments, magazines and rounds, gear, pockets and backpack.

  ![Loadout](docs/images/loadout.jpg)
- **Loot & Lost:** what you brought out, and what you lost or used up. After a death, everything you took in is lost. With a provided loadout it says "left in raid" instead.

  ![Loot & Lost](docs/images/loot-and-lost.jpg)

**Weapon Stats:** shots, hits, accuracy and kills per weapon, lethality per ammunition and distance, medical items and armor, for all raids or a single one.

![Weapon Stats](docs/images/weapon-stats.jpg)

**Data:** export and import all raids, or reset. Replace and Reset write a backup first.

Texts are English, or German if the game runs in German.

## Requirements

- Incursion: Red River
- [UE4SS 4.0.0](https://github.com/UE4SS-RE/RE-UE4SS/releases/tag/v4.0.0)

Tested on Linux with Steam Proton, at 1920×1080, 2560×1440 and 5120×1440. Windows installation is documented but untested.

## Installation

There are two ZIPs on the [Releases](../../releases/latest) page:

- **…-with-UE4SS.zip**: the mod and UE4SS 4.0.0. Take this one if you have no UE4SS yet.
- **…-without-UE4SS.zip**: only the mod. Take this one if UE4SS 4.0.0 is already installed, for example for another mod.

1. Close the game.
2. In Steam, right-click **Incursion Red River → Manage → Browse local files**. This opens the folder **PROJECT QUARANTINE**.
3. Open the ZIP and copy its **Test_C** folder into **PROJECT QUARANTINE**. Merge the folders, so there is only one Test_C. You then have `Test_C/Binaries/Win64/ue4ss/Mods/RaidHistory/Scripts/main.lua`.
4. **Linux with Steam Proton only:** in Steam, open **Properties → General → Launch Options** and enter `WINEDLLOVERRIDES="dwmapi=n,b" %command%`. If you already use this override, keep it.
5. Start the game. In the hideout, open the Intel Center: the STATS tab is behind UPGRADES. Play a raid, and its numbers appear after it.

**Update:** copy the new ZIP the same way. Your raids stay, they are in `RaidHistory/*.json`.

**Switch off:** delete `RaidHistory/enabled.txt`. **Remove:** delete the folder `Test_C/Binaries/Win64/ue4ss/Mods/RaidHistory`; this removes your recorded raids as well. Other mods may still need UE4SS.

If nothing shows, look for `[RaidHistory] Version … loaded` in `Test_C/Binaries/Win64/ue4ss/UE4SS.log`.

## Keys

| Key | Effect |
|---|---|
| Left / Right | previous or next page of STATS |
| Space | play or pause the map replay |
| Backspace, mouse back button | one step back within STATS |
| Enter | in the mission search: turn the text into a filter |
| Esc | leave the search field |

## Your data

Everything stays in the mod's folder on your computer. The mod sends nothing anywhere.

| File | Content |
|---|---|
| `raid-<date>-<time>.json` | one raid with all events, including your route |
| `raid-running.json` | the raid being played, saved once a minute, and within 10 seconds after hits and kills; after a crash the mod adds it to the list |
| `history.json` | the list of all raids; keep it, the mod finds the raid files through it |
| `records.json` | personal bests |
| `hideout.json` | missions completed in the hideout that belong to no raid |
| `settings.json` | settings of the map |
| `export-….json`, `backup-….json` | written by the Data page, listed in `exports.json` |
| `import.json` | put someone else's export here to import it |
| `avatar-….png` | Steam pictures of the players in your group, for the Raid List; saved in the hideout |
| `photo-….png` | weapon photos for the Loadout, saved while your inventory is open |
| `history-corrupt-….json` | an unreadable history, kept so nothing is lost |

**Updating:** copy the new version over the old one, your files stay.

## Known limits

- Two hits in the same moment, such as shotgun pellets, count as one.
- Co-op: if you joined someone else's raid, the game does not tell your hits directly. The mod works them out from the impacts of your bullets, so the damage can be an estimate when several players shoot at the same enemy, and grenade hits that do not kill are missing.
- Loot & Lost may miss what changed in the last seconds before the end of a raid.
- Map, Loadout and some values exist only for raids recorded since the mod reads them.
- A weapon has its photo in the Loadout once it was on screen in your open inventory. Otherwise an older photo of it or a placeholder is shown.
- A raid that ends without the summary screen, for example after a crash, may be missing or incomplete.
- Not yet seen in a test: a boss named in DAMAGE TAKEN after it hit you, and a new fracture on the raid summary screen.

## Development

[docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) describes modules, data sources, tests and tools.

## License

GNU General Public License version 3 or later ([LICENSE](LICENSE)): the mod and every changed version of it stay open. The developers of Incursion: Red River may use any part of it in the game without these conditions ([LICENSE-EXCEPTION.md](LICENSE-EXCEPTION.md)).
