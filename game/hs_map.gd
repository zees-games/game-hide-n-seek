extends GSMapBoxWorld

const HsMapDoc := preload("hs_map_doc.gd")
const HsSpawnEdit := preload("hs_spawn_edit.gd")
const HsMaterials := preload("hs_materials.gd")
const HsDoors := preload("hs_doors.gd")
const HsPaths := preload("hs_paths.gd")

## A hide-n-seek map: gs-map's [GSMapBoxWorld] (the boxes, furniture, lamps and sky, the same collision on every machine)
## with this game's pastel materials, doors, toys, a shipped light bake and a converted world pack drawn over the boxes.
## The sun's shadow reach is the map's `sun_shadow_distance`, else the `hs_sun_shadow_distance` cvar (default 60 m).

const CHANNEL := "hs.map"

## Props whose longest side is under this many metres cast no sun shadow, and the sun's cascades (gs-game
## GSGameShadowRules; `cl_prop_shadow_min` / `cl_shadow_splits` override them, -1 keeps these, 0 the old way).
const PROP_SHADOW_MIN := 1.0
const SUN_SHADOW_SPLITS := 2

## Where a document's converted world pack is: hide-n-seek-maps/world, linked; rebased.
const WORLD_ROOT := "res://world"

## The surface kinds a drawn world's generic faces use, when the game vendors them (gs-map's tools/sync-surfaces.sh); else the addon's.
const SURFACES_ROOT := "res://assets/surfaces"

## Where a map's baked light is shipped (made by `tools/bake_lightmaps.sh`; gs-map's GSMapBoxBake), and the version of what this game bakes.
const BAKE_PATH := "res://lightmaps/%s.res"
const BAKE_VERSION := 1

## The F9 spawn edits (HsSpawnEdit), or null.
var spawn_model: GSGameMapEditSpawns = null

## The doors, which move: their own node, because everything else here never does.
var doors: HsDoors = null

## The map's toys (gs-props' [GSPropBodyBox]): balls, swings, see-saws, switches. Simulated where [member authoritative],
## posed from snapshots elsewhere; under the game's `sv_toys*` [member toy_rules]. Set by the game before it builds.
var toys: GSPropBodyBox = null

## Whether a client draws a document's `world` pack in place of its boxes ([method load_world]).
var use_worlds: bool = true

## The drawn world pack, or null while the boxes are what is seen.
var drawn_world: GSMapDrawnWorld = null

## The drawn world's credit line (its author, and the art whose licence asks for a name); empty without one.
var world_credits: String = ""

## Whether a map's baked light is laid over it when the game ships one (the bake tool turns it off to build what it bakes).
static var use_bakes: bool = true

## The LightmapGI laid over this map, or null: its lamps then light it live.
var baked: LightmapGI = null


func _init() -> void:
	log_channel = CHANNEL
	bake_boxes = true
	GSGameShadowRules.set_game_defaults(PROP_SHADOW_MIN, SUN_SHADOW_SPLITS)
	# The ambient is a near-neutral pale grey, not the map's own colour: a cool fill turned every room lavender.
	ambient_mix = 0.0


## Where seat [param seat] of [param side] starts: the map's own spawns, with a saved F9 edit over them.
func spawn(side: String, seat: int) -> Array[Variant]:
	if spawn_model != null:
		var edited := spawn_model.seat(HsSpawnEdit.team_of_side(side), seat, String(id()))
		if not edited.is_empty():
			return edited
	return super.spawn(side, seat)


func _box_material(mat: String, tint: Color) -> Material:
	var look := str(doc.get("look", "pastel"))
	if mat == "water":
		var water := HsMaterials.water_in(look)
		if water != null:
			return water
	return HsMaterials.material_in(mat, tint, look)


func _is_transparent(mat: String) -> bool:
	return HsMaterials.is_transparent(mat)


func _build_moving() -> void:
	doors = HsDoors.new()
	doors.name = "Doors"
	doors.physics = physics
	doors.draw_world = draw_world
	doors.tick_rate = tick_rate
	add_child(doors)
	doors.build(doc)
	toys = _make_toys() as GSPropBodyBox


## Small props and door handles lose their live sun shadow, except while the bake tool builds what it bakes (the bake keeps theirs).
func _after_environment() -> void:
	if use_bakes:
		var _cut := GSGameShadowRules.trim_props(_drawn) + GSGameShadowRules.trim_props(doors)
	GSGameShadowRules.apply_splits(_sun)
	_attach_bake()


