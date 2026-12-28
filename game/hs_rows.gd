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
## A game's own `_launch` looks for everybody on the ground, not only beside a launcher.
var _own_launch := false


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
	_own_launch = HsNative.overridden(_game, "hs_game.gd", ["_launch"], "the toys' throws")  # perf-lint: allow alloc once per join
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


## Ticks everybody alive and in play: GSSimHideRound.gather takes the commands, the falls and the views, then one native call
## walks everybody. A fall fast enough to stomp is noted in [param falls] first.
func tick(round_tick: Object, tick_number: int, delta: float, falls: Dictionary) -> void:  # perf-lint: allow untyped_array the game's own table
	var stomp: GSStomp = _game.get(&"stomp")  # perf-lint: allow dynamic_call once a tick
	var fast := stomp.rules.min_speed if stomp.rules.enabled else INF
	var hulls: RefCounted = _game.get(&"hull_view")  # perf-lint: allow dynamic_call once a tick
	var rules: GSPlayerBodyRules = _game.get(&"body_rules")  # perf-lint: allow dynamic_call once a tick
	var seen: Variant = hulls.get(&"_behaviours") if hulls != null and rules.solid and rules.unlag else null  # perf-lint: allow dynamic_call once a tick
	var map: Object = _game.get(&"map")  # perf-lint: allow dynamic_call once a tick
	var toys: Object = map.get(&"toys") if map != null else null  # perf-lint: allow dynamic_call once a tick
	var gathered: Array = round_tick.call(&"gather", _game.get(&"players"), _ids, tick_number, delta, fast, seen, toys, _own_launch)  # perf-lint: allow dynamic_call gs-sim is asked by name; one call a tick
	var on: PackedByteArray = gathered[0]
	falls.merge(gathered[1], true)
	if gathered[2]:
		_tick_thrown(on, tick_number, delta)
		return
	_rows.set(&"on", on)  # perf-lint: allow dynamic_call one column for everybody, once a tick
	if seen != null:
		_rows.set(&"views", gathered[3])  # perf-lint: allow dynamic_call one column for everybody, once a tick
	_rows.call(&"tick", tick_number, delta)  # perf-lint: allow dynamic_call an addon script older pins lack; once a tick


## The tick a toy throws somebody: the controllers' own ticks, where the throw is taken.
# hot-script: runs on a tick with a throw, not per tick
func _tick_thrown(on: PackedByteArray, tick_number: int, delta: float) -> void:
	for row in _seated.size():
		if on[row] != 0:
			_game.call(&"step_against_view", _ids[row], tick_number, _seated[row].move_tick.bind(tick_number, delta))  # perf-lint: allow all a toy's throw: the controllers' own ticks, this tick only
