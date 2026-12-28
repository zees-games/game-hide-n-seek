extends Node3D

const HsMapDoc := preload("hs_map_doc.gd")
const HsMaterials := preload("hs_materials.gd")
const HsNative := preload("hs_native.gd")

## A map's doors: panels a player opens and shuts with the use key.
## A door's pose is a pure function of the tick and the last use, `(open, since)`, so only a use is sent (`DOOR`: which, which way, the tick) and a late client poses the past correctly.
## A static body moved through `PhysicsServer3D`, not a kinematic one (a step late, so predicted through on one end and stopped on the other), on the world layer so a shut door stops a body, a view and a touch. A door never shuts on anybody: a use is refused while a body stands where the panel passes.

const CHANNEL := "hs.doors"

## How far, from the eye, a door can be reached.
const REACH := 2.3

## Handles, on both faces of a door that is not secret.
const HANDLE_SIZE := Vector3(0.12, 0.04, 0.05)
const HANDLE_TINT := Color(0.18, 0.18, 0.2)

var physics: GSPhysicsLayout = null
var draw_world: bool = false
var tick_rate: int = 64

## One per door, in document order: `{spec, body, open, since, ticks, flip}`; `since` is the tick it set off, or -1 at rest; `flip` is whether it swung the other way.
## A swinging door opens away from whoever opens it unless the map says `away: false`, or nobody on that side could open it.
var doors: Array[Dictionary] = []

## Which door somebody would use is gs-sim's GSSimDoorReach (the panels written as each door is posed); which doors to pose, where a
## panel is, what it sweeps and the bots' searches are its GSSimDoorState. Without the library the doors stand shut and nobody opens one.
var _reach: Object = null
var _state: Object = null
## A subclass answers [method _is_posed] or [method fraction] itself, so it says which doors are posed, not gs-sim.
var _own_posing := false


func build(doc: Dictionary) -> void:
	clear()

	for raw: Dictionary in doc.get("doors", []):
		var size := HsMapDoc.v3(raw["size"])
		var body := StaticBody3D.new()
		body.name = "Door%d" % doors.size()
		var shape := CollisionShape3D.new()
		var cube := BoxShape3D.new()
		cube.size = size
		shape.shape = cube
		body.add_child(shape)
		body.transform = Transform3D(Basis(Vector3.UP, deg_to_rad(float(raw["yaw"]))), HsMapDoc.v3(raw["at"]))
		add_child(body)

		if physics != null:
			GSLog.result(CHANNEL, "a door panel's collision layers", physics.apply_to(body, &"world"), GSLog.Level.WARN)

		if draw_world:
			_draw(body, raw, size)

		doors.append({
			"spec": raw, "body": body, "open": bool(raw["open"]), "since": -1, "flip": false,
			"ticks": maxi(1, roundi(float(raw["seconds"]) * float(tick_rate))),
		})

	_reach_reset()
	_state_reset()
	pose_at(0)


func clear() -> void:
	for child in get_children():
		remove_child(child)
		child.queue_free()

	doors.clear()
	_reach = null
	_state = null


func count() -> int:
	return doors.size()


func _draw(body: StaticBody3D, spec: Dictionary, size: Vector3) -> void:
	var panel := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = size
	panel.mesh = mesh
	panel.material_override = HsMaterials.material(str(spec["mat"]), HsMapDoc.colour(spec["tint"]))
	body.add_child(panel)

	if bool(spec["secret"]) or str(spec["motion"]) == "lift":
		return

	# A handle near the free edge, on both faces: what says "this opens" from across a room.
	var free_edge := -1.0 if str(spec["hinge"]) == "right" else 1.0
	var metal := StandardMaterial3D.new()
	metal.albedo_color = HANDLE_TINT
	metal.metallic = 0.6
	metal.roughness = 0.4

	for face in [-1.0, 1.0]:
		var handle := MeshInstance3D.new()
		var knob := BoxMesh.new()
		knob.size = HANDLE_SIZE
		handle.mesh = knob
		handle.material_override = metal
		handle.position = Vector3(
			free_edge * (size.x * 0.5 - 0.14), -size.y * 0.5 + minf(1.0, size.y * 0.45),
			face * (size.z * 0.5 + HANDLE_SIZE.z * 0.5)
		)
		body.add_child(handle)



## Every door back to how the map has it. The top of every round.
func reset() -> void:
	for index in range(doors.size()):
		var door := doors[index]
		door["open"] = bool((door["spec"] as Dictionary)["open"])
		door["since"] = -1
		door["flip"] = false
		_state_sync(index)


func set_tick_rate(rate: int) -> void:
	tick_rate = maxi(rate, 1)

	for index in range(doors.size()):
		doors[index]["ticks"] = maxi(1, roundi(float((doors[index]["spec"] as Dictionary)["seconds"]) * float(tick_rate)))
		_state_sync(index)