func _on_clear() -> void:
	doors = null
	toys = null
	baked = null
	drawn_world = null
	world_credits = ""


func _describe_counts() -> PackedStringArray:
	return PackedStringArray(["doors      %d" % (doc.get("doors", []) as Array).size()])


## Draws the document's converted `world` pack (gs-map's [GSMapDrawnWorld]) in place of the box meshes, on a client. The boxes,
## props, doors and toys still collide and the bots' mesh is baked from them; the pack is only what is seen. A pack that is not
## here, will not read or was made at another scale leaves the boxes drawn. Succeeds with true when the world is drawn.
func load_world() -> GSResult:
	var spec: Dictionary = doc.get("world", {})
	if not draw_world or not use_worlds or spec.is_empty() or _drawn == null:
		return GSResult.success(false)
	var wanted := id()
	var prefix := HsPaths.rebase(WORLD_ROOT).path_join(str(spec["pack"])).path_join(String(wanted))
	if not FileAccess.file_exists(prefix + ".json"):
		return GSResult.success(false)
	var read: GSResult = await GSMapDrawnWorld.read(prefix, GSRegistry.get_service(&"gs_cloud_client"))
	if id() != wanted or _drawn == null:
		return GSResult.success(false)
	if not read.ok:
		GSLog.warn(CHANNEL, "a map's world would not read; its boxes are drawn", {"map": String(wanted), "at": prefix, "why": read.error.message})
		return read
	var world: GSMapBspMesh = read.value
	var mpu := float((world.manifest.get("units", {}) as Dictionary).get("metres_per_unit", 0.0))
	if absf(mpu - float(spec["metres_per_unit"])) > 1e-5:
		GSLog.warn(CHANNEL, "a map's world was made at another scale; its boxes are drawn", {"map": String(wanted), "pack": mpu, "doc": spec["metres_per_unit"]})
		return GSResult.fail(GSError.CODE_INVALID, "world pack scale differs", prefix)
	await attach_world(world, HsMapDoc.v3(spec["offset"]))
	return GSResult.success(drawn_world != null)


## Lays [param world] over the map at [param offset] (the importer's shift, undone): the box meshes and their contact shade
## out, the document's lamps freed when the bake holds them. Props, doors and toys stay drawn: they are this game's, not the pack's.
## Built over frames behind the client's closed load gate ([GSMapSlicedBuild]; `--map_slice_ms=0` builds in one).
func attach_world(world: GSMapBspMesh, offset: Vector3) -> void:
	for child in _drawn.get_children():
		if child.has_meta(META_BOX_BATCH) or String(child.name) == "ContactShade":
			_drawn.remove_child(child)
			child.queue_free()
	var lamps := _drawn.get_children().filter(func(n: Node) -> bool: return n is OmniLight3D)
	var surfaces := HsPaths.rebase(SURFACES_ROOT)
	var wanted := id()
	var made: GSMapDrawnWorld = await GSMapSlicedBuild.drawn(_drawn, world, {
		"transform": Transform3D(Basis.IDENTITY, offset),
		"surfaces_root": surfaces if DirAccess.dir_exists_absolute(surfaces) else GSMapSurfaces.DEFAULT_ROOT,
		"environment": _environment.environment if _environment != null else null,
		"lamps": lamps,
		"cloud": GSRegistry.get_service(&"gs_cloud_client"),
	})
	if made == null or id() != wanted:
		return
	drawn_world = made
	world_credits = drawn_world.credits
	GSLog.info(CHANNEL, "the map is drawn from its world pack", {"map": String(id()), "lit": drawn_world.lit != null, "credits": world_credits})


## What this map's bake must have been made from: the boxes, lamps and environment, and the versions of everything that lays them out.
func light_fingerprint() -> String:
	return GSMapBoxBake.fingerprint({
		"hs": BAKE_VERSION, "boxes": doc.get("boxes", []), "lights": doc.get("lights", []), "environment": doc.get("environment", {}),
		"look": doc.get("look", ""),
	})


## The map's baked light laid over it, if the game ships one made from this document. A map drawn from a world pack has none.
func _attach_bake() -> void:
	if not use_bakes or not doc.get("world", {}).is_empty():
		return
	var lamps := _drawn.get_children().filter(func(n: Node) -> bool: return n is OmniLight3D)
	var res := GSMapBoxBake.attach(self, HsPaths.rebase(BAKE_PATH % String(id())), light_fingerprint(), lamps)
	if res.ok:
		baked = res.value
