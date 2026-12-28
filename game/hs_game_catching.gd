extends "hs_game_state.gd"
## Who touches and who watches a hider, for [HsGame] (a middle layer, split off for size); never used on its own.

## Who touches or watches whom is asked of gs-sim once a tick over everybody (GSSimHideRound.catching); without the
## library nobody is caught by touch or by sight.

const HsNative := preload("hs_native.gd")

## In the judged answers: this hider was not asked about.
const NOT_JUDGED := -2

## Gathers a tick's rows of the players: who can be caught by whom, who walks into the toys.
var _player_rows: Object = GSNativeHooks.make(&"GSSimPlayerRows", "nobody is caught by touch or by sight, and nobody pushes a toy")
var _catch_table: Object = null
var _catch_walls: Object = null
var _catch_solid: Object = null
var _catch_tried := false
## Asked instead of the judged answers when a game's script overrides them.
var _own_toucher := false
var _own_watcher := false
## This tick's answers, for the overrides that ask the base.
var _judged_hiders: Array[HsPlayer] = []
var _judged_hunting: Array[HsPlayer] = []
var _judged_now := PackedInt32Array()


## A round with an override of its own keeps the tick's answers here for the base to give
## (GSSimHideRound.catching): two numbers for each of [param hiding] (who touches, who watches: a place in
## [param hunting], -1 for nobody, [constant NOT_JUDGED]), or empty when nobody was judged.
func _keep_judged(hiding: Array, hunting: Array, judged: PackedInt32Array) -> void:  # perf-lint: allow untyped_array (from gs-sim)
	_judged_hiders.assign(hiding)
	_judged_hunting.assign(hunting)
	_judged_now = judged


## The place in the tick's hunters of who touches (or, with [param sight], watches) the hider at [param slot], or -1: a
## subclass's own answer.
func _ask_own(slot: int, sight: bool) -> int:
	var hider := _judged_hiders[slot]
	return _judged_hunting.find(_watcher(hider, _judged_hunting) if sight else _toucher(hider, _judged_hunting))


## The native table and its two rays, made once, with this tick's space and rules in them. False without the library.
func _bind_catching() -> bool:
	if not _catch_tried:
		_catch_tried = true
		_own_toucher = HsNative.overridden(self, "hs_game.gd", ["_toucher"], "touches")
		_own_watcher = HsNative.overridden(self, "hs_game.gd", ["_watcher"], "sights")
		if GSSim.has(&"catching") and GSSim.has(&"sight"):
			# Read with get(): a GameSpice Sim without the row is a parse error when it is indexed.
			var modules: Dictionary = GSSim.MODULES  # perf-lint: allow untyped_array (gs-sim's own table)
			_catch_walls = ClassDB.instantiate(modules.get(&"sight", &""))
			_catch_solid = ClassDB.instantiate(modules.get(&"sight", &""))
			_catch_table = ClassDB.instantiate(modules.get(&"catching", &""))
			_catch_table.call(&"set_sights", _catch_walls, _catch_solid)  # perf-lint: allow dynamic_call (once, when the table is made)
	if _catch_table == null or _player_rows == null:
		return false

	# The masks of [method _clear_between].
	var world := get_world_3d()
	var space := world.direct_space_state if world != null else null
	var walls := physics.layer_mask(&"world") if physics != null else 1
	var solid := walls | physics.layer_mask(&"prop") | physics.layer_mask(&"toy") if physics != null else walls
	var none: Array[RID] = []  # perf-lint: allow alloc (one a tick of the seek)
	_catch_walls.call(&"bind", space, walls, none, null, null, 0, Vector3.ZERO, 0.0, 0.0)  # perf-lint: allow dynamic_call (gs-sim is asked by name; one call a tick)
	_catch_solid.call(&"bind", space, solid, none, null, null, 0, Vector3.ZERO, 0.0, 0.0)  # perf-lint: allow dynamic_call (gs-sim is asked by name; one call a tick)
	_catch_table.call(&"set_rules", config.catches_by_touch(), config.catches_by_sight(), config.tag_range, TAG_HEIGHT, config.sight_range, deg_to_rad(config.sight_fov * 0.5))  # perf-lint: allow dynamic_call (gs-sim is asked by name; one call a tick)
	return true


## The seeker of [param hunting] touching [param hider], or null. A hook: with an override each hider is asked here, else
## the library's answer for the whole tick stands and this is never reached.
func _toucher(hider: HsPlayer, hunting: Array[HsPlayer]) -> HsPlayer:
	return _judged_by(hunting, _judged_now, _judged_hiders.find(hider), false)


## The seeker of [param hunting] watching [param hider], or null. A hook, as [method _toucher] is.
func _watcher(hider: HsPlayer, hunting: Array[HsPlayer]) -> HsPlayer:
	return _judged_by(hunting, _judged_now, _judged_hiders.find(hider), true)


func _judged_by(hunting: Array[HsPlayer], judged: PackedInt32Array, slot: int, sight: bool) -> HsPlayer:
	if slot < 0:
		return null

	var found := judged[slot * 2 + int(sight)] if not judged.is_empty() else NOT_JUDGED
	return hunting[found] if found >= 0 else null
