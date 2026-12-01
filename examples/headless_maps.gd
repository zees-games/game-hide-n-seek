extends GSGameCheckSuite

const HsConfig := preload("../game/hs_config.gd")
const HsGame := preload("../game/hs_game.gd")
const HsMapDoc := preload("../game/hs_map_doc.gd")

## Every map the game can be sent, built the way a server builds it and looked over for mistakes a document makes without any error: a spawn inside a wall, a prop the catalogue lacks, a prop sunk or floating, too little to hide behind, a door into a wall, a blocked doorway, a document too big to send.
## None of those stops a round (a spawn inside a locker is a player stuck for it), so this checks every map every time. Sections and checks are both counted; adding a map adds a section and CHECKS_PER_MAP checks.

const MAPS := ["hs_practice", "hs_apartments", "hs_warehouse", "hs_manor", "hs_village", "hs_park", "hs_school", "hs_mall", "hs_ship", "hs_castle", "hs_camp", "hs_museum", "hs_restaurant", "hs_apartment", "hs_frontyard", "hs_hotel", "hs_mountainresort", "gm_villa", "deco_mansion", "sunken_resort", "functionalist_night"]
const CHECKS_PER_MAP := 16
## Per map whose document names a world pack that is here (hide-n-seek-maps/world, linked; local only).
const CHECKS_PER_WORLD := 3
## How far a drawn roof may stand above or below the boxes' top: boxes flatten a pitch, and a wall brush runs on into the sky.
const ROOF_SLACK := 1.5

## A drawn, non-solid box thicker than this is not floor paint, water or a decal.
const PAINT_THICKNESS := 0.3

## The maps actually checked: all of MAPS, or only the practice house where `maps/` is not linked in (CI clones this repository alone). Sections and checks are counted against this list.
var _maps: Array = []

## A person's capsule, for "is this spawn clear".
const RADIUS := 0.4
const HEIGHT := 1.8

## Fewest spawns of each kind a map may have: one per player up to these, laps after.
const MIN_HIDER_SPAWNS := 6
const MIN_SEEKER_SPAWNS := 3

## Fewest props a map must have that a crouching person fits behind: at least this tall and
## this wide. A map with fewer is a map where the only hiding place is a corner.
const MIN_COVER := 12

## Maps whose hider spawns are known to be cut off from the seekers' on the bots' mesh; each must stay cut off here until fixed, then leave this list.
const CUT_OFF_BASELINE := []
## The share of all walkable area a spawn's component must hold when it is not the biggest one.
const MIN_SPAWN_SHARE := 0.5
## Maps failing the check above: hs_restaurant, hs_apartment, hs_hotel play in a component under half the mesh (the rest is not joined to it), hs_frontyard also has a hider spawn the seekers cannot walk to. (Those four are fixed in hide-n-seek-maps.) hs_mountainresort's starts are all joined now (gs-map-convert's fit_doc --join-spawns moved its stranded seekers and hiders onto the deck), but its deck is 811 of 142471 m2: the mountain terrain around it is a 57087 m2 component of its own. sunken_resort, merged later, still has hiders stranded from the seekers. Map data, in hide-n-seek-maps.
const SPAWN_COMPONENT_BASELINE := ["hs_mountainresort", "sunken_resort"]
const COVER_HEIGHT := 0.8
const COVER_WIDTH := 0.6

var _sections_entered := 0
var _sections_finished := 0
var _section_started := 0


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _run() -> void:
	print("hideseek maps")
	print("")

	await _test_the_catalogue()

	for id: String in _maps:
		await _test_map(StringName(id))

	var worlds := _drawn_worlds()
	if not worlds.is_empty():
		await _test_drawn_worlds(worlds)

	_broken = _maps.is_empty()
	_report_sections(_sections_entered, _sections_finished, 1 + _maps.size() + (0 if worlds.is_empty() else 1),
			3 + CHECKS_PER_MAP * _maps.size() + CHECKS_PER_WORLD * worlds.size())


