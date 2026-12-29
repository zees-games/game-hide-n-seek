extends "hs_bots_survey.gd"

## The stand-ins: hiders that hide and seekers that search, on gs-bot's settings. The map is surveyed once in `_prepare`
## (GSBotNav mesh, GSBotHiding.survey scoring places by sight lines); what each does with it, every tick, is gs-sim's GSSimHideBrain.
## Nobody cheats: a bot knows another body only by seeing or hearing it, the last-hiders beacon being the one exception.

const HsDoors := preload("hs_doors.gd")
const HsNative := preload("hs_native.gd")

## The decisions a subclass may take over: each is asked when, and only when, it is overridden.
const HOOKS: PackedStringArray = ["_hide", "_seek", "_visible_prey", "_goal_place_for"]

## Steps the library takes whole: an override of one is reported, it is no longer asked.
const MOVED: PackedStringArray = [
	"_catch_heard_near", "_hear_steps", "_heard", "_sees", "_hop_batched", "_sight_checked_nearest", "_walk_verified",
	"_write_detour", "_body_clear", "_pass_within", "_step_round_people", "_wants_door",
	"_legacy", "_ensure_search", "_look_while_searching", "_tour", "_tour_next", "_listen", "_finish", "_walk_to", "_look", "_unstick",
	"_hop_and_duck", "_next_corner", "_detour_step", "_door_detour", "_find_detour", "_sidestep_side", "_through_doorway",
	"_note_doorway", "_shut_door", "_open_from_clear", "_plan_open_from_clear", "_plan_shut_from_clear", "_linger_by_door",
	"_give_up_goal", "_pick_spot", "_leave_sealed_spawn", "_note_threat", "_watch_for_seekers", "_nearest_seen_seeker",
	"_seeker_coming", "_flee_spot_for", "_walkable_away", "_sight_nearest", "_sight_sees",
]

## Whether any of [constant HOOKS] is overridden, and which of the two a stock [method _seek] asks for.
var _hooked := false
var _asks_prey := false
var _asks_place := false
## The doors' native state last told a bot's body.
var _doors_state: Object = null


static var _who: RefCounted = GSNativeHooks.make(&"GSSimSides", "no stand-in plays")


func _init(p_game: Node = null) -> void:
	game = p_game
	GSNativeHooks.moved(self, GSNativeHooks.stock(self, "hs_bots.gd"), MOVED, "stand-ins' senses and steps",
		"_hide, _seek, _visible_prey or _goal_place_for")


## What every stand-in presses this tick. Called by the game before the bodies move.
func drive() -> void:
	var players: Dictionary = game.get("players")
	if _who == null or not _who.any(players, &"is_bot"):
		return

	var phase: int = game.get("phase")

	if phase != 0:
		_prepare()

	if not _brain_bind():
		return

	_cache_shut_panels()
	_place_brain()
	var map: Node3D = game.get("map")
	var doors: Object = map.get("doors") if map != null else null
	var world: World3D = game.call("get_world_3d")
	var layout: GSPhysicsLayout = game.get("physics")
	var walls := 1
	var solid := 1

	if layout != null:
		walls = layout.layer_mask(&"world") | layout.layer_mask(&"prop")
		solid = walls | layout.layer_mask(&"toy")

	var swings: Object = doors.native_state() if doors != null else null

	if swings != null and swings != _doors_state:
		swings.set_body(HsPlayer.BODY_RADIUS, HsPlayer.BODY_STEP + 0.1, HsPlayer.BODY_CROUCH, DETOUR_LOOK)

	_doors_state = swings
	_brain.bind_space(world.direct_space_state if world != null else null, solid, walls, _door_rids())

	if not bool(_brain.begin(players, _sides(players), settings().profile, nav,
			swings, doors.native_reach() if doors != null else null,
			int(game.get("_tick")), int(game.get("tick_rate")), phase, float(game.call("seconds_left")), _search_pace())):
		return

	if not _hooked or legacy or phase == 0:
		_brain.run()
	else:
		for turn: Array in _brain.turns():
			if int(turn[2]) == 1:
				_hide(turn[0], turn[1])
			elif phase == 2:
				_seek(turn[0], turn[1])

	for moved: Array in _brain.finish():
		GSLog.info(CHANNEL, "a hider started in a pocket the seekers cannot reach; moved to a spawn they can",
			{"player": moved[0], "spawn": moved[1]})


