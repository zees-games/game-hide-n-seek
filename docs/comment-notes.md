# Design notes moved out of the code

The longer reasoning that used to sit above code in the files below, kept here when the comment was cut to its summary. Each entry starts with the line that stayed in the code.

## `examples/headless_mapdrop.gd`

- Maps handed to Hide & Seek outside the game (HsMapImport.wire on gs-map's GSMapImport): checked, copied, listed. Through GSMapDropIntake API 26: a map document or a folder of them, dragged onto the window, dropped on the executable or named by `--map-path=`. Each is checked as the catalogue checks one, copied to user://maps and listed at once; anything else is refused out loud with what the game takes, and a client of a server refuses every drop.

## `examples/headless_native_sight.gd`

- The stand-ins' bodies in sight in gs-sim answer exactly as the script does. `HsBots.native_sight` (cvar `hs_native_sight`, on by default). `_sees`, `_nearest_seen_seeker` and `_visible_prey` over every pair of bodies a live round has, on real maps with their walls, props and toys, every few ticks, and every ask the bots make themselves under `sight_verify`. Then what one ask costs either way, and the whole server tick with the mode flipped every few ticks in the same round. First, the cvar: bound through gs-game's `GSGameNativeCvars.register_one`, it flips the static at runtime.

## `game/hs_bots_sight.gd`

- Bodies in sight, natively: gs-sim's GSSimBodySight. Each ask is one call over one table of the tick's bodies, every line of sight the same ray as `_clear_between`. The table is written once a tick before the bots are driven ([method _sight_bind]). `HS_SIGHT_VERIFY=1` asks the script beside every native answer and keeps the script's (`headless_native_sight`).

## `examples/headless_native_walk.gd`

- The stand-ins' step round each other and the door somebody would use, in gs-sim, answer exactly as the script does. Doors: seeded poses, eyes, aims and reaches against `door_for_script`. Both: whole live rounds under `walk_verify` and `reach_verify`, the script beside every ask the bots make, once with the people packed by the sight and once by the walk itself. Then off keeps the script, and a subclass's own `_step_round_people` is the one that runs.

## `game/hs_bots_walk.gd` and `game/hs_doors.gd`, natively

- `_step_round_people` is gs-sim's GSSimCrowdStep: `_walk_bind` loads everybody's feet and flags once a tick, straight after `_sight_bind`, whose arrays it shares, and each bot's step is one call. `_sight_stale` sends both back to the script for the rest of the tick. `is_alive` is asked in script while packing, so an override of it counts. `HS_WALK_VERIFY=1` asks the script beside every step and keeps the script's.
- `door_for` is gs-sim's GSSimDoorReach: `pose_at` writes a panel after posing its body, from the body's own transform. `HS_DOORS_VERIFY=1` is the same check for it.
- Which doors to pose, where a panel is, what it sweeps, and the bots' searches over the doors (`_find_detour`, `_open_door_index_near`) are gs-sim's GSSimDoorState (`HsDoors.native_state`), told of every use, reset and tick rate as they happen. It is made with the map; a script `pose_at` drops it until the next map, because the poses it counts on are then not its own. The `_los` and floor checks after `_find_detour` stay in script.
- `_next_corner` is gs-sim's GSSimBotWalk (`_corner_bind` hands it the tick's space), with the rays of `_body_clear`.
- Every one follows `hs_native_doors` or `hs_native_walk` and that switch's verify, and an override of a ported method (`STATE_HOOKS`, `CORNER_HOOKS`, `DOOR_HOOKS`) keeps its system in script, logged once.

## `game/hs_game_catching.gd`, natively

- `_judge_catching` asks gs-sim's GSSimCatching once a tick for every hider: who touches them, and who watches those nobody touches. The seekers are listed before the first catch of the tick, so one batch gives what asking hider by hider gave. `HS_CATCH_VERIFY=1` asks the script beside every answer and keeps the script's; an override of `_toucher`, `_watcher` or `_clear_between` keeps it in script.

## `HsMapImport.wire` (game/hs_map_import.gd)

- Maps handed to Hide & Seek outside the game (drag, drop or `--map-path=`), through gs-map's GSMapDropIntake. A map document (`.json` of kind `hideseek_map`) or a folder holding some, through GSMapDropIntake (API 30). Solo only: each document is checked as the catalogue checks one ([method HsMapDoc.parse_json]), copied to `user://maps/<id>.json` (read on every start) and joins the open catalogue at once, so M offers it as "<name> (local)". A map document may also sit in a .zip (read in place). Anything else (a converted BSP folder, a text file) is refused out loud with what the game takes. The document finding is gs-map's GSMapDocDrop.