func _test_the_catalogue() -> void:
	_section("the catalogue")
	var game := await _world(&"")
	var ids: Array = []

	for id: StringName in game.catalogue.maps:
		ids.append(String(id))

	ids.sort()
	var linked := DirAccess.dir_exists_absolute(ProjectSettings.globalize_path("res://maps"))
	_maps = MAPS.duplicate() if linked else ["hs_practice"]

	if not linked:
		print("(no map directory: the built-in practice house only)")

	var missing: Array = []

	for id: String in _maps:
		if not ids.has(id):
			missing.append(id)

	_check(missing.is_empty() and game.catalogue.refused.is_empty(),
		"every map is in it, and no file was refused", "have %s, missing %s, refused %s" % [ids, missing, game.catalogue.refused])
	_test_limits()
	await _dispose(game)
	_finished()


## No hard cap on a document: past the old 6000 boxes and 128 lights it is read (the lights
## with a warning), and a limit set in the config refuses it with the count. 0 is no limit.
func _test_limits() -> void:
	var boxes: Array = []
	for i in 6500:
		boxes.append({"at": [float(i % 100), 0.0, floorf(i / 100.0)], "size": [0.5, 0.5, 0.5], "mat": "grass"})
	var lights: Array = []
	for i in 200:
		lights.append({"at": [float(i), 3.0, 0.0]})
	var doc := {
		"format": 1, "kind": "hideseek_map", "id": "hs_huge", "name": "Huge",
		"boxes": boxes, "lights": lights,
		"spawns": {"hiders": [{"at": [0.0, 0.05, 30.0]}], "seekers": [{"at": [5.0, 0.05, 30.0]}]},
	}
	var open := HsMapDoc.validate(doc)
	var bytes := HsMapDoc.encode(open.value).size() if open.ok else 0
	var back := HsMapDoc.decode(HsMapDoc.encode(open.value)) if open.ok else open
	_check(open.ok and back.ok and (back.value["boxes"] as Array).size() == 6500 and (back.value["lights"] as Array).size() == 200,
		"with no limits set, 6500 boxes and 200 lights are read and round-trip", "%s, %d bytes" % [
			"ok" if open.ok else open.error.message, bytes])

	var config := HsConfig.new()
	config.max_map_boxes = 6000
	HsMapDoc.apply_limits(config)
	var capped := HsMapDoc.validate(doc)
	config.max_map_boxes = 0
	HsMapDoc.apply_limits(config)
	_check(not capped.ok and "6500 boxes" in capped.error.message and HsMapDoc.max_boxes == 0,
		"a box limit set in the config refuses it with the count, and 0 lifts it again", "" if capped.ok else capped.error.message)