## Makes the bots' mind in gs-sim, once; false (and said once) without the library, when every stand-in stands still.
func _brain_bind() -> bool:
	if _brain != null or _brain_tried:
		return _brain != null

	_brain_tried = true

	if not _ears_bind():
		return false

	_brain = GSNativeHooks.make(&"GSSimHideBrain", "the stand-ins stand still")

	if _brain == null:
		return false

	_hooked = HsNative.overridden(self, "hs_bots.gd", HOOKS, "stand-ins' decisions")
	_asks_prey = HsNative.overridden(self, "hs_bots.gd", ["_visible_prey"], "whom a seeker goes for")
	_asks_place = HsNative.overridden(self, "hs_bots.gd", ["_goal_place_for"], "where a seeker goes")
	_own_sides = HsNative.overridden(game, "hs_game_state.gd", ["team_of"], "the bots' sides")
	_brain.set_up(game, HsPlayer, _ears,
		PackedFloat64Array([HsPlayer.EYE_HEIGHT, HsPlayer.BODY_RADIUS, HsPlayer.BODY_HEIGHT, HsPlayer.BODY_STEP, HsDoors.REACH]),
		_stream_keys, _command_pair, HsNative.overridden(game, "hs_game_state.gd", ["_clear_between"], "the bots' sight"), _hooked)
	return true


## A stand-in's two random streams: its own, and its aim's.
static func _stream_keys(who: StringName) -> PackedInt64Array:
	var seed := hash(String(who))
	return PackedInt64Array([GSRandomStream.new(seed, &"hs_bot")._key, GSRandomStream.new(seed).stream(&"gs_bot_aim")._key])


static func _command_pair() -> Array:
	return [GSFpsCommand.new(), GSFpsCommand.new()]


## Everybody's side by player id: the game's own table, or [method HsGame.team_of]'s answers when a subclass overrides it.
func _sides(players: Dictionary) -> Dictionary:
	if not _own_sides:
		return game.get("sides")

	var sides := {}

	for id: StringName in players:
		sides[id] = game.call("team_of", id)

	return sides


## Hands gs-sim what the survey knows of the map: once a survey, and again each round (the spawns and the hiders' pool are the round's).
func _place_brain() -> void:
	if _placed and _placed_survey == _surveyed and _placed_bake == _baked and _placed_legacy == legacy:
		return

	_placed = true
	_placed_survey = _surveyed
	_placed_bake = _baked
	_placed_legacy = legacy
	var map: HsMap = game.get("map")
	var starts := PackedVector3Array()
	var spawns := PackedVector3Array()
	var yaws := PackedFloat64Array()
	var chokes := PackedVector3Array()
	var bounds := AABB()

	if map != null:
		starts = _seeker_starts(map)
		var doc: Dictionary = game.get("map_doc")

		for i in range(((doc.get("spawns", {}) as Dictionary).get("hiders", []) as Array).size()):
			var spawn: Array = map.spawn("hiders", i)
			spawns.append(spawn[0])
			yaws.append(float(spawn[1]))

		if legacy:
			bounds = map.call("bounds")

	if annotations != null:
		for choke: Dictionary in annotations.chokepoints:
			chokes.append(choke["at"])

	_brain.set_places({
		"spots": spots, "sweep": sweep, "pool": _hider_pool(starts.slice(0, 2)), "chokepoints": chokes, "seeker_starts": starts,
		"jump_feet": _jump_feet, "hider_spawns": spawns, "hider_yaws": yaws, "annotated": annotations != null,
		# Nothing to hide at yet is waited out; a map with no hiding place at all is not.
		"surveyed": _surveyed == _baked, "legacy": legacy, "bounds": bounds,
	})


## What a hider does this tick, written on [param command]. Override it for hiders of your own; `super` is the stock hider.
func _hide(player: HsPlayer, _command: GSFpsCommand) -> void:
	_brain.hide(player)


## What a seeker does this tick, written on [param command]. Override it for seekers of your own; `super` is the stock seeker.
func _seek(player: HsPlayer, _command: GSFpsCommand) -> void:
	var at := player.controller.state.position
	var prey: HsPlayer = _visible_prey(player, at) if _asks_prey else null
	var place := {}

	if _asks_place:
		place = _goal_place_for(player, _state_of(player), null, at, now(), _own_stream(player.player_id))

	_brain.seek(player, _asks_prey, prey, place)


