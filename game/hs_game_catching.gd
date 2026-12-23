extends "hs_game_state.gd"
## Who touches and who watches a hider, for [HsGame] (a middle layer, split off for size); never used on its own.

const HsNative := preload("hs_native.gd")

## Who touches or watches whom is asked of gs-sim's GSSimCatching once a tick over everybody ([method _judge_catching]) when the library
## has it, to the script's bit; off (cvar `hs_native_catch`), with no library or with [constant CATCH_HOOKS] defined again, the script answers.
static var native_catch: bool = true
## Asks the script beside every native answer, counts and logs every difference, and keeps the script's.
static var catch_verify := OS.get_environment("HS_CATCH_VERIFY") == "1"
static var catch_checked := 0
static var catch_mismatches := 0

const CATCH_HOOKS: PackedStringArray = ["_toucher", "_watcher", "_clear_between"]
## A hider's middle, over the feet, for a touch's line.
const TOUCH_MIDDLE := Vector3(0.0, 0.9, 0.0)
## In the judged answers: this hider was not asked about.
const NOT_JUDGED := -2

var _catch_table: Object = null
var _catch_walls: Object = null
var _catch_solid: Object = null
var _catch_tried := false


## The tick's touches and sights in one native call: two numbers for each of [param hiding] (who touches, who watches: a place in
## [param hunting], -1 for nobody, [constant NOT_JUDGED]), or empty when the script is to be asked.
func _judge_catching(hiding: Array[HsPlayer], hunting: Array[HsPlayer]) -> PackedInt32Array:
	var judged := PackedInt32Array()
	if not native_catch or hiding.is_empty() or hunting.is_empty() or not _bind_catching():
		return judged

	var feet := PackedVector3Array()
	var eyes := PackedVector3Array()
	var aims := PackedVector3Array()
	for seeker in hunting:
		feet.append(seeker.controller.state.position)
		eyes.append(seeker.eye_position())
		aims.append(seeker.aim_direction())

	var asked := PackedInt32Array()
	var at := PackedVector3Array()
	var low := PackedByteArray()
	for slot in hiding.size():
		var hider := hiding[slot]
		if hider.is_alive() and not hider.watching and not hider.caught and not is_loading(hider.player_id):
			asked.append(slot)
			at.append(hider.controller.state.position)
			low.append(1 if hider.controller.state.crouch_fraction > 0.5 else 0)

	if asked.is_empty() or not bool(_catch_table.call(&"set_hunters", feet, eyes, aims)):  # perf-lint: allow dynamic_call (gs-sim is asked by name; one call a tick)
		return judged
	var found: PackedInt32Array = _catch_table.call(&"judge", at, low)  # perf-lint: allow dynamic_call (gs-sim is asked by name; one call a tick)
	if found.size() != asked.size() * 2:
		return judged

	judged.resize(hiding.size() * 2)
	judged.fill(NOT_JUDGED)
	for i in asked.size():
		judged[asked[i] * 2] = found[i * 2]
		judged[asked[i] * 2 + 1] = found[i * 2 + 1]
	return judged


## The native table and its two rays, made once, with this tick's space and rules in them. False without the library.
func _bind_catching() -> bool:
	if not _catch_tried:
		_catch_tried = true
		if GSSim.has(&"catching") and GSSim.has(&"sight") and not HsNative.overridden(self, "hs_game_catching.gd", CATCH_HOOKS, "catching"):
			# Read with get(): a GameSpice Sim without the row is a parse error when it is indexed.
			var modules: Dictionary = GSSim.MODULES  # perf-lint: allow untyped_array (gs-sim's own table)
			_catch_walls = ClassDB.instantiate(modules.get(&"sight", &""))
			_catch_solid = ClassDB.instantiate(modules.get(&"sight", &""))
			_catch_table = ClassDB.instantiate(modules.get(&"catching", &""))
			_catch_table.call(&"set_sights", _catch_walls, _catch_solid)  # perf-lint: allow dynamic_call (once, when the table is made)
	if _catch_table == null:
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


## Who touches (or, with [param sight], watches) [param hider]: the native answer in [param judged] where there is one, else the script's.
func _judged(hider: HsPlayer, hunting: Array[HsPlayer], judged: PackedInt32Array, slot: int, sight: bool) -> HsPlayer:
	var found := judged[slot * 2 + int(sight)] if not judged.is_empty() else NOT_JUDGED
	if found == NOT_JUDGED:
		return _watcher(hider, hunting) if sight else _toucher(hider, hunting)

	var who: HsPlayer = hunting[found] if found >= 0 else null
	if not catch_verify:
		return who

	catch_checked += 1
	var want := _watcher(hider, hunting) if sight else _toucher(hider, hunting)
	if who != want:
		catch_mismatches += 1
		push_error("HsGame catching %s (sight %s): native %s, script %s" % [hider.player_id, sight, who, want])  # perf-lint: allow string_build (catch_verify only)
	return want


## The first seeker touching [param hider], or null.
func _toucher(hider: HsPlayer, hunting: Array[HsPlayer]) -> HsPlayer:
	var at := hider.controller.state.position

	for seeker in hunting:
		var there := seeker.controller.state.position
		var flat := Vector2(at.x - there.x, at.z - there.z).length()

		if flat > config.tag_range or absf(at.y - there.y) > TAG_HEIGHT:
			continue

		if _clear_between(there + TOUCH_MIDDLE, at + TOUCH_MIDDLE):
			return seeker

	return null


## A seeker who can see [param hider] now, or null: in range, inside their view cone, nothing solid
## between their eyes and the hider's head or chest. Furniture blocks sight, people do not, so a
## seeker standing in front of another seeker has seen the hider too.
func _watcher(hider: HsPlayer, hunting: Array[HsPlayer]) -> HsPlayer:
	var half := deg_to_rad(config.sight_fov * 0.5)
	var crouched := hider.controller.state.crouch_fraction > 0.5
	var head := hider.controller.state.position + Vector3(0.0, 0.7 if crouched else 1.6, 0.0)
	var chest := hider.controller.state.position + Vector3(0.0, 0.45 if crouched else 1.0, 0.0)

	for seeker in hunting:
		var eye := seeker.eye_position()
		var forward := seeker.aim_direction()

		for index in 2:
			var point := head if index == 0 else chest
			var toward := point - eye

			if toward.length() > config.sight_range or toward.length() < 0.01:
				continue

			if forward.angle_to(toward) > half:
				continue

			if _clear_between(eye, point, true):
				return seeker

	return null
