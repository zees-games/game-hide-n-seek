extends "hs_bots_survey.gd"

## The doors, the corners and the walking helpers of [HsBots] (a middle layer, split off for size); never loaded on its own.

## The people stepped round are asked of gs-sim's GSSimCrowdStep over the tick's people ([method _walk_bind]), the searches over
## the doors of its GSSimDoorState and the corners of its GSSimBotWalk; without the library a bot walks its path's first corner.

const PERSON_ALIVE := 1
const PERSON_WATCHING := 2
## How near and within what height somebody is stepped round, and how much that weighs against the move.
const ROUND_WITHIN := 1.1
const ROUND_HEIGHT := 1.5
const ROUND_WEIGHT := 2.0
## A corner within this height of the feet is on the bot's level.
const CORNER_LEVEL := 0.9

## The tick's people in the players' order: feet, flags (the bits above, and the sight's), and each player's slot.
var _people_at := PackedVector3Array()
var _people_flags := PackedInt32Array()
var _people_index: Dictionary[HsPlayer, int] = {}
var _walk_table: Object = null
var _walk_tried := false
var _walk_ready := false
var _corner_ray: Object = null
var _corner_walker: Object = null
var _corner_tried := false
var _corner_ready := false
## The door state last given a bot's body.
var _doors_state: Object = null
## What [method _find_detour] found: the two waypoints, the free edge at waist height, and the ends of the two lines to look along from it.
var _detour_points := PackedVector3Array()


## Hands the tick's people to the native table before the bots are driven; [param packed] when the sight already wrote them this tick.
func _walk_bind(players: Dictionary, packed: bool) -> void:  # perf-lint: allow untyped_array (the game keeps its players in an untyped Dictionary)
	_walk_ready = false
	_corner_ready = false
	_corner_bind()
	if not _walk_tried:
		_walk_tried = true
		if GSSim.has(&"crowd_step"):
			# Read with get(): a GameSpice Sim without the row is a parse error when it is indexed.
			var modules: Dictionary = GSSim.MODULES  # perf-lint: allow untyped_array (gs-sim's own table)
			_walk_table = ClassDB.instantiate(modules.get(&"crowd_step", &""))
			_walk_table.call(&"set_rules", ROUND_WITHIN, ROUND_HEIGHT, ROUND_WEIGHT)  # perf-lint: allow dynamic_call (once, when the table is made)
	if _walk_table == null or (not packed and not _pack_people(players)):
		return
	_walk_ready = bool(_walk_table.call(&"load", _people_at, _people_flags, PERSON_ALIVE | PERSON_WATCHING, PERSON_ALIVE))  # perf-lint: allow dynamic_call (gs-sim is asked by name; one call a tick)


## The native corner walk and its ray, made once, then the tick's space handed to the ray.
func _corner_bind() -> void:
	if not _corner_tried:
		_corner_tried = true
		if GSSim.has(&"bot_walk") and GSSim.has(&"sight"):
			var modules: Dictionary = GSSim.MODULES  # perf-lint: allow untyped_array (gs-sim's own table)
			_corner_ray = ClassDB.instantiate(modules.get(&"sight", &""))
			_corner_walker = ClassDB.instantiate(modules.get(&"bot_walk", &""))
			_corner_walker.call(&"set_sight", _corner_ray)  # perf-lint: allow dynamic_call (once, when it is made)
			_corner_walker.call(&"set_rules", HsPlayer.BODY_RADIUS, HsPlayer.BODY_STEP, CORNER_CLOSE, CORNER_LEVEL)  # perf-lint: allow dynamic_call (once, when it is made)
	if _corner_walker == null:
		return
	var world := (game as Node3D).get_world_3d()  # perf-lint: allow singleton_lookup (once a tick)
	var space := world.direct_space_state if world != null else null  # perf-lint: allow singleton_lookup (once a tick)
	_corner_ray.call(&"bind", space, _body_mask(), _door_rids(), null, null, 0, Vector3.ZERO, 0.0, 0.0)  # perf-lint: allow dynamic_call (gs-sim is asked by name; one call a tick)
	_corner_ready = true


func _body_mask() -> int:
	var physics: GSPhysicsLayout = game.get("physics")  # perf-lint: allow dynamic_call (once a tick)
	return physics.layer_mask(&"world") | physics.layer_mask(&"prop") if physics != null else 1