func _test_map(id: StringName) -> void:
	_section(String(id))
	var game := await _world(id)
	var doc := game.map_doc
	_check(str(doc.get("id", "")) == String(id), "it is the map that was built", str(doc.get("id", "")))

	var bytes := HsMapDoc.encode(doc).size()
	_check(bytes > 0, "it encodes for the wire", "%d bytes, %d messages" % [bytes, ceili(float(bytes) / HsMapDoc.PART_BYTES)])

	var missing: PackedStringArray = game.map.get("_missing")
	_check(missing.is_empty() and game.map.props.size() == (doc["props"] as Array).size(),
		"every prop in it is one the catalogue has", ", ".join(missing))

	await _audit_colliderless(id, doc)

	var cover := 0

	for prop: Dictionary in game.map.props:
		var size: Vector3 = prop["size"]
		if size.y >= COVER_HEIGHT and maxf(size.x, size.z) >= COVER_WIDTH:
			cover += 1

	_check(cover >= MIN_COVER, "it has enough to hide behind", "%d props a crouching person fits behind" % cover)

	_check_spawns(game, doc)
	var nav_started := Time.get_ticks_msec()
	await _check_reachable(game, id)
	print("  (nav %.1f s)" % ((Time.get_ticks_msec() - nav_started) / 1000.0))

	_check_props(game)

	var doors := game.map.doors
	var swung_into: Array = []
	var blocked: Array = []

	for index in range(doors.count()):
		var spec: Dictionary = doors.doors[index]["spec"]
		var ways := [0, 1] if str(spec["motion"]) == "swing" and bool(spec["away"]) else [0]

		if str(spec["motion"]) == "swing":
			for flip: int in ways:
				for f in [0.5, 1.0]:
					var hit := _door_hits(game, index, f, flip)
					if hit != "":
						swung_into.append("%s at %s%s, %d%% open: %s" % [doors.name_of(index), HsMapDoc.v3(spec["at"]),
							" the other way" if flip == 1 else "", int(f * 100.0), hit])

		var through := _doorway_fault(game, index)
		if through != "":
			blocked.append("%s at %s: %s" % [doors.name_of(index), HsMapDoc.v3(spec["at"]), through])

		doors.apply(index, bool(spec["open"]), false, -1)
		doors.pose_at(0)

	await _check_toys(game, doc)

	_check(swung_into.is_empty(), "every door swings into free space", "%d doors; %s" % [doors.count(), "; ".join(swung_into.slice(0, 6))])
	_check(blocked.is_empty(), "every doorway is clear to walk through once its door is open", "; ".join(blocked.slice(0, 6)))
	await _dispose(game)
	_finished()


func _check_spawns(game: HsGame, doc: Dictionary) -> void:
	var spawns: Dictionary = doc.get("spawns", {})
	var hiders_n := (spawns.get("hiders", []) as Array).size()
	var seekers_n := (spawns.get("seekers", []) as Array).size()
	_check(hiders_n >= MIN_HIDER_SPAWNS and seekers_n >= MIN_SEEKER_SPAWNS, "it has enough spawns",
		"%d hiders, %d seekers" % [hiders_n, seekers_n])

	var bad_spawns: Array = []

	for side: String in ["hiders", "seekers"]:
		for seat in range((spawns.get(side, []) as Array).size()):
			var at: Vector3 = game.map.spawn(side, seat)[0]
			var why := _spawn_fault(game, at)
			if why != "":
				bad_spawns.append("%s %d at %s: %s" % [side, seat, at, why])

	_check(bad_spawns.is_empty(), "every spawn stands on a floor with room for a person", "; ".join(bad_spawns))


## Every hider spawn must be joined, on the bots' walkable mesh, to the first seeker spawn: a hider cut off from the seekers survives every round whatever the bots do.
func _check_reachable(game: HsGame, id: StringName) -> void:
	var nav: GSBotNav = game.bots.nav

	# The survey as a round runs it, up to the joins: the narrower re-bake and the island joins are part of it, the annotation is not.
	for _i in range(600):
		game.bots.call("_prepare")
		if bool(game.bots.get("_islands_joined")) or str(game.bots.get("_surveyed")) != "":
			break
		game.set("_tick", int(game.get("_tick")) + 1)
		await get_tree().process_frame

	if not nav.is_ready():
		_check(false, "every hider spawn is joined to the seekers' on the walkable mesh", "the mesh never came ready")
		return

	var seeker: Vector3 = game.map.spawn("seekers", 0)[0]
	var cut_off: Array = []

	for seat in range((game.map_doc["spawns"]["hiders"] as Array).size()):
		var at: Vector3 = game.map.spawn("hiders", seat)[0]
		if not nav.joined(at, seeker):
			cut_off.append("hider %d at %s" % [seat, at])

	_check_spawn_islands(game, id)

	if CUT_OFF_BASELINE.has(String(id)):
		_check(not cut_off.is_empty(), "known cut-off map still cut off (else drop it from CUT_OFF_BASELINE)", "all hider spawns are joined now")
		return

	_check(cut_off.is_empty(), "every hider spawn is joined to the seekers' on the walkable mesh", "; ".join(cut_off))


