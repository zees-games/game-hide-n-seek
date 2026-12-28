extends "hs_bots_move.gd"

## Bodies in sight: gs-sim's GSSimBodySight answers who sees whom ([method _sight_sees], [method _sight_nearest]) from one
## table written per tick ([method _sight_bind]). Without the library nobody is seen.

const SIGHT_ALIVE := PERSON_ALIVE
const SIGHT_WATCHING := PERSON_WATCHING
const SIGHT_CAUGHT := 4
const SIGHT_MARKED := 8
## The chest looked for: this far over the feet.
const SIGHT_CHEST := 0.6

var _sight_table: Object = null
var _sight_ray: Object = null
var _sight_tried := false
var _sight_ready := false
## The players of the last [method _sight_bind], for [method _sight_stale].
var _sight_players: Dictionary = {}  # perf-lint: allow untyped_array (the game keeps its players in an untyped Dictionary)
var _sight_eyes := PackedVector3Array()
var _sight_looks := PackedFloat64Array()
var _sight_velocities := PackedVector3Array()
var _sight_crouch := PackedFloat64Array()
var _sight_sides := PackedInt32Array()
var _sight_bodies: Array[HsPlayer] = []


## The native table and its ray, made once; none without the library.
func _sight_native() -> Object:
	if _sight_tried:
		return _sight_table
	_sight_tried = true
	if not GSSim.has(&"body_sight") or not GSSim.has(&"sight"):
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
	var n := players.size()
	_people_at.resize(n)
	_people_flags.resize(n)
	_people_index.clear()
	_sight_eyes.resize(n)
	_sight_looks.resize(n * 2)
	_sight_velocities.resize(n)
	_sight_crouch.resize(n)
	_sight_sides.resize(n)
	_sight_bodies.resize(n)
	var i := 0
	for id: StringName in players:
		var p: HsPlayer = players[id]
		if p.controller == null:
			return
		var s := p.controller.state
		_people_at[i] = s.position
		_sight_eyes[i] = p.eye_position()
		_sight_looks[i * 2] = s.yaw
		_sight_looks[i * 2 + 1] = s.pitch
		_sight_velocities[i] = s.velocity
		_sight_crouch[i] = s.crouch_fraction
		_people_flags[i] = (SIGHT_ALIVE if p.is_alive() else 0) | (SIGHT_WATCHING if p.watching else 0) \
			| (SIGHT_CAUGHT if p.caught else 0) | (SIGHT_MARKED if p.marked else 0)
		_sight_sides[i] = int(game.call("team_of", id))
		_people_index[p] = i
		_sight_bodies[i] = p
		i += 1
	_sight_ready = bool(_sight_table.call(&"set_bodies_looking", _people_at, _sight_eyes, _sight_looks, _sight_velocities, _sight_crouch, _people_flags, _sight_sides))


## A body moved mid-tick: the tables are written again.
func _sight_stale() -> void:
	_sight_bind(_sight_players)
	_walk_bind(_sight_players, _sight_ready)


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
