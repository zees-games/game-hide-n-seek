# Design notes moved out of the code

The longer reasoning that used to sit above code in the files below, kept here when the comment was cut to its summary. Each entry starts with the line that stayed in the code.

## `examples/headless_mapdrop.gd`

- Maps handed to Hide & Seek outside the game (HsMapImport.wire on gs-map's GSMapImport): checked, copied, listed. Through GSMapDropIntake API 26: a map document or a folder of them, dragged onto the window, dropped on the executable or named by `--map-path=`. Each is checked as the catalogue checks one, copied to user://maps and listed at once; anything else is refused out loud with what the game takes, and a client of a server refuses every drop.

## `game/hs_bots_sight.gd`

- Bodies in sight, natively: gs-sim's GSSimBodySight. Each ask is one call over one table of the tick's bodies, every line of sight the same ray as `_clear_between`. The table is written once a tick before the bots are driven ([method _sight_bind]).

## `game/hs_bots_walk.gd` and `game/hs_doors.gd`, natively

- `_finish` (GSSimHideTick) steps every bot round people through gs-sim's GSSimCrowdStep: `_walk_bind` loads everybody's feet and flags once a tick, straight after `_sight_bind`, whose arrays it shares, and each bot's step is one call. `is_alive` is asked in script while packing, so an override of it counts.
- `door_for` is gs-sim's GSSimDoorReach: `pose_at` writes a panel after posing its body, from the body's own transform.
- Which doors to pose, where a panel is, what it sweeps, and the bots' searches over the doors (`_find_detour`, `_open_door_index_near`) are gs-sim's GSSimDoorState (`HsDoors.native_state`), told of every use, reset and tick rate as they happen. It is made with the map; a script `pose_at` drops it until the next map, because the poses it counts on are then not its own. The `_los` and floor checks after `_find_detour` stay in script.
- `_next_corner` is gs-sim's GSSimBotWalk (`_corner_bind` hands it the tick's space), with the rays of `_body_clear`.
- None has a script twin or a switch: without the library doors stay shut and bots neither step round each other nor plan past a corner.

## `game/hs_game_catching.gd`, natively

- `_judge_catching` asks gs-sim's GSSimCatching once a tick for every hider: who touches them, and who watches those nobody touches. The seekers are listed before the first catch of the tick, so one batch gives what asking hider by hider gave. There is no script twin: without the library nobody is caught.

## `HsMapImport.wire` (game/hs_map_import.gd)

- Maps handed to Hide & Seek outside the game (drag, drop or `--map-path=`), through gs-map's GSMapDropIntake. A map document (`.json` of kind `hideseek_map`) or a folder holding some, through GSMapDropIntake (API 30). Solo only: each document is checked as the catalogue checks one ([method HsMapDoc.parse_json]), copied to `user://maps/<id>.json` (read on every start) and joins the open catalogue at once, so M offers it as "<name> (local)". A map document may also sit in a .zip (read in place). Anything else (a converted BSP folder, a text file) is refused out loud with what the game takes. The document finding is gs-map's GSMapDocDrop.
