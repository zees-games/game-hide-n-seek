extends "hs_bots_move.gd"

## Bodies in sight, natively: gs-sim's GSSimBodySight answers [method _sees], [method _nearest_seen_seeker] and
## [method _visible_prey] from one table written per tick ([method _sight_bind]); with no library, [member native_sight]
## off or a body moved mid-tick, the script answers. Details and `HS_SIGHT_VERIFY=1`: docs/comment-notes.md.

const HsPaths := preload("hs_paths.gd")

## True (the default): the native table answers when the library has the module; false: the script. The cvar
## `hs_native_sight` ([constant NATIVE_SWITCHES], bound by the module through gs-game's `GSGameNativeCvars`), read each tick.
static var native_sight: bool = true
## This game's native switches, as gs-game's [constant GSGameNativeCvars.SWITCHES] rows: `[cvar, script path, static name, help]`.
## Rebased, so the module finds this script inside a mounted pack too.
static var NATIVE_SWITCHES: Array[Array] = [
	["hs_native_sight", HsPaths.rebase("res://game/hs_bots_sight.gd"), "native_sight",
		"1: the stand-ins' bodies in sight (sees, nearest seeker, visible prey) are asked of gs-sim over one table a tick when its library is installed (the same answers to the bit); 0: in script. Without the library it is script either way"],
	["hs_native_walk", HsPaths.rebase("res://game/hs_bots_walk.gd"), "native_walk",
		"1: the stand-ins' step round people beside them, their path's next corner and their searches over the doors are asked of gs-sim when its library is installed (the same move to the bit); 0: in script. Without the library it is script either way"],
	["hs_native_doors", HsPaths.rebase("res://game/hs_doors.gd"), "native_reach",
		"1: which door somebody would use, which doors to pose and what a panel sweeps are asked of gs-sim when its library is installed (the same door to the bit); 0: in script. Turning it on again takes effect at the next map. Without the library it is script either way"],
	["hs_native_catch", HsPaths.rebase("res://game/hs_game_catching.gd"), "native_catch",
		"1: who touches and who watches a hider is asked of gs-sim in one call a tick when its library is installed (the same catch to the bit); 0: in script. Without the library it is script either way"],
]
## Ask the script beside every native answer, count and log every difference, and keep the script's.
static var sight_verify := OS.get_environment("HS_SIGHT_VERIFY") == "1"
## Native asks checked against the script under [member sight_verify], and those that differed.
static var sight_checked := 0
static var sight_mismatches := 0

const SIGHT_ALIVE := PERSON_ALIVE
const SIGHT_WATCHING := PERSON_WATCHING
const SIGHT_CAUGHT := 4
const SIGHT_MARKED := 8
## The chest the script looks for: `position + Vector3(0, 0.6, 0)` in [method _sees].
const SIGHT_CHEST := 0.6

var _sight_table: Object = null
var _sight_ray: Object = null
var _sight_tried := false
var _sight_ready := false
## The library takes the bodies' looks (yaw, pitch) and works out their aims.
var _sight_looking := false
var _sight_eyes := PackedVector3Array()
var _sight_forwards := PackedVector3Array()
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
	_sight_looking = _sight_table.has_method(&"set_bodies_looking")  # perf-lint: allow dynamic_call (once, when the table is made)
	return _sight_table


# hot-script: one flag a bot
func _head_ray() -> Object:
	return _sight_ray if _sight_ready and native_sight else null


## Writes the tick's bodies, in the players' order, before the bots are driven. Nothing a bot does in [method drive]
## moves a body but [method _sight_stale]'s callers.
func _sight_bind(players: Dictionary) -> void:
	_sight_ready = false
	if not native_sight or _sight_native() == null:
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
	_sight_forwards.resize(0 if _sight_looking else n)
	_sight_looks.resize(n * 2 if _sight_looking else 0)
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
		if _sight_looking:
			_sight_looks[i * 2] = s.yaw
			_sight_looks[i * 2 + 1] = s.pitch
		else:
			_sight_forwards[i] = GSBotAim.direction(s.yaw, s.pitch)
		_sight_velocities[i] = s.velocity
		_sight_crouch[i] = s.crouch_fraction
		_people_flags[i] = (SIGHT_ALIVE if p.is_alive() else 0) | (SIGHT_WATCHING if p.watching else 0) \
			| (SIGHT_CAUGHT if p.caught else 0) | (SIGHT_MARKED if p.marked else 0)
		_sight_sides[i] = int(game.call("team_of", id))
		_people_index[p] = i
		_sight_bodies[i] = p
		i += 1
	if _sight_looking:
		_sight_ready = bool(_sight_table.call(&"set_bodies_looking", _people_at, _sight_eyes, _sight_looks, _sight_velocities, _sight_crouch, _people_flags, _sight_sides))
	else:
		_sight_ready = bool(_sight_table.call(&"set_bodies", _people_at, _sight_eyes, _sight_forwards, _sight_velocities, _sight_crouch, _people_flags, _sight_sides))  # perf-lint: allow dynamic_call (a library before set_bodies_looking)


## A body moved mid-tick: the script answers until the next [method _sight_bind] and [method _walk_bind].
func _sight_stale() -> void:
	_sight_ready = false
	_walk_ready = false


func _sight_slot(player: HsPlayer) -> int:
	return int(_people_index.get(player, -1)) if _sight_ready else -1


## [method _sees], natively when the table has both.
func _sight_sees(player: HsPlayer, other: HsPlayer) -> bool:
	var w := _sight_slot(player)
	var o := _sight_slot(other)
	if w < 0 or o < 0:
		return _sees(player, other)
	var profile := settings().profile
	var seen := bool(_sight_table.call(&"sees", w, o, profile.fov, profile.sight))
	if sight_verify:
		sight_checked += 1
		var want := _sees(player, other)
		if want != seen:
			sight_mismatches += 1
			push_error("HsBots._sight_sees: native %s, script %s (%s sees %s)" % [seen, want, player.player_id, other.player_id])
			return want
	return seen


## The nearest on [param side] from [param at] that [param player] has in sight, natively: [param prey] false is
## [method _nearest_seen_seeker] (nearer than [param within]), true [method _visible_prey]. [code]false[/code] when the
## table cannot answer (the caller asks the script), else the body or [code]null[/code].
func _sight_nearest(player: HsPlayer, at: Vector3, side: int, within: float, prey: bool) -> Variant:
	var w := _sight_slot(player)
	if w < 0:
		return false
	var profile := settings().profile
	var found := int(_sight_table.call(&"nearest_seen", w, at, side, profile.fov, profile.sight, within, prey))
	return _sight_bodies[found] if found >= 0 else null


## Holds a native nearest to the script's under [member sight_verify]; returns the answer to keep.
func _sight_checked_nearest(native: HsPlayer, script: HsPlayer, what: String, player: HsPlayer) -> HsPlayer:
	sight_checked += 1
	if native != script:
		sight_mismatches += 1
		push_error("HsBots.%s: native %s, script %s (for %s)" % [what, native.player_id if native != null else &"none",
			script.player_id if script != null else &"none", player.player_id])
	return script