## [param doors]' native state, knowing a bot's body, or null without the library.
func _doors_table(doors: Object) -> Object:
	var state: Object = doors.call(&"native_state")  # perf-lint: allow dynamic_call (the map's doors, asked by name as everywhere here)
	if state != null and state != _doors_state:
		state.call(&"set_body", HsPlayer.BODY_RADIUS, HsPlayer.BODY_STEP + 0.1, HsPlayer.BODY_CROUCH, DETOUR_LOOK)  # perf-lint: allow dynamic_call (once a map)
	_doors_state = state
	return state


func _pack_people(players: Dictionary) -> bool:  # perf-lint: allow untyped_array (the game keeps its players in an untyped Dictionary)
	_people_at.resize(players.size())
	_people_flags.resize(players.size())
	_people_index.clear()
	var i := 0
	for id: StringName in players:
		var p: HsPlayer = players[id]
		if p.controller == null:
			return false
		_people_at[i] = p.controller.state.position
		_people_flags[i] = (PERSON_ALIVE if p.is_alive() else 0) | (PERSON_WATCHING if p.watching else 0)
		_people_index[p] = i
		i += 1
	return true


## `[door, points]`: two points round the free edge of the open door panel between [param at] and [param corner] (one this side, one past it),
## or `[-1, empty]` when no panel is in the way (the next stretch of the walk crosses it) or no floor round its edge.
func _door_detour(at: Vector3, corner: Vector3, seeker: bool = false) -> Array:
	var map: Node3D = game.get("map")
	var doors: Object = map.get("doors") if map != null else null
	var index := -1
	if doors != null and int(doors.call("count")) > 0:
		index = _find_detour(doors, at, corner)
	if index < 0:
		return [-1, PackedVector3Array()]
	var out := _detour_points.slice(0, 2)
	# Room past the free edge for a body: a gap narrower than a body (the edge near a wall)
	# is no way round, and a bot tried it for a minute in a flat's corridor.
	if not _los(_detour_points[2], _detour_points[3]):
		return [index, PackedVector3Array()]
	# A seeker only: the gap between the free edge and a wall or fence on the detour's side must take a body, or the first waypoint
	# wedges it. A fleeing hider keeps the old behaviour: a door-only result left it wedged against the panel.
	if seeker and not _los(_detour_points[2], _detour_points[4]):
		return [index, PackedVector3Array()]
	if nav.is_ready():
		for i in range(out.size()):
			var floor_at := nav.closest(out[i])
			if Vector2(floor_at.x - out[i].x, floor_at.z - out[i].z).length() > 0.45 or absf(floor_at.y - at.y) > HsPlayer.BODY_STEP + 0.1:
				# No way round (the free edge is against a wall): the door, but no points.
				return [index, PackedVector3Array()]
			out[i] = floor_at
	return [index, out]


## The door whose open panel the walk from [param at] to [param corner] crosses, or -1; how to go round it is in [member _detour_points].
func _find_detour(doors: Object, at: Vector3, corner: Vector3) -> int:
	var table := _doors_table(doors)
	if table == null:
		return -1
	var index := int(table.call(&"detour", at, corner, int(game.get("_tick"))))  # perf-lint: allow dynamic_call (gs-sim is asked by name; one call a bot)
	if index >= 0:
		_detour_points = table.call(&"detour_points")  # perf-lint: allow dynamic_call (only with a panel in the way)
	return index


func _door_fraction(index: int) -> float:
	var map: Node3D = game.get("map")
	var doors: Object = map.get("doors") if map != null else null
	return float(doors.call("fraction", index, int(game.get("_tick")))) if doors != null else 0.0


func _next_corner(state: Dictionary, at: Vector3) -> Vector3:
	var path: PackedVector3Array = state["path"]
	if path.is_empty():
		return at
	var corner: int = state["corner"]
	if _corner_ready:
		corner = int(_corner_walker.call(&"next_corner", path, corner, at))  # perf-lint: allow dynamic_call (gs-sim is asked by name; one call a bot)
	state["corner"] = corner
	return path[mini(corner, path.size() - 1)]


## Moves along [param world_dir] (flat) whatever way the view is turned.
static func _walk(command: GSFpsCommand, world_dir: Vector3) -> void:
	var flat := Vector3(world_dir.x, 0.0, world_dir.z)
	if flat.length() < 0.01:
		command.move = Vector2.ZERO
		return
	flat = flat.normalized()
	var yaw := deg_to_rad(command.yaw)
	var forward := Vector3(-sin(yaw), 0.0, -cos(yaw))
	var right := Vector3(cos(yaw), 0.0, -sin(yaw))
	command.move = Vector2(flat.dot(right), flat.dot(forward)).limit_length(1.0)