func is_open(index: int) -> bool:
	return bool(doors[index]["open"])


## How far open door [param index] is on [param tick]: 0 shut, 1 open.
func fraction(index: int, tick: int) -> float:
	var door := doors[index]
	var since := int(door["since"])

	if since < 0:
		return 1.0 if bool(door["open"]) else 0.0

	var progress := clampf(float(tick - since) / float(door["ticks"]), 0.0, 1.0)
	return progress if bool(door["open"]) else 1.0 - progress


## Whether door [param index] is still on its way somewhere on [param tick].
func moving(index: int, tick: int) -> bool:
	var since := int(doors[index]["since"])
	return since >= 0 and tick >= since and tick - since < int(doors[index]["ticks"])


## Sets a door off, towards the other side, on [param tick], opening away from [param user]
## (somebody's eyes). What a use does on the server.
func toggle(index: int, tick: int, user: Vector3) -> bool:
	var open := not is_open(index)
	apply(index, open, flips_for(index, user) if open else is_flipped(index), tick)
	return open


## Sets a door off towards [param open] on [param tick], swinging the document's way or, with
## [param flip], the other. What a client does when it is told.
func apply(index: int, open: bool, flip: bool, tick: int) -> void:
	if index < 0 or index >= doors.size():
		return

	doors[index]["open"] = open
	doors[index]["flip"] = flip
	doors[index]["since"] = tick
	_state_sync(index)


func is_flipped(index: int) -> bool:
	return bool(doors[index]["flip"])


## Whether door [param index], opened by somebody at [param user], swings the other way from
## its document: the free edge goes away from them.
func flips_for(index: int, user: Vector3) -> bool:
	var spec: Dictionary = doors[index]["spec"]

	if str(spec["motion"]) != "swing" or not bool(spec["away"]):
		return false

	var shut := Transform3D(Basis(Vector3.UP, deg_to_rad(float(spec["yaw"]))), HsMapDoc.v3(spec["at"]))
	var their_side := signf((shut.affine_inverse() * user).z)
	var side := 1.0 if str(spec["hinge"]) == "right" else -1.0

	# The free edge's local z, opened by `angle`, is side * width * sin(angle): it goes to the
	# side the angle's sign times the hinge's says. Away is the other side from the user.
	var goes := signf(side * float(spec["angle"]))
	return their_side != 0.0 and goes == their_side



## Where door [param index]'s panel is at [param f] of the way open, as a world transform.
## [param flip] -1 means "as the door is now".
func panel_transform(index: int, f: float, flip: int = -1) -> Transform3D:
	if index < 0 or index >= doors.size():
		return Transform3D.IDENTITY
	if _state == null:
		return (doors[index]["body"] as Node3D).transform
	return _state.call(&"panel", index, f, flip)  # perf-lint: allow dynamic_call (gs-sim is asked by name; one call a panel)


## Door [param index]'s panel at [param f] of the way open as two world points at its middle
## height, `[hinge edge, free edge]`. A bot steps round the free edge of an open panel that
## stands across its way (gs-sim's GSSimHideBrain); the hinge edge is against the wall.
func panel_ends(index: int, f: float) -> PackedVector3Array:
	var spec: Dictionary = doors[index]["spec"]
	var half := HsMapDoc.v3(spec["size"]).x * 0.5
	var side := 1.0 if str(spec["hinge"]) == "right" else -1.0
	var frame := panel_transform(index, f)
	return PackedVector3Array([frame * Vector3(side * half, 0.0, 0.0), frame * Vector3(-side * half, 0.0, 0.0)])


## Poses every door for [param tick]. Cheap enough to call every tick: a door at rest is
## written once and skipped after.
func pose_at(tick: int) -> void:
	if _own_posing:
		for index in range(doors.size()):
			var f := fraction(index, tick)
			if not _is_posed(index, f):
				_pose(index, f)
		return
	if _state == null:
		return
	var due: PackedInt32Array = _state.call(&"due", tick)  # perf-lint: allow dynamic_call (gs-sim is asked by name; one call a tick)
	for index in due:
		_pose(index, fraction(index, tick))


## Whether door [param index] already stands at [param f] of the way open.
func _is_posed(index: int, f: float) -> bool:
	var door := doors[index]
	return door.has("posed") and is_equal_approx(float(door["posed"]), f)


func _pose(index: int, f: float) -> void:
	doors[index]["posed"] = f
	_place(doors[index]["body"], panel_transform(index, f))
	_reach_pose(index)


## The native panels to reach for, for whoever asks about many at once (the bots), or null without the library.
func native_reach() -> Object:
	return _reach


## The native door state for whoever searches the doors (the bots), or null without the library.
func native_state() -> Object:
	return _state


