extends "hs_bots_move.gd"

## Bodies in sight: gs-sim's GSSimBodySight answers who sees whom ([method _sight_sees], [method _sight_nearest]) from one
## table written per tick ([method _sight_bind]). Without the library nobody is seen.

const HsNative := preload("hs_native.gd")
## The chest looked for: this far over the feet.
const SIGHT_CHEST := 0.6

var _sight_table: Object = null
var _sight_ray: Object = null
var _sight_tried := false
var _sight_ready := false
## The players of the last [method _sight_bind], for [method _sight_stale].
var _sight_players: Dictionary = {}  # perf-lint: allow untyped_array (the game keeps its players in an untyped Dictionary)
## gs-sim's GSSimPlayerRows, which gathers the bodies.
var _sight_rows: Object = null
## The players of the tick by slot.
var _sight_bodies: Array = []  # perf-lint: allow untyped_array (made by gs-sim)
var _sight_teams_known := false
var _sight_own_teams := false


## The native table and its ray, made once; none without the library.
func _sight_native() -> Object:
	if _sight_tried:
		return _sight_table
	_sight_tried = true
	_sight_rows = GSNativeHooks.make(&"GSSimPlayerRows", "no bot sees anybody or steps round them")
	if _sight_rows == null or not GSSim.has(&"body_sight") or not GSSim.has(&"sight"):
		return null
	_sight_ray = ClassDB.instantiate(GSSim.MODULES[&"sight"])
	_sight_table = ClassDB.instantiate(GSSim.MODULES[&"body_sight"])
	_sight_table.call(&"set_sight", _sight_ray)
	_sight_table.call(&"set_rules", FELT_WITHIN, STILL_LOW_SIGHT, SIGHT_CHEST)
	return _sight_table


# hot-script: one flag a bot
func _head_ray() -> Object:
	return _sight_ray if _sight_ready else null


## Writes the tick's bodies, in the players' order, before the bots are driven. Nothing a bot does in [method drive]
## moves a body but [method _sight_stale]'s callers.
func _sight_bind(players: Dictionary) -> void:
	_sight_ready = false
	_sight_players = players
	if _sight_native() == null:
		return
	var world: World3D = game.call("get_world_3d")
	var layout: GSPhysicsLayout = game.get("physics")
	var mask := 1
	if layout != null:
		mask = layout.layer_mask(&"world") | layout.layer_mask(&"prop") | layout.layer_mask(&"toy")
	_sight_ray.call(&"bind", world.direct_space_state if world != null else null, mask, [] as Array[RID], null, null, 0, Vector3.ZERO, 0.0, 0.0)
	var rows: Array = _sight_rows.call(&"bodies", players, _sight_sides(), HsPlayer)
	if rows.is_empty():
		return
	_people_at = rows[0]
	_people_flags = rows[5]
	_sight_bodies = rows[7]
	_people_index = rows[8]
	_sight_ready = bool(_sight_table.call(&"set_bodies_looking", _people_at, rows[1], rows[2], rows[3], rows[4], _people_flags, rows[6]))


## Everybody's side: the game's own table, or a game's `team_of` where it has one of its own.
func _sight_sides() -> Dictionary:
	if not _sight_teams_known:
		_sight_teams_known = true
		_sight_own_teams = HsNative.overridden(game, "hs_game_state.gd", ["team_of"], "the bots' sides")
	if not _sight_own_teams:
		return game.get("sides")
	var out := {}
	for id: StringName in _sight_players:
		out[id] = int(game.call("team_of", id))
	return out


## A body moved mid-tick: the tables are written again.
func _sight_stale() -> void:
	_sight_bind(_sight_players)
	_walk_bind(_sight_ready)


func _sight_slot(player: HsPlayer) -> int:
	return int(_people_index.get(player, -1)) if _sight_ready else -1


## Whether [param player] sees [param other]'s head or chest with its own eyes and settings.
func _sight_sees(player: HsPlayer, other: HsPlayer) -> bool:
	var w := _sight_slot(player)
	var o := _sight_slot(other)
	if w < 0 or o < 0:
		return false
	var profile := settings().profile
	return bool(_sight_table.call(&"sees", w, o, profile.fov, profile.sight))


## The nearest on [param side] from [param at] that [param player] has in sight, nearer than [param within], or null;
## with [param prey] a marked body is known without being seen.
func _sight_nearest(player: HsPlayer, at: Vector3, side: int, within: float, prey: bool) -> HsPlayer:
	var w := _sight_slot(player)
	if w < 0:
		return null
	var profile := settings().profile
	var found := int(_sight_table.call(&"nearest_seen", w, at, side, profile.fov, profile.sight, within, prey))
	return _sight_bodies[found] if found >= 0 else null