## Steps round anybody within a metre: people pass through people here, and a bot that walks
## through somebody walks through their camera.
func _step_round_people(player: HsPlayer, command: GSFpsCommand, players: Dictionary) -> void:
	if command.move.length() < 0.1:
		return
	var slot := int(_people_index.get(player, -1)) if _walk_ready else -1
	if slot >= 0:
		command.move = _walk_table.call(&"step", slot, command.move, command.yaw)  # perf-lint: allow dynamic_call (gs-sim is asked by name; one call a bot)


## Opens a shut door it is walking into, and leaves open ones alone. Released between presses,
## so the game sees an edge.
func _wants_door(player: HsPlayer, command: GSFpsCommand) -> bool:
	var map: Node3D = game.get("map")
	var doors: Object = map.get("doors") if map != null else null
	if doors == null or int(doors.call("count")) == 0 or command.move.length() < 0.1 or player.wants_use:
		return false
	var yaw := deg_to_rad(command.yaw)
	var forward := Vector3(-sin(yaw), 0.0, -cos(yaw))
	var right := Vector3(cos(yaw), 0.0, -sin(yaw))
	var going := (forward * command.move.y + right * command.move.x).normalized()
	var index: int = doors.call("door_for", player.eye_position(), going, 1.6)
	return index >= 0 and not bool(doors.call("is_open", index)) and not bool(doors.call("moving", index, int(game.get("_tick"))))


## Which way to step aside when caught on something ahead: towards a wall within a body's width when there is one on one side only,
## else by chance. A stair along a wall is climbed against the wall; the path runs down the middle of the mesh.
func _sidestep_side(at: Vector3, ahead: Vector3, stream: GSRandomStream) -> float:
	if ahead.length() > 0.01:
		var waist := at + Vector3(0.0, 0.6, 0.0)
		var heading := ahead.normalized()
		var left := not _los(waist, waist + heading.rotated(Vector3.UP, deg_to_rad(110.0)) * 0.9)
		var right := not _los(waist, waist + heading.rotated(Vector3.UP, deg_to_rad(-110.0)) * 0.9)
		if left != right:
			return 1.0 if left else -1.0
	return 1.0 if stream.next_unit() < 0.5 else -1.0


## Stuck within a metre of an open doorway the walk goes through: two points, square to its middle on this side and past it on the far side.
## The path is baked at exactly a body's radius from the frame, so a bot a little off caught the jamb. Only once stuck:
## steering every path through every doorway's middle sent bots round in circles. True when it set one.
func _through_doorway(state: Dictionary, at: Vector3, t: float) -> bool:
	var map: Node3D = game.get("map")
	var doors: Object = map.get("doors") if map != null else null
	if doors == null or not nav.is_ready():
		return false
	var corner := _next_corner(state, at)
	var tick := int(game.get("_tick"))
	var specs: Array = doors.get("doors")
	for index in range(specs.size()):
		var spec: Dictionary = specs[index]["spec"]
		if not _door_on_level(spec, at) or float(doors.call("fraction", index, tick)) < 0.9:
			continue
		var frame: Transform3D = doors.call("panel_transform", index, 0.0)
		var middle := Vector3(frame.origin.x, at.y, frame.origin.z)
		if Vector2(middle.x - at.x, middle.z - at.z).length() > 1.2:
			continue
		var normal := frame.basis.z
		normal.y = 0.0
		if normal.length() < 0.01:
			continue
		normal = normal.normalized()
		var here := normal.dot(at - middle)
		if signf(here) == signf(normal.dot(corner - middle)):
			continue
		var near := signf(here) if here != 0.0 else 1.0
		var out := PackedVector3Array([middle + normal * near * 0.6, middle - normal * near * 0.8])
		for i in range(out.size()):
			var floor_at := nav.closest(out[i])
			if absf(floor_at.y - at.y) > HsPlayer.BODY_STEP + 0.3:
				return false
			# No cell within reach: the mesh is eroded across a narrow doorway, so go straight at it on this floor.
			if Vector2(floor_at.x - out[i].x, floor_at.z - out[i].z).length() > 0.45:
				floor_at = Vector3(out[i].x, at.y, out[i].z)
			out[i] = floor_at
		state["detour"] = out
		state["detour_until"] = t + 3.0
		state["detour_door"] = -1
		state["sidestep_until"] = -INF
		return true
	return false


