<p align="right"><a href="README.md">← Back to docs</a></p>

# Design notes moved out of the code

The longer reasoning that used to sit above code in the files below, kept here when the comment was cut to its summary. Each entry starts with the line that stayed in the code.

## `examples/headless_mapdrop.gd`

- Maps handed to Hide & Seek outside the game (HsMapImport.wire on gs-map's GSMapImport): checked, copied, listed. Through GSMapDropIntake API 26: a map document or a folder of them, dragged onto the window, dropped on the executable or named by `--map-path=`. Each is checked as the catalogue checks one, copied to user://maps and listed at once; anything else is refused out loud with what the game takes, and a client of a server refuses every drop.

## `game/hs_bots.gd` and `game/hs_doors.gd`, natively

- The stand-ins' whole tick is gs-sim's GSSimHideBrain: hearing, sight, where each goes, the walk, the doors and the command. `drive` makes one call to gather, one to think and one to write back. The script keeps the survey, the settings and four hooks (`_hide`, `_seek`, `_visible_prey`, `_goal_place_for`); each is asked only when a subclass defines it. `_clear_between` and `team_of` overridden on the game are asked too.
- `_goal_place_for` gets a copy of the bot's state and a null search: what has been looked at is kept in gs-sim.
- `door_for` is gs-sim's GSSimDoorReach: `pose_at` writes a panel after posing its body, from the body's own transform.
- Which doors to pose, where a panel is, what it sweeps, and the bots' searches over the doors are gs-sim's GSSimDoorState (`HsDoors.native_state`), told of every use, reset and tick rate as they happen. It is made with the map; a script `pose_at` drops it until the next map, because the poses it counts on are then not its own.
- None has a script twin or a switch: without the library doors stay shut and the stand-ins stand still.

## `game/hs_game_catching.gd`, natively

- `_advance_catching` asks gs-sim (GSSimHideRound.catching, with GSSimCatching for the rays) once a tick for every hider: who touches them, and who watches those nobody touches. The seekers are listed before the first catch of the tick, so one batch gives what asking hider by hider gave. There is no script twin: without the library nobody is caught.

## `HsMapImport.wire` (game/hs_map_import.gd)

- Maps handed to Hide & Seek outside the game (drag, drop or `--map-path=`), through gs-map's GSMapDropIntake. A map document (`.json` of kind `hideseek_map`) or a folder holding some, through GSMapDropIntake (API 30). Solo only: each document is checked as the catalogue checks one ([method HsMapDoc.parse_json]), copied to `user://maps/<id>.json` (read on every start) and joins the open catalogue at once, so M offers it as "<name> (local)". A map document may also sit in a .zip (read in place). Anything else (a converted BSP folder, a text file) is refused out loud with what the game takes. The document finding is gs-map's GSMapDocDrop.
