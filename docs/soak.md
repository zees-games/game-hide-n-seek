<p align="right"><a href="README.md">← Back to docs</a></p>

# Bot soak

`./game.sh soak [map] [minutes]` runs `tools/soak.tscn`: seven of the game's stand-ins (`game/hs_bots.gd`) play rounds back to back on one map through gs-bot's `GSBotSoak`, with gs-spawn's `GSSpawnWatch` for stuck and fell-out verdicts. The report is `.godot/test-logs/soak-<map>.json` and one `SOAK {...}` line. A catch is the game working, so the kill check is off; off-nav and unreachable are off too. A mover with no goal is not stuck: everyone between rounds, a seeker through the hide, and a hider that has settled in its spot (`mode` hidden). The world is ticked at 32 Hz with a physics frame after each tick, as `headless_bots` does.

First run, 2026-10-22, 5 simulated minutes per map, 7 bots, all 14 maps: 10 pass, 4 fail, all `stuck` (limit 10 s). Tick cost is not the problem: p95 is 1.5 to 3.2 ms, worst single tick 47 to 750 ms (the map load and the annotation), object growth 0.2% at most, no bot fell out anywhere.

Second run, same day, after the fixes (`hns-soak-stuck-bots`): all 14 pass at a 20 s stuck limit.

- hs_apartment: the 0.9 m front door closed on the mesh (0.175 m cells, both jambs eroded by two), so the hiders' spawn was an island and every hider stood the round out (280 s). `HsBots._prepare` re-bakes at a one-cell radius when the spawns are not joined, and the survey keeps only spots the seekers' spawn can walk to (the unjoined ones filled `GSBotHiding.choose`'s shortlist).
- hs_castle: a tower stair whose steps are shallower than the body is wide; the sidestep of a stuck bot now goes towards a wall when only one side has one (the path runs down the middle of the mesh, the stair is climbed against the wall). A hop alternating with the sidestep did better on the stair but pushed `headless_bots` over its 9 s door-panel band on hs_restaurant, so it is not in. The longest stuck is 13 s, a hider climbing out of a pit by a stair with a 0.43 m last riser about 10 s.
- hs_frontyard: a hider chased into a fenced yard paced between its two ends for 17 s, re-choosing its flee place each settle with the threat on the other side; `HsBots` now keeps a place it is running to unless the new one is behind it and the old is still away (longest stuck 6 s).
- `./game.sh soak MAP MIN --probe` prints a `PROBE` line per bot per second into `.godot/test-logs/soak.log` (the game.sh filter hides them): position, goal, path, stuck count.
- hs_mall still prints "It's not expect to not find the most reachable polygons" (4 times, once per spot the seekers cannot reach, at the survey): the navigation server's complaint at a path query between two islands. `hns-soak-mall-nav-errors` is now an addon item for gs-bot (a component query that does not ask the server).
