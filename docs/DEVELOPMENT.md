# Development

## Modules

All in `Test_C/Binaries/Win64/ue4ss/Mods/RaidHistory/Scripts/`.

| File | Task |
|---|---|
| `main.lua` | recording, raid detection, keys, files, the loops |
| `report.lua` | turns the recorded events of one raid into numbers |
| `history.lua` | one entry per raid, totals over all raids |
| `records.lua` | personal bests |
| `missions.lua` | mission and objective states before and after a raid |
| `ui.lua` | the strip on the raid summary screen |
| `stats_ui.lua` | the STATS tab and its pages |
| `raidmap.lua` | Raid List → Map: the replay |
| `gearview.lua` | Raid List → Loadout and Loot & Lost |
| `hits.lua` | hits the game does not tell: of a co-op guest, and of two bullets within one look |
| `avatars.lua` | saves the Steam pictures of the group bar in the hideout, for the Raid List |
| `photos.lua` | saves the weapon photos while an inventory is open |
| `bright.lua` | corrects their brightness: reads and writes PNG files in plain Lua |
| `running.lua` | the raid in progress, saved once a minute (10 s after new events) and recovered after a crash |
| `coop.lua` | the other players of a co-op raid: names, colours and their way (`mates`, `mateTrack`) |
| `resources.lua` | hideout resources collected in a raid |
| `prices.lua` | sell value of an item from the game's vendor table |
| `triggers.lua` | the game's signals: inventory changed, item picture ready |
| `gear_icons.lua` | icons that do not follow the game's naming |
| `silhouette.lua` | the soldier of the body maps, trend arrows, laser dot |
| `search.lua` | the mission search on Overall |
| `texts.lua` | English and German texts |
| `json.lua` | JSON reader |

## Where the data comes from

- **Hits and deaths:** `SimpleGameplayAttribute_Health` (`LastDamageData`, `DeathData`, `bIsDead`) of every character, read every 100 ms. Two hits in one frame (shotgun pellets) show as one.
- **Shots:** a hook on `WeaponComponent:SpawnCosmeticBullet_MC`, only for the player's own weapon; the ammunition from `Bullet.BulletDefinition`. Pellets can give more hits than shots, so accuracy is capped at 100 %.
- **Route:** the position once a second, with the game's clock (`IRRWorldManager.RuntimeDayTime`).
- **Maps:** the minimap textures and `IRRMiniMapVolume` of the level.
- **Inventory:** `BP_InventoryComponent.MainContainers` of the player, 3 s after the start, then a second after each change (while shooting at most every 5 s, at least once a minute), read in small steps. Changes are reported by `InventoryComponent:HandleItemUpdated`, finished item pictures by `ItemSnapComponent:OnCaptureItemFinished`; the hooks only leave a note.
- **Weapon photos:** the render target in `W_InventoryItem_C.IconTexture`, about 12 ms each, one per sweep while an inventory is open. The name has a key of the attachments, so a raid finds the picture of its own build.
- **Raid summary:** `W_IRR_RaidSummary_C`, looked for once a second in a raid and every 0.2 s otherwise.

Values are recorded only while a raid runs, until its summary is shown.

## Rules that prevent crashes

- Lua runs in the game thread only. Keys queue their action, the frame loop runs it.
- Textures, sounds and objects of a map are looked up when needed and never kept: the game unloads them, and `pcall` does not catch the crash. The exceptions (characters of the running raid, sky, weather, worn gear) are checked before use and dropped on every map change.
- Arrays and maps of the game's own widgets are not iterated.
- Engine structs are passed on whole, never as Lua tables with missing fields.

## Log

The mod writes to `UE4SS.log` (lines with `[RaidHistory]`): its version when it loads, the start and the end of a raid, completed missions, new records, the strip on the raid summary and every error it caught. `Full health:` names the full health of a character type the first time it is seen.

## Tests

From the repository root, with Lua 5.4 and fake game objects:

```
for t in silhouette report missions stats offline raidmap photos triggers prices running resources modded; do lua5.4 tools/$t-test.lua; done
```

`offline-test.lua` plays a whole raid and writes `*.json` into the mod folder of the repository; delete them before the next run.

## Tools

| File | Task |
|---|---|
| `make-silhouette.py`, `make-arrows.py`, `make-laser.py` | draw the images (Pillow; the silhouette also needs `rsvg-convert`) |