## Every spawn, seekers' as much as hiders', must stand in the component (islands joined by ride edges) of seeker spawn 0, and that component must be the biggest of the walkable mesh or hold at least [constant MIN_SPAWN_SHARE] of all walkable area: a seeker born on a few square metres of cut-off mesh has nowhere to walk, so the stand-in seekers never move.
## Maps in [constant SPAWN_COMPONENT_BASELINE] play in a component under that share (the rest of their mesh is not joined to it); each must stay so until fixed.
func _check_spawn_islands(game: HsGame, id: StringName) -> void:
	var nav: GSBotNav = game.bots.nav
	var all := nav.islands()
	if all.is_empty():
		_check(false, "every spawn is on one walkable component holding the play area", "%s: the mesh has no islands" % id)
		return
	var home: Vector3 = game.map.spawn("seekers", 0)[0]
	var reps: Array[Vector3] = []
	var total := 0.0
	for island in all:
		reps.append(_island_point(nav, island))
		total += float(island["area"])
	var share := 0.0
	var biggest := 0.0
	var placed := {}
	for i in range(all.size()):
		if placed.has(i):
			continue
		var members := 0.0
		for k in range(i, all.size()):
			if not placed.has(k) and nav.joined(reps[i], reps[k]):
				placed[k] = true
				members += float(all[k]["area"])
		biggest = maxf(biggest, members)
	for i in range(all.size()):
		if nav.joined(home, reps[i]):
			share += float(all[i]["area"])
	var stranded: Array = []
	for side: String in ["hiders", "seekers"]:
		for seat in range((game.map_doc["spawns"][side] as Array).size()):
			var at: Vector3 = game.map.spawn(side, seat)[0]
			if not nav.joined(at, home) or not nav.joined(home, at):
				stranded.append("%s %d at %s" % [side, seat, at])
	var holds := share >= biggest - 0.01 or share >= total * MIN_SPAWN_SHARE
	var detail := "%s: seekers' component %.0f of %.0f m2 (biggest %.0f); cut off from it: %s" % [id, share, total, biggest, "; ".join(stranded.slice(0, 8))]
	if SPAWN_COMPONENT_BASELINE.has(String(id)):
		_check(not (stranded.is_empty() and holds), "known bad spawn component still bad (else drop it from SPAWN_COMPONENT_BASELINE)", detail)
		return
	_check(stranded.is_empty() and holds, "every spawn is on one walkable component holding the play area", detail)


## A point on an island's first polygon, for asking [method GSBotNav.joined] about the island as a whole.
func _island_point(nav: GSBotNav, island: Dictionary) -> Vector3:
	var vertices := nav.mesh.get_vertices()
	var poly := nav.mesh.get_polygon(int((island["polygons"] as PackedInt32Array)[0]))
	var centre := Vector3.ZERO
	for v: int in poly:
		centre += vertices[v] / float(poly.size())
	return centre


func _check_props(game: HsGame) -> void:
	var buried: Array = []
	var floating: Array = []

	for index in range(game.map.props.size()):
		var prop: Dictionary = game.map.props[index]
		var frame: Transform3D = prop["transform"]
		var size: Vector3 = prop["size"]
		var centre := frame * Vector3(0.0, size.y * 0.5, 0.0)

		if _inside_world(game, centre):
			buried.append("%s at %s" % [prop["id"], frame.origin])

		# Hung from a ceiling, or floating on water (which is not solid), by design.
		var hangs := String(prop["id"]).contains("ceiling") or String(prop["id"]).contains("lily")

		if not hangs and not _rests_on_something(game, frame, size):
			floating.append("%s at %s" % [prop["id"], frame.origin])

	_check(buried.is_empty(), "no prop is sunk into a wall or a floor", "; ".join(buried.slice(0, 6)))
	_check(floating.is_empty(), "every prop stands on something", "%d: %s" % [floating.size(), "; ".join(floating.slice(0, 6))])


