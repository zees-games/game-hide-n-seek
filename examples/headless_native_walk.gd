extends GSGameCheckSuite

const HsConfig := preload("../game/hs_config.gd")
const HsGame := preload("../game/hs_game.gd")
const HsBots := preload("../game/hs_bots.gd")
const HsDoors := preload("../game/hs_doors.gd")

## The stand-ins' step round each other (`HsBots.native_walk`, gs-sim's GSSimCrowdStep) and the door somebody would use
## (`HsDoors.native_reach`, GSSimDoorReach) answer exactly as the script does. What is compared: docs/comment-notes.md.
## With no library the native half is skipped; [code]GS_SIM_REQUIRE_NATIVE=1[/code] (CI) fails instead.

const SECTIONS := 4
const CHECKS := 13
## Without `maps/` linked (CI) both are the practice house.
const MAPS := ["hs_manor", "hs_school"]
const BOTS := 16
const RATE := 60
const LIVE_SECONDS := 40.0
## Pose rounds per map, and asks per round.
const ROUNDS := 30
const ASKS := 60

var _entered := 0
var _finished := 0


## A game's own bots, stepping round nobody.
class StubbornBots:
	extends "../game/hs_bots.gd"

	var asked := 0

	func _step_round_people(_player: HsPlayer, _command: GSFpsCommand, _players: Dictionary) -> void:
		asked += 1


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _run() -> void:
	print("Hide and Seek native walk and doors")
	print("")
	_entered += 1
	print("the library has the step and the door reach")
	_check(HsBots.native_walk and HsDoors.native_reach, "both are on without the game turning them on")
	_check_switch("hs_native_walk")
	_check_switch("hs_native_doors")
	_finished += 1
	if not GSSim.has(&"crowd_step") or not GSSim.has(&"doors"):
		print("  gs-sim's crowd_step and doors modules are not both loaded: the native half is skipped")
		_check(OS.get_environment("GS_SIM_REQUIRE_NATIVE") != "1", "the library is loaded (GS_SIM_REQUIRE_NATIVE=1)")
		_report_sections(_entered, _finished, 1, 4)
		return

	_entered += 1
	await _seeded_doors()
	_finished += 1
	_entered += 1
	await _live_rounds()
	_finished += 1
	_entered += 1
	await _script_only()
	_finished += 1
	_report_sections(_entered, _finished, SECTIONS, CHECKS)


## One check: the named row is there and names a bool static.
func _check_switch(cvar: String) -> void:
	var found := false
	for row: Array in HsBots.NATIVE_SWITCHES:
		if str(row[0]) == cvar:
			var owner := load(str(row[1])) as Script
			found = owner != null and owner.get(StringName(str(row[2]))) is bool
	_check(found, "%s names a bool static that is there" % cvar)


## Seeded poses, eyes, aims and reaches: the native door against the script's.
func _seeded_doors() -> void:
	print("seeded poses, eyes, aims and reaches: native against the script")
	var asked := 0
	var hits := 0
	var unbuilt := 0
	var differ: Array[String] = []
	for map_id: String in MAPS:
		var game := await _new_game(map_id)
		var doors: HsDoors = game.map.doors
		if doors._reach == null:
			unbuilt += 1
		var rng := RandomNumberGenerator.new()
		rng.seed = hash(map_id) ^ 0x5eed
		for round_index in range(ROUNDS):
			_pose_randomly(doors, rng)
			for _ask in range(ASKS):
				var q := _question(doors, rng)
				var native := doors.door_for(q[0], q[1], q[2])
				var script := doors.door_for_script(q[0], q[1], q[2])
				asked += 1
				hits += 1 if native >= 0 else 0
				if native != script and differ.size() < 8:
					differ.append("%s round %d: native %d script %d for %s" % [map_id, round_index, native, script, q])
		_drop(game)
	print("  %d asks, %d found a door" % [asked, hits])
	_check(unbuilt == 0, "every map asks the native table")
	_check(differ.is_empty(), "every ask gives the same door", "; ".join(differ))
	_check(hits > asked / 20 and hits < asked, "the asks found doors and missed them", "%d of %d" % [hits, asked])


