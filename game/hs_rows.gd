extends RefCounted

## The players' movement tick as one native loop: gs-player-controller's roster rows, one row a player, walked by
## GSSimRosterLanes. Each body takes its command ([method HsPlayer.before_tick]), then everybody moves in one call, each against
## the hulls its own view drew when the rules ask. [method ready] is false on an older addon or gs-sim, and while a subclass
## keeps a step of its own: the game then ticks each player itself. A tick on which a toy throws anybody is such a tick too.

const HsPlayer := preload("hs_player.gd")
const HsController := preload("hs_controller.gd")
const HsNative := preload("hs_native.gd")
const ROSTER_ROWS := "res://addons/gs_player_controller/fp/nodes/gs_fps_roster_rows.gd"
## A player's step a subclass may have made its own.
const PLAYER_STEPS: PackedStringArray = ["simulate", "before_tick", "move_tick", "_tick_controller"]

var _game: Object = null
var _rows: RefCounted = null
var _seated: Array[HsPlayer] = []
var _ids: Array[StringName] = []
var _stale := true
var _usable := false


func _init(game: Object) -> void:
	_game = game
	if ResourceLoader.exists(ROSTER_ROWS):
		_rows = (load(ROSTER_ROWS) as GDScript).new()


## Somebody joined or left: the rows are made again before the next tick.
# hot-script: runs when somebody joins or leaves, not per tick
func reseat() -> void:
	_stale = true


## Whether [method tick] may run for [param players] now.
# hot-script: a handful of flags a tick, no loop over players
func ready(players: Dictionary) -> bool:  # perf-lint: allow untyped_array the game's own table
	if _rows == null:
		return false
	if _stale or _seated.size() != players.size():
		_seat(players)
	if not _usable or not (_game.get(&"config") as Object).get(&"native_player_walk"):  # perf-lint: allow dynamic_call the game, held untyped to keep the scripts apart; once a tick
		return false
	var rules: GSPlayerBodyRules = _game.get(&"body_rules")  # perf-lint: allow dynamic_call once a tick
	var hulls: RefCounted = _game.get(&"hull_view")  # perf-lint: allow dynamic_call once a tick
	var view: GSPlayerHullView = null
	if hulls != null:
		view = hulls.get(&"view")  # perf-lint: allow dynamic_call once a tick
		# A client's hulls come from its interpolator, which the rows cannot ask.
		if rules.solid and rules.unlag and not view.is_server:
			return false
	_rows.set(&"rules", rules)  # perf-lint: allow dynamic_call an addon script older pins lack; once a tick
	_rows.set(&"view", view)  # perf-lint: allow dynamic_call an addon script older pins lack; once a tick
	_rows.set(&"bodies", players)  # perf-lint: allow dynamic_call an addon script older pins lack; once a tick
	return _rows.call(&"ready")  # perf-lint: allow dynamic_call an addon script older pins lack; once a tick


# hot-script: runs once after a join or a leave, not per tick
func _seat(players: Dictionary) -> void:  # perf-lint: allow untyped_array the game's own table
	_stale = false
	_seated.clear()
	_ids.clear()
	_usable = not HsNative.overridden(_game, "hs_game_state.gd", ["step_against_view"], "the players' walk")  # perf-lint: allow alloc once per join
	var controllers: Array[GSFpsController] = []  # perf-lint: allow alloc once per join
	var nodes: Array[Node3D] = []  # perf-lint: allow alloc once per join
	for key: StringName in players:
		var player: HsPlayer = players[key]
		_seated.append(player)
		_ids.append(key)
		controllers.append(player.controller)
		nodes.append(player)
		if (player.controller == null or player.controller.get_script() != HsController
				or HsNative.overridden(player, "hs_player.gd", PLAYER_STEPS, "the players' walk")):
			_usable = false
	if _usable:
		_rows.call(&"set_rows", controllers, nodes, _ids)  # perf-lint: allow dynamic_call an addon script older pins lack; once per join