func _check_toys(game: HsGame, doc: Dictionary) -> void:
	# The toys (gs-props'): all built, none standing in a wall, a prop or another toy, and two
	# seconds of physics later every loose one still where the map put it, not through a floor
	# or flung off by an overlap the solver pushed apart.
	var box := game.map.toys
	var placed := (doc.get("toys", []) as Array).size()
	var stuck: Array = []
	var own: Array[RID] = []
	for toy in box.toys:
		for part: CollisionObject3D in [toy.fixed, toy.body]:
			if part != null:
				own.append(part.get_rid())
	for toy in box.toys:
		var hit := _toy_hits(game, toy, own)
		if hit != "":
			stuck.append("%s %d at %s: %s" % [toy.def["id"], toy.index, toy.global_position.snapped(Vector3.ONE * 0.1), hit])
	_check(box.count() == placed and box.missing.is_empty() and stuck.is_empty(),
		"every toy is one gs-props has, and stands clear", "%d of %d built%s; %s" % [box.count(), placed,
			" (missing %s)" % ", ".join(box.missing) if not box.missing.is_empty() else "", "; ".join(stuck.slice(0, 6))])
	for _i in range(120):
		await get_tree().physics_frame
	var strayed: Array = []
	for toy in box.toys:
		if toy.body != null and toy.body.global_position.distance_to(toy.rest.origin) > 0.6:
			strayed.append("%s %d: %s to %s" % [toy.def["id"], toy.index, toy.rest.origin.snapped(Vector3.ONE * 0.1), toy.body.global_position.snapped(Vector3.ONE * 0.1)])
	_check(strayed.is_empty(), "two seconds on, every toy is still where the map put it", "; ".join(strayed.slice(0, 6)))


## What a toy's own shapes, lifted five centimetres off the floor it stands on, are inside of
## the map's walls and furniture, or "". Every toy's colliders are left out: a see-saw's plank
## lies on its own base.
func _toy_hits(game: HsGame, toy: GSPropBody, own: Array[RID]) -> String:
	var space := game.get_world_3d().direct_space_state
	for part: CollisionObject3D in [toy.fixed, toy.body]:
		if part == null:
			continue
		for child in part.get_children():
			var shape := child as CollisionShape3D
			if shape == null or shape.shape == null:
				continue
			var query := PhysicsShapeQueryParameters3D.new()
			query.shape = shape.shape
			query.transform = shape.global_transform.translated(Vector3(0, 0.05, 0))
			query.collision_mask = game.physics.layer_mask(&"world") | game.physics.layer_mask(&"prop")
			query.exclude = own
			var hits := space.intersect_shape(query, 1)
			if not hits.is_empty():
				var other: Object = hits[0].get("collider")
				return str(other.name) if other is Node else "something"
	return ""


## What door [param index]'s panel, [param f] of the way open and swung the map's way or (with
## [param flip]) the other, is inside, or "". Its outer four fifths at a sliver's thickness: the
## edge at the hinge sits in the jamb by design.
func _door_hits(game: HsGame, index: int, f: float, flip: int) -> String:
	var doors := game.map.doors
	var spec: Dictionary = doors.doors[index]["spec"]
	var size := HsMapDoc.v3(spec["size"])
	var side := 1.0 if str(spec["hinge"]) == "right" else -1.0
	var frame := doors.panel_transform(index, f, flip)
	var box := BoxShape3D.new()
	box.size = Vector3(size.x * 0.8, size.y - 0.1, 0.02)
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = box
	query.collision_mask = game.physics.layer_mask(&"world") | game.physics.layer_mask(&"prop")
	query.transform = frame * Transform3D(Basis.IDENTITY, Vector3(-side * size.x * 0.1, 0.0, 0.0))
	query.exclude = [(doors.doors[index]["body"] as CollisionObject3D).get_rid()]
	var what: Array = []

	for hit: Dictionary in game.get_world_3d().direct_space_state.intersect_shape(query, 4):
		var prop := game.map.prop_from_hit(hit["collider"], int(hit["shape"]))
		var collider: Object = hit["collider"]
		what.append(String(game.map.prop_id(prop)) if prop >= 0 \
			else "another door" if collider is Node and (collider as Node).get_parent() == doors else "a wall")

	return ", ".join(what)