## Whole rounds with the script beside every live ask, the walk's table packed by the sight and then by itself.
func _live_rounds() -> void:
	print("live rounds on %s: the script beside every step and every door ask" % ", ".join(MAPS))
	HsBots.walk_verify = true
	HsDoors.reach_verify = true
	HsBots.step_checked = 0
	HsBots.walk_mismatches = 0
	HsDoors.reach_checked = 0
	HsDoors.reach_mismatches = 0
	for map_id: String in MAPS:
		await _play(await _new_game(map_id), LIVE_SECONDS)
	var shared := HsBots.step_checked
	HsBots.native_sight = false
	await _play(await _new_game(MAPS[0]), LIVE_SECONDS)
	HsBots.native_sight = true
	HsBots.walk_verify = false
	HsDoors.reach_verify = false
	print("  %d native steps (%d with the sight off), %d native door asks" % [HsBots.step_checked, HsBots.step_checked - shared, HsDoors.reach_checked])
	_check(shared > 1000, "the bots stepped natively on the sight's table", "%d" % shared)
	_check(HsBots.step_checked - shared > 1000, "and on their own with the sight off", "%d" % (HsBots.step_checked - shared))
	_check(HsBots.walk_mismatches == 0, "no step differed", "%d differed" % HsBots.walk_mismatches)
	_check(HsDoors.reach_checked > 100, "the bots asked for doors natively", "%d" % HsDoors.reach_checked)
	_check(HsDoors.reach_mismatches == 0, "no door ask differed", "%d differed" % HsDoors.reach_mismatches)


## Off, no table is made or written; and a game's own [method HsBots._step_round_people] is the one that runs with it on.
func _script_only() -> void:
	print("off keeps the script, and an override is the one that runs")
	HsBots.native_walk = false
	HsDoors.native_reach = false
	var game := await _new_game(MAPS[0])
	var bots: HsBots = game.bots
	var doors: HsDoors = game.map.doors
	await _play(game, 12.0, false)
	_check(not bots._walk_ready and doors._reach == null, "no native table in script mode")
	_drop(game)
	HsBots.native_walk = true
	HsDoors.native_reach = true
	game = await _new_game(MAPS[0])
	var own := StubbornBots.new(game)
	game.bots = own
	HsBots.walk_verify = true
	HsBots.step_checked = 0
	await _play(game, 12.0, false)
	HsBots.walk_verify = false
	_check(own.asked > 100 and HsBots.step_checked == 0, "an overridden step is asked, the native one is not", "%d, %d" % [own.asked, HsBots.step_checked])
	_drop(game)


func _play(game: HsGame, seconds: float, drop: bool = true) -> void:
	for _tick in range(int(seconds * RATE)):
		game.simulate(1.0 / RATE)
		await get_tree().physics_frame
	if drop:
		_drop(game)


## Every door set off or left at rest, either way, then posed on a tick that leaves some part way.
func _pose_randomly(doors: HsDoors, rng: RandomNumberGenerator) -> void:
	for index in range(doors.count()):
		var since := -1 if rng.randf() < 0.4 else rng.randi_range(0, 120)
		doors.apply(index, rng.randf() < 0.5, rng.randf() < 0.5, since)
	doors.pose_at(rng.randi_range(0, 200))


## `[eyes, aim, reach]`: eyes round a random door (sometimes in its panel), an aim at it, anywhere or nowhere.
func _question(doors: HsDoors, rng: RandomNumberGenerator) -> Array:
	var middle := (doors.doors[rng.randi_range(0, doors.count() - 1)]["body"] as Node3D).transform.origin
	var eyes := middle
	if rng.randf() > 0.03:
		eyes += Vector3(rng.randf_range(-3.0, 3.0), rng.randf_range(-1.0, 1.2), rng.randf_range(-3.0, 3.0))
	var aim := Vector3.ZERO
	var pick := rng.randf()
	if pick < 0.45:
		aim = (middle - eyes) * rng.randf_range(0.2, 3.0) + Vector3(rng.randfn(), rng.randfn(), rng.randfn()) * 0.3
	elif pick < 0.95:
		aim = Vector3(rng.randfn(), rng.randfn(), rng.randfn()) * rng.randf_range(0.1, 4.0)
	return [eyes, aim, HsDoors.REACH if rng.randf() < 0.5 else rng.randf_range(0.0, 4.0)]


func _new_game(map_id: String) -> HsGame:
	var config := HsConfig.new()
	config.warmup_seconds = 0.0
	config.intermission_seconds = 0.0
	config.minimum_players = 0
	config.keep_progress = false
	config.hide_seconds = 10.0
	config.map_ids = PackedStringArray([map_id])
	config.seed_value = 20261223
	var game := HsGame.new()
	game.config = config
	game.tick_rate = RATE
	game.authoritative = true
	game.register_service = false
	add_child(game)
	game.set_physics_process(false)
	var _set := GSBotSettings.of(game).set_difficulty("medium")
	await get_tree().physics_frame
	for i in range(BOTS):
		var bot := game.add_player(StringName("u%d" % (900 + i)), "Bot%d" % i)
		bot.is_bot = true
	game.start()
	return game


func _drop(game: HsGame) -> void:
	remove_child(game)
	game.free()