## Ticks everybody alive and in play: commands, then one native call for the movement. A fall fast enough to stomp is noted
## in [param falls] first.
# hot-script: gathers the commands and the falls; the walk and the hulls are GSSimRosterLanes.run
func tick(tick_number: int, delta: float, falls: Dictionary) -> void:  # perf-lint: allow untyped_array the game's own table
	var stomp: GSStomp = _game.get(&"stomp")  # perf-lint: allow dynamic_call once a tick
	var fast := stomp.rules.min_speed if stomp.rules.enabled else INF
	var on := PackedByteArray()
	var thrown := false
	for row in _seated.size():
		var player := _seated[row]
		var moves := player.is_alive() and not player.watching
		if moves:
			var down := -player.controller.state.velocity.y
			if down >= fast:
				falls[_ids[row]] = -down
			moves = player.before_tick(delta)
			if moves and player.controller.is_thrown(tick_number):
				thrown = true
		on.append(int(moves))
	if thrown:
		for row in _seated.size():
			if on[row] != 0:
				_game.call(&"step_against_view", _ids[row], tick_number, _seated[row].move_tick.bind(tick_number, delta))  # perf-lint: allow all a toy's throw: the controllers' own ticks, this tick only
		return
	_rows.set(&"on", on)  # perf-lint: allow dynamic_call one column for everybody, once a tick
	var hulls: RefCounted = _game.get(&"hull_view")  # perf-lint: allow dynamic_call once a tick
	var rules: GSPlayerBodyRules = _game.get(&"body_rules")  # perf-lint: allow dynamic_call once a tick
	if hulls != null and rules.solid and rules.unlag:
		var views := PackedInt64Array()
		for id in _ids:
			var seen: Variant = hulls.call(&"_view_of", id)  # perf-lint: allow all the view each command named; only with unlagged hulls on
			views.append_array(seen if seen != null else [-1, 0, 0, 0])  # perf-lint: allow alloc only with unlagged hulls on
		_rows.set(&"views", views)  # perf-lint: allow dynamic_call one column for everybody, once a tick
	_rows.call(&"tick", tick_number, delta)  # perf-lint: allow dynamic_call an addon script older pins lack; once a tick


## GSSimStompPairs, null with no library: then every faller asks every hull.
var _stomp_pairs: Object = ClassDB.instantiate(&"GSSimStompPairs") if ClassDB.class_exists(&"GSSimStompPairs") else null


## Faller id to the hulls it can have landed on, in the hulls' order, for [method GSStomp.find] to judge;
## empty with no library or a stomp rule of the developer's own.
# hot-script: gathers on a tick with a fall; GSSimStompPairs.under pairs everybody in one call
func stomp_near(hulls: Array, falls: Dictionary) -> Dictionary:  # perf-lint: allow untyped_array the hulls and falls are the games own tables
	var near := {}  # perf-lint: allow alloc only on a tick with a fall

	if _stomp_pairs == null or _game.stomp.get_script() != GSStomp:
		return near

	var slots := {}  # perf-lint: allow alloc only on a tick with a fall
	var feet := PackedVector3Array()  # perf-lint: allow alloc only on a tick with a fall
	var heights := PackedFloat64Array()  # perf-lint: allow alloc only on a tick with a fall
	var widest := 0.0

	for hull: Dictionary in hulls:
		slots[hull["id"]] = feet.size()
		var _f := feet.append(hull["feet"])
		var _h := heights.append(hull["height"])
		widest = maxf(widest, float(hull["radius"]))

	var fallers := PackedInt32Array()  # perf-lint: allow alloc only on a tick with a fall
	var ids: Array[StringName] = []  # perf-lint: allow alloc only on a tick with a fall

	for id: StringName in falls:
		var slot: int = slots.get(_game.players[id].entity_id, -1)

		if slot >= 0:
			var _s := fallers.append(slot)
			ids.append(id)

	var pairs: PackedInt32Array = _stomp_pairs.call(&"under", feet, heights, fallers, 2.0 * widest, _game.stomp.rules.head_tolerance)  # perf-lint: allow dynamic_call gs-sim is asked by name, once a tick

	if pairs.is_empty():
		return near

	var at := 0

	for id: StringName in ids:
		var found: Array = []  # perf-lint: allow all only on a tick with a fall

		for i in pairs[at]:
			found.append(hulls[pairs[at + 1 + i]])

		near[id] = found
		at += pairs[at] + 1

	return near