## Whether somebody can walk through door [param index]'s doorway with it open: a ray straight
## through the middle of the hole, at a knee's height and a head's, finds nothing.
func _doorway_fault(game: HsGame, index: int) -> String:
	var doors := game.map.doors
	var spec: Dictionary = doors.doors[index]["spec"]
	doors.apply(index, true, false, -1)
	doors.pose_at(0)
	var shut := doors.panel_transform(index, 0.0, 0)
	var size := HsMapDoc.v3(spec["size"])
	var space := game.get_world_3d().direct_space_state
	var mask := game.physics.layer_mask(&"world") | game.physics.layer_mask(&"prop")

	for height in [0.5, minf(1.6, size.y - 0.3)]:
		var middle := shut * Vector3(0.0, -size.y * 0.5 + height, 0.0)
		var across := shut.basis * Vector3(0.0, 0.0, 0.5)
		var ray := PhysicsRayQueryParameters3D.create(middle - across, middle + across, mask)
		var hit := space.intersect_ray(ray)

		if not hit.is_empty():
			var prop := game.map.prop_from_hit(hit["collider"], int(hit["shape"]))
			return "at %.1f m, %s" % [height, String(game.map.prop_id(prop)) if prop >= 0 else "something solid"]

	return ""


## Why a converted map's heightfield does not collide where it says, or "": a ray down onto
## a sample from just above must find ground at the sample's height.
func _terrain_fault(game: HsGame) -> String:
	var ground := game.map.terrain
	if ground == null:
		return "its terrain would not read"

	var space := game.get_world_3d().direct_space_state
	var mask := game.physics.layer_mask(&"world")
	var tried := 0
	var found := 0

	for j in range(0, ground.nz, 3):
		for i in range(0, ground.nx, 3):
			var y := ground.sample(i, j)
			if is_nan(y):
				continue
			var x := ground.origin_x + i * ground.cell
			var z := ground.origin_z + j * ground.cell
			tried += 1
			var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(x, y + 0.3, z), Vector3(x, y - 0.5, z), mask))
			# A solid standing on the ground (a floor, a step) is hit first and is not a fault.
			if not hit.is_empty() and (hit["position"] as Vector3).y > y - 0.06:
				found += 1

	if tried == 0 or found * 10 < tried * 9:
		return "a ray finds its terrain at the height it has at %d of %d samples" % [found, tried]
	return ""


## Why a person could not stand at [param at], or "" when they can.
func _spawn_fault(game: HsGame, at: Vector3) -> String:
	var space := game.get_world_3d().direct_space_state
	var mask := game.physics.layer_mask(&"world") | game.physics.layer_mask(&"prop")

	var down := PhysicsRayQueryParameters3D.create(at + Vector3(0.0, 0.5, 0.0), at + Vector3(0.0, -0.6, 0.0), mask)
	if space.intersect_ray(down).is_empty():
		return "nothing under it"

	var capsule := CapsuleShape3D.new()
	capsule.radius = RADIUS
	capsule.height = HEIGHT
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = capsule
	query.collision_mask = mask
	query.transform = Transform3D(Basis.IDENTITY, at + Vector3(0.0, HEIGHT * 0.5 + 0.08, 0.0))

	var hits := space.intersect_shape(query, 4)

	if not hits.is_empty():
		var what: Array = []
		for hit: Dictionary in hits:
			var index := game.map.prop_from_hit(hit["collider"], int(hit["shape"]))
			what.append(String(game.map.prop_id(index)) if index >= 0 else "a wall")
		return "in the way: %s" % ", ".join(what)

	return ""


