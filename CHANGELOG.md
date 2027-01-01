# Changelog

## 1.1.1

- Missions: faction and reputation show the names of the game, UICS, VLF and IGC, instead of the internal tags BLUEFOR, GREYFOR and OPFOR. This applies to raids already recorded as well.

## 1.1.0

Co-op

- Hits dealt are recorded when you join someone else's raid. Before, a guest always had 0 hits and 0 % accuracy, because the game tells the hits to the host only. The mod works them out from the impacts of your bullets and the health of the enemies. Grenade hits that do not kill are still missing for a guest.
- Raids already recorded as a guest cannot be corrected.
- Raid map: the other players with their own colour, route and arrow, and their kills, deaths and revives on the map, the timeline and the event list. The legend switches their names and events on and off.
- Raid List: the Steam pictures of the players who were with you.

All raids

- Automatic fire: when two bullets struck the same enemy within a tenth of a second, only one counted. Now both do, so the accuracy of new raids can be a little higher.
- Raid map: the columns of the event list line up for weather changes and terminals.

## 1.0.7

- Loadout and Loot & Lost: items added by other mods now show their picture, also in raids already recorded, as long as that mod is installed.
- Weapons and gear of other mods are recognised by the game's own item tag, wherever the mod keeps them: a modded weapon is listed as a weapon with its attachments and gets a photo. This applies to new raids.

## 1.0.6

- Raid summary screen: with faction bars under the raid values the strip ran into the values. It now moves up to make room, and is slightly smaller only with three bars. The death details count as well.
- If a bar appears after the strip, the strip moves softly to its new place.

## 1.0.5

- A deadly fall reads "Fall" on the raid summary screen. Before, KILLED BY said "Own fire" and "?". Bleeding out reads "Bled out".
- Raid List and raid map name a fall as well: in the row of your death, the hits taken, the damage by source and the event list.

## 1.0.4

- Raid map: events of the same second stay in the order they happened, and the end of the raid comes last. Before, the list could show Death above the hit that caused it.

## 1.0.3

- Raid summary screen: the headline stands in its place from the first moment and no longer slides up when the strip appears.
- The strip on the raid summary screen fades in softly.

## 1.0.2

- STATS before the first raid (or after Reset) shows "No raids recorded yet. STATS fills up after your first raid." instead of an empty page. Data stays usable, so a backup can be brought back.

## 1.0.1

- Two downloads: with UE4SS 4.0.0, or only the mod. Both have an INSTALL.txt.
- Ctrl+F8 and Ctrl+F10 removed: they were test aids. STATS opens with a click on its tab.
- README: installation step by step, for Windows and Linux with Steam Proton. The mod needs UE4SS 4.0.0 (the README named an older build).

## 1.0.0

First release.

- Records every raid: hits taken and dealt with body zones, kills with distance and weapon, shots and ammunition, healing, distance moved, bleedings, fractures, armour wear, missions, loadout, loot and losses, resources, the route on the map, time of day and weather.
- A strip on the raid summary screen: body maps, hits per kill, damage taken and healing in percent, accuracy, longest kill, comparison with your average and NEW RECORD.
- A STATS tab in the Intel Center with four pages:
  - Overall: totals, trends, distance histogram, records over time and all missions with a search.
  - Raid List: Summary, Map replay, Loadout and Loot & Lost for every raid.
  - Weapon Stats: accuracy, kills and lethality by ammunition and distance.
  - Data: export, import and reset.
- The raid in progress is saved regularly, so a crash does not lose it.
- English texts, German when the game runs in German.

Not yet seen in a test: a boss named in DAMAGE TAKEN after it hit you, and a new fracture on the raid summary screen.