## A native table of how these doors open, or none (no library or an older one, no doors).
func _state_reset() -> void:
	_state = null
	_own_posing = HsNative.overridden(self, "hs_doors.gd", ["_is_posed", "fraction"], "doors' posing")
	GSNativeHooks.moved(self, GSNativeHooks.stock(self, "hs_doors.gd"), ["_verified"], "doors", "nothing: no script answer is left to compare")
	# Read with get(): a GameSpice Sim without the row is a parse error when it is indexed.
	var modules: Dictionary = GSSim.MODULES  # perf-lint: allow untyped_array (gs-sim's own table)
	if doors.is_empty() or not GSSim.has(&"door_state"):
		return
	var rows := PackedFloat64Array()
	for door in doors:
		rows.append_array(build_spec_row(door["spec"]))
	var state: Object = ClassDB.instantiate(modules.get(&"door_state", &""))
	if state == null or not bool(state.call(&"set_specs", rows)):  # perf-lint: allow dynamic_call (once a map)
		return
	_state = state
	for index in range(doors.size()):
		_state_sync(index)


## One door of the document as GSSimDoorState.set_specs reads it.
static func build_spec_row(spec: Dictionary) -> PackedFloat64Array:  # perf-lint: allow untyped_array (a door of the map document)
	var motion := str(spec["motion"])
	var row := PackedFloat64Array(spec["at"] as Array)
	row.append_array(PackedFloat64Array(spec["size"] as Array))
	row.append_array(PackedFloat64Array([
		spec["yaw"], spec["angle"], spec["travel"],
		1.0 if str(spec["hinge"]) == "right" else -1.0,
		1.0 if motion == "slide" else (2.0 if motion == "lift" else 0.0),
		1.0 if bool(spec["away"]) else 0.0,
	]))
	return row


## Door [param index]'s last use into the native state: after every change of it.
func _state_sync(index: int) -> void:
	if _state != null:
		var door := doors[index]
		_state.call(&"set_state", index, door["open"], door["flip"], door["since"], door["ticks"])  # perf-lint: allow dynamic_call (gs-sim is asked by name; one call a use)


## A native panel table for these doors, or none (no library, no doors); [method pose_at] fills it.
func _reach_reset() -> void:
	_reach = null
	if not doors.is_empty() and GSSim.has(&"doors"):
		_reach = ClassDB.instantiate(GSSim.MODULES[&"doors"])
		_reach.call(&"resize", doors.size())  # perf-lint: allow dynamic_call (once a map)


## Door [param index]'s panel, where its body was just posed, into the native table.
func _reach_pose(index: int) -> void:
	if _reach == null:
		return
	var frame := (doors[index]["body"] as Node3D).transform
	_reach.call(&"set_door", index, frame, frame.affine_inverse(), HsMapDoc.v3((doors[index]["spec"] as Dictionary)["size"]))  # perf-lint: allow dynamic_call (gs-sim is asked by name; one call a door that moved)


static func _place(body: Node3D, at: Transform3D) -> void:
	body.transform = at

	if body is CollisionObject3D and body.is_inside_tree():
		PhysicsServer3D.body_set_state(
			(body as CollisionObject3D).get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM,
			body.global_transform
		)



## Which door somebody at [param eyes] looking along [param aim] would use: the nearest whose panel, where it was last posed, is within reach and in front of them. -1 for none.
## Where it was posed, not where the tick says: a client poses doors for its own input tick, and the HUD asking with another would prompt for a door somewhere it is not.
func door_for(eyes: Vector3, aim: Vector3, reach: float = REACH) -> int:
	if _reach == null:
		return -1
	return int(_reach.call(&"door_for", eyes, aim, reach))  # perf-lint: allow dynamic_call (gs-sim is asked by name; one call an ask)


## Whether a standing body whose feet are at [param feet] is anywhere door [param index]'s
## panel passes through between [param from] and [param to] of the way open.
## [param flip] as in [method panel_transform].
func sweeps(index: int, feet: Vector3, radius: float, height: float, from: float, to: float,
		flip: int = -1) -> bool:
	if _state == null or index < 0:
		return false
	return bool(_state.call(&"sweeps", index, feet, radius, height, from, to, flip))  # perf-lint: allow dynamic_call (gs-sim is asked by name; one call a body)


func name_of(index: int) -> String:
	var name := str((doors[index]["spec"] as Dictionary)["name"])
	return name if name != "" else "door %d" % index


func describe_lines() -> PackedStringArray:
	var lines := PackedStringArray()

	for index in range(doors.size()):
		var door := doors[index]
		lines.append("%-3d %-24s %-5s %s%s" % [
			index, name_of(index), str((door["spec"] as Dictionary)["motion"]),
			"open" if bool(door["open"]) else "shut",
			"" if int(door["since"]) < 0 else "  (since tick %d)" % int(door["since"]),
		])

	return lines