func _inside_world(game: HsGame, point: Vector3) -> bool:
	var query := PhysicsPointQueryParameters3D.new()
	query.position = point
	query.collision_mask = game.physics.layer_mask(&"world")
	return not game.get_world_3d().direct_space_state.intersect_point(query, 1).is_empty()


## A ray down from just inside the prop's base finds a floor, a table or another prop within
## a few centimetres. A tilted prop is tested from its lowest corner's height.
func _rests_on_something(game: HsGame, frame: Transform3D, size: Vector3) -> bool:
	var space := game.get_world_3d().direct_space_state
	var mask := game.physics.layer_mask(&"world") | game.physics.layer_mask(&"prop")
	var base := frame.origin

	for x in [-0.3, 0.0, 0.3]:
		for z in [-0.3, 0.0, 0.3]:
			var from := frame * Vector3(size.x * x, 0.04, size.z * z)
			var query := PhysicsRayQueryParameters3D.create(from, Vector3(from.x, base.y - 0.12, from.z), mask)
			query.hit_from_inside = false
			if not space.intersect_ray(query).is_empty():
				return true

	return false


func _world(id: StringName, drawn := false) -> HsGame:
	var config := HsConfig.new()
	config.warmup_seconds = 0.0
	config.minimum_players = 0
	config.keep_progress = false
	config.map_ids = PackedStringArray([String(id)]) if id != &"" else PackedStringArray()

	var game := HsGame.new()
	game.name = "World_%s" % String(id)
	game.config = config
	game.tick_rate = 60
	game.authoritative = true
	game.draw_world = drawn
	game.register_service = false
	add_child(game)
	game.set_physics_process(false)
	await get_tree().physics_frame
	await get_tree().physics_frame
	return game


## gs-core's [GSCollisionAudit] over the map as a client draws it: visible geometry with no shape near it, which a player walks through. Lenient (a shape anywhere under the map that the mesh touches covers it), because drawing is in `Drawn` and shapes in `Solid`.
## The exact half: a visible non-solid box thicker than PAINT_THICKNESS must sit inside a solid one (embers in a hearth), never be a wall or a crate.
func _audit_colliderless(id: StringName, doc: Dictionary) -> void:
	var drawn := await _world(id, true)
	var res := GSCollisionAudit.audit(drawn.map, true)
	var found := 0
	var ghosts := 0
	var thick: Array[String] = []
	var solids: Array[AABB] = []

	for box: Dictionary in doc["boxes"]:
		if bool(box.get("solid", true)):
			solids.append(AABB(HsMapDoc.v3(box["at"]) - HsMapDoc.v3(box["size"]) * 0.5, HsMapDoc.v3(box["size"])))

	for box: Dictionary in doc["boxes"]:
		if bool(box.get("visible", true)) and not bool(box.get("solid", true)):
			ghosts += 1
			var size := HsMapDoc.v3(box["size"])
			var area := AABB(HsMapDoc.v3(box["at"]) - size * 0.5, size)
			var inside := false

			for solid in solids:
				inside = inside or solid.grow(0.01).encloses(area)

			if size.y > PAINT_THICKNESS and not inside:
				thick.append("%s at %s" % [box["mat"], box["at"]])

	if res.ok:
		var report: GSCollisionAudit = res.value
		found = report.count()
		print("  collision audit: %d meshes with no shape near them of %d, %d visible boxes not solid" % [found, report.examined, ghosts])

		for line in report.describe_lines().slice(1, 12):
			print("  %s" % line)

	var terrain_fault := _terrain_fault(drawn) if doc.has("terrain") else ""
	_check(res.ok and found == 0 and (res.value as GSCollisionAudit).examined > 0 and terrain_fault == "",
		"nothing drawn is walked through, and a map's terrain is ground", terrain_fault if res.ok else res.error.message)
	_check(thick.is_empty(), "every box that is drawn and not solid is paint", ", ".join(thick))
	await _dispose(drawn)