## The nearest living hider the seeker can see; a hider marked by the game's beacon is known to every seeker.
func _visible_prey(player: HsPlayer, _at: Vector3) -> HsPlayer:
	return _brain.visible_prey(player)


## The place (`{at}`) a seeker is walking to: kept until reached, stale or looked at, else the next of the tour, the search, or any point.
## [param state] is a copy to read, and [param search] is null: what has been looked at is kept in gs-sim.
func _goal_place_for(player: HsPlayer, _bot: Dictionary, _search: GSBotSearch, _at: Vector3, _t: float, _stream: GSRandomStream) -> Dictionary:
	return _brain.goal_place(player)


## The random stream an overridden [method _goal_place_for] draws from, one a stand-in.
func _own_stream(who: StringName) -> GSRandomStream:
	if not _own_streams.has(who):
		_own_streams[who] = GSRandomStream.new(hash(String(who)), &"hs_bot_own")

	return _own_streams[who]


## How well a body crouched at [param at] is hidden, by one measure: `[exposure, enclosure]`, the share of this map's watchers within 30 m
## that see a crouched head there, and the share of sixteen directions with something within 2 m. `headless_bots` holds the hiders to it.
func quality(at: Vector3) -> Array:
	if _watch_eyes.is_empty() and nav.is_baked():
		var stream := GSRandomStream.new(7, &"hs_bot_quality")
		for _i in range(QUALITY_WATCHERS):
			_watch_eyes.append(nav.random_point(stream) + Vector3(0.0, HsPlayer.EYE_HEIGHT, 0.0))
	var head := at + Vector3(0.0, HsPlayer.BODY_CROUCH * 0.85, 0.0)
	var near := 0
	var seen := 0
	for eye in _watch_eyes:
		var d := eye.distance_to(head)
		if d > 30.0 or d < 1.0:
			continue
		near += 1
		if _los(eye, head):
			seen += 1
	var blocked := 0
	for k in range(16):
		var a := float(k) * TAU / 16.0
		if not bool(game.call("_clear_between", head, head + Vector3(cos(a), 0.0, sin(a)) * 2.0, false)):
			blocked += 1
	return [float(seen) / float(near) if near > 0 else 0.5, float(blocked) / 16.0]


## Where the old stand-ins' hiders would have gone on this map: [param count] hiders each
## choosing from the old random survey (gs-bot's own scoring, apart from one another, away from
## the seekers' start), which is the yardstick the annotator's spots are measured against.
func legacy_picks(count: int) -> PackedVector3Array:
	var picks := PackedVector3Array()
	var map: Node3D = game.get("map")
	if map == null or not nav.is_baked():
		return picks
	var stream := GSRandomStream.new(11, &"hs_bot_legacy")
	var old := _random_survey(map, stream, SURVEY_POINTS, SURVEY_PROPS)
	var threats := PackedVector3Array()
	for i in range(2):
		threats.append((map.call("spawn", "seekers", i) as Array)[0])
	for _i in range(count):
		var chosen := GSBotHiding.choose(old, Vector3.ZERO, threats, picks, stream, settings().profile.map_knowledge)
		if not chosen.is_empty():
			picks.append(chosen["at"])
	return picks


func describe() -> Dictionary:
	return {"spots": spots.size(), "survey_ms": snappedf(survey_ms, 0.1), "nav": nav.describe(), "bots": _state.size()}


func describe_lines() -> PackedStringArray:
	var lines := PackedStringArray(["bots  %d hiding spots (%d sweep) in %.0f ms, %d links, %d chokepoints, annotated in %.0f ms%s" % [
		spots.size(), sweep.size(), survey_ms, links_used, annotations.chokepoints.size() if annotations != null else 0, annotate_ms, " (cached)" if annotate_cached else ""]])
	lines.append_array(nav.describe_lines())
	var states := _state
	for id: StringName in states:
		var s: Dictionary = states[id]
		lines.append("  %-10s %-8s goal %s" % [String(id), String(s["mode"]), str((s.get("spot", {}) as Dictionary).get("at", "-"))])
	return lines