## How fast a seeker searches: [constant SEARCH_PACE], or the map's own `seeker_pace` (0 to 1)
## where its furniture and floors hide more than a slow search clears in a round (the converted
## flats and restaurants: a pace of 0.28 found two of four hiders in 240 s).
func _search_pace() -> float:
	var doc: Dictionary = game.get("map_doc") if game != null else {}
	var asked := float(doc.get("seeker_pace", 0.0))
	return clampf(asked, 0.1, 1.0) if asked > 0.0 else SEARCH_PACE


## A door this bot tried to shut and could not, for [constant SHUT_FAILED_FOR]: not tried again from here. Forgotten at every give-up,
## it was planned again at once and the bot stepped back to shut it every three seconds.
func _note_shut_failed(state: Dictionary, index: int) -> void:
	state["shut_failed"] = index
	state["shut_failed_at"] = now()


func _shut_failed(state: Dictionary, index: int) -> bool:
	return int(state.get("shut_failed", -1)) == index and now() - float(state.get("shut_failed_at", -INF)) < SHUT_FAILED_FOR


## Measures, apart from what [method _unstick] does about it, how long a walking bot has been
## within [constant STUCK_LEFT] of one spot without getting there: the suite's number.
## Whether an open (or opening) door's panel is within [param reach] of [param at], flat.
func _open_door_near(at: Vector3, reach: float) -> bool:
	return _open_door_index_near(at, reach) >= 0


## The nearest open (or opening) door whose panel is within [param reach] of [param at], flat;
## -1 for none.
func _open_door_index_near(at: Vector3, reach: float) -> int:
	var map: Node3D = game.get("map")
	var doors: Object = map.get("doors") if map != null else null
	if doors == null:
		return -1
	var table := _doors_table(doors)
	if table == null:
		return -1
	return int(table.call(&"open_near", at, reach, int(game.get("_tick"))))  # perf-lint: allow dynamic_call (gs-sim is asked by name; one call an ask)


## Whether a door's panel is on the storey of somebody standing at [param at]: its foot within a step of their feet and its head above
## a crouched body's. A flat 2 m / 2.5 m window counted a cabin's door for a hider in the crawl space under its floor.
static func _door_on_level(spec: Dictionary, at: Vector3) -> bool:
	var c: Array = spec["at"]
	var half := float((spec["size"] as Array)[1]) * 0.5
	return float(c[1]) - half - at.y < HsPlayer.BODY_STEP + 0.1 and float(c[1]) + half - at.y > HsPlayer.BODY_CROUCH


## Flee goals within [constant AVOID_RADIUS] of a place the bot lingered at (past
## [constant LINGER_POCKET]) are left out for [constant AVOID_FOR] seconds, so a chased hider that
## keeps picking the same doorway's far side picks somewhere else (`headless_bots`, hs_manor).
func _without_avoided(state: Dictionary, spots: Array, t: float) -> Array:
	var avoid: Array = state.get("avoid", [])
	var anchor: Vector3 = state.get("linger_at", Vector3.INF)
	if anchor != Vector3.INF and t - float(state.get("linger_since", t)) >= LINGER_POCKET:
		avoid.append([anchor, t])
	var kept: Array = []
	for entry in avoid:
		if t - float(entry[1]) < AVOID_FOR:
			kept.append(entry)
	if kept.size() > 8:
		kept = kept.slice(kept.size() - 8)
	state["avoid"] = kept
	if kept.is_empty():
		return spots
	var out: Array = []
	for spot in spots:
		var there: Vector3 = spot["at"]
		var bad := false
		for entry in kept:
			var v: Vector3 = entry[0]
			if Vector2(there.x - v.x, there.z - v.z).length() < AVOID_RADIUS:
				bad = true
				break
		if not bad:
			out.append(spot)
	# Everything avoided: better the old choice than none.
	return out if not out.is_empty() else spots


func _note_lingering(state: Dictionary, at: Vector3, t: float) -> void:
	var anchor: Vector3 = state.get("linger_at", Vector3.INF)
	if anchor == Vector3.INF or Vector2(at.x - anchor.x, at.z - anchor.z).length() > STUCK_LEFT:
		state["linger_at"] = at
		state["linger_since"] = t
		return
	var held := t - float(state["linger_since"])
	if held > longest_stuck and _open_door_near(anchor, 2.0):
		longest_stuck = held
		longest_stuck_at = anchor
		longest_stuck_who = state.get("who", &"")