## The maps checked whose document names a converted world pack present under `res://world`.
func _drawn_worlds() -> Array:
	var out := []
	for id: String in _maps:
		var text := FileAccess.get_file_as_string("res://maps/%s.json" % id)
		var parsed: Variant = JSON.parse_string(text) if text != "" else null
		if parsed is Dictionary and (parsed as Dictionary).has("world"):
			var pack := str(((parsed as Dictionary)["world"] as Dictionary).get("pack", ""))
			if FileAccess.file_exists("res://world/%s/%s.json" % [pack, id]):
				out.append(id)
	return out


## A world pack drawn over the boxes: it replaces their meshes, lines up with them, and draws nothing the boxes do not collide with.
func _test_drawn_worlds(ids: Array) -> void:
	_section("drawn worlds: %s" % ", ".join(ids))
	for id: String in ids:
		var game := await _world(StringName(id), true)
		var batches_before := 0
		for child in game.map.get_node("Drawn").get_children():
			batches_before += 1 if child.has_meta(GSMapBoxWorld.META_BOX_BATCH) else 0
		var got: GSResult = await game.map.load_world()
		var drawn: Node3D = game.map.drawn_world.root if game.map.drawn_world != null else null
		var boxes_left := 0
		for child in game.map.get_node("Drawn").get_children():
			if child.has_meta(GSMapBoxWorld.META_BOX_BATCH) and not child.is_queued_for_deletion():
				boxes_left += 1
		_check(got.ok and got.value == true and drawn != null and batches_before > 0 and boxes_left == 0, "%s: the pack is drawn in place of the boxes" % id,
			"%s, %d of %d box meshes left" % [str(got.value) if got.ok else got.error.message, boxes_left, batches_before])
		var world_box := AABB()
		var first := true
		if drawn != null:
			for mi: Node in drawn.find_children("*", "MeshInstance3D", true, false):
				var b := (mi as MeshInstance3D).global_transform * (mi as MeshInstance3D).get_aabb()
				world_box = b if first else world_box.merge(b)
				first = false
		var solid := AABB()
		first = true
		for box: Dictionary in game.map.doc["boxes"]:
			if bool(box.get("solid", true)) and bool(box.get("visible", true)):
				var b := AABB(HsMapDoc.v3(box["at"]) - HsMapDoc.v3(box["size"]) * 0.5, HsMapDoc.v3(box["size"]))
				solid = b if first else solid.merge(b)
				first = false
		# Corner by corner, not centre to centre: a pitched roof or a wall brush that runs on into the sky is taller as boxes
		# than as drawn faces (up to ROOF_SLACK), and that must not read as the pack sitting off its boxes.
		var low := world_box.position - solid.position
		var high := world_box.end - solid.end
		_check(drawn != null and absf(low.x) < 0.5 and absf(low.z) < 0.5 and absf(low.y) < 0.5 and absf(high.x) < 1.0 and absf(high.z) < 1.0 and absf(high.y) < ROOF_SLACK,
			"%s: the pack lines up with the boxes" % id, "low corner %s apart, high corner %s apart" % [low, high])
		await get_tree().process_frame
		var res := GSCollisionAudit.audit(game.map, true)
		var found := (res.value as GSCollisionAudit).count() if res.ok else -1
		if res.ok:
			for line in (res.value as GSCollisionAudit).describe_lines().slice(1, 8):
				print("  %s" % line)
		_check(res.ok and found == 0, "%s: nothing the pack draws is walked through" % id, "%d meshes with no shape near them" % found)
		await _dispose(game)
	_finished()


func _dispose(game: HsGame) -> void:
	remove_child(game)
	game.free()
	await get_tree().process_frame


func _section(name: String) -> void:
	_sections_entered += 1
	_section_started = Time.get_ticks_msec()
	print(name)


func _finished() -> void:
	_sections_finished += 1
	print("  (%.1f s)" % ((Time.get_ticks_msec() - _section_started) / 1000.0))
