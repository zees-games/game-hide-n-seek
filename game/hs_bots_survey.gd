extends "hs_bots_base.gd"
## The survey, the nav mesh and the per-bot bookkeeping of [HsBots] (a middle layer, split off for size); never loaded on its own.

const HsMap := preload("hs_map.gd")


func settings() -> GSBotSettings:
	return GSBotSettings.of(game)


func now() -> float:
	return float(int(game.get("_tick"))) / float(maxi(int(game.get("tick_rate")), 1))


func dt() -> float:
	return 1.0 / float(maxi(int(game.get("tick_rate")), 1))


## A new round or map: every bot forgets what it was doing.
func reset() -> void:
	_placed = false
	_own_streams.clear()
	if _brain != null:
		_brain.reset()
	if _ears != null:
		_ears.call(&"clear")  # perf-lint: allow dynamic_call (once a round)
	_pool.clear()


func forget(player_id: StringName) -> void:
	_own_streams.erase(player_id)
	if _brain != null:
		_brain.forget(player_id)


## What gs-sim says of one stand-in, a copy to read: its mode and why, its spot, goal, path and how long it has been stuck.
func _state_of(player: HsPlayer) -> Dictionary:
	return _brain.state_of(player.player_id) if _brain != null else {}


## Somebody was caught: the shout, and the new seeker standing where they were, is a sound every
## hider within earshot hears and moves away from.
func on_caught(player_id: StringName) -> void:
	var players: Dictionary = game.get("players")
	if not players.has(player_id):
		return
	var who: HsPlayer = players[player_id]
	_shout(who, true)


## A taunt was played: a shout every bot within earshot hears.
func on_taunted(player_id: StringName) -> void:
	var players: Dictionary = game.get("players")
	if not players.has(player_id):
		return
	var who: HsPlayer = players[player_id]
	_shout(who, false)


func _shout(who: HsPlayer, caught: bool) -> void:
	if _ears_bind():
		_ears.call(&"shout", who.controller.state.position, who.player_id, now(), caught)  # perf-lint: allow dynamic_call (one shout)


## Makes the native half of the bots' tick, once; false without the library or with an older one.
func _ears_bind() -> bool:
	if not _ears_tried:
		_ears_tried = true
		if GSSim.has(&"hide_tick"):
			# Read with get(): a GameSpice Sim without the row is a parse error when it is indexed.
			var modules: Dictionary = GSSim.MODULES  # perf-lint: allow untyped_array (gs-sim's own table)
			_ears = ClassDB.instantiate(modules.get(&"hide_tick", &""))
			_ears.call(&"set_eyes", HsPlayer.EYE_HEIGHT, HsPlayer.BODY_CROUCH - 0.15)  # perf-lint: allow dynamic_call (once, when it is made)
	return _ears != null


## Bakes and surveys the map now built, once per map. Only where bots run (the server, or solo).
func _prepare() -> void:
	var map: Node3D = game.get("map")
	var doc: Dictionary = game.get("map_doc")
	var key := "%s|%d" % [str(doc.get("id", "")), map.get_instance_id() if map != null else 0]

	if map == null or key == _surveyed:
		return

	if key != _baked:
		_bake_map(map, doc, key)
		return

	if int(game.get("_tick")) < _survey_at or not nav.is_ready():
		return

	# A doorway a body walks through but the mesh does not (the baker rounds the radius up and erodes both jambs) cuts the hiders'
	# spawn off from the seekers', so nobody has a spot. Bake once more with a one-cell radius.
	if _nav_radius > GSBotNav.CELL and not _spawns_joined(map):
		_nav_radius = GSBotNav.CELL
		GSLog.info(CHANNEL, "the spawns are not joined on the mesh; baking narrower", {"map": str(doc.get("id", ""))})
		_baked = ""
		_narrowing = true
		_prepare()
		return

	if not _islands_joined:
		_islands_joined = true
		_join_islands()

	# The annotation is a job: stepped a fixed number of slices each tick (never by the clock, so
	# a seeded round plays the same), and the hiders wait for it as they waited for the bake.
	if _job == null and not _job_done:
		_job = _begin_annotation(map, doc)
		_job_steps = 0
	if _job != null:
		var stepped := Time.get_ticks_usec()
		for _i in range(ANNOTATE_STEPS_PER_TICK):
			_job_steps += 1
			if not _job.step():
				break
		annotate_ms += (Time.get_ticks_usec() - stepped) / 1000.0
		if _job.state == GSJob.State.RUNNING or _job.state == GSJob.State.PENDING:
			return

	_finish_survey(key, map, doc)


## Bakes the navigation mesh for the map, and sets when to survey it (the server takes the mesh in on a later frame).
func _bake_map(map: Node3D, doc: Dictionary, key: String) -> void:
	_baked = key
	_islands_joined = false
	if not _narrowing:
		_nav_radius = HsPlayer.BODY_RADIUS
	_narrowing = false
	spots.clear()
	sweep.clear()
	annotations = null
	_job = null
	_job_done = false
	_pool.clear()
	# The walls, floors and furniture, never the doors: a door baked shut is a doorway the
	# mesh does not go through.
	var still: Array = [map.get("_solid"), map.get("_furniture")]
	# And round every toy that stands in the way (a swing's sweep, a see-saw, a trampoline):
	# a bot never paths across one. The loose toys are not in it; a bot walks through a
	# ball and pushes it, as anybody does.
	var toys: Variant = map.get("toys")
	if toys is GSPropBodyBox:
		still.append_array((toys as GSPropBodyBox).nav_bodies())
	var baked := nav.bake(map, {"radius": _nav_radius, "height": HsPlayer.BODY_CROUCH, "climb": HsPlayer.BODY_STEP}, 0, still)
	if not baked.ok:
		_surveyed = key
		GSLog.warn(CHANNEL, "no walkable mesh for the bots; they walk straight", {"map": str(doc.get("id", "")), "why": baked.error.message})
	# The navigation server takes the mesh in on a later frame; survey a quarter of a second
	# of game time on, always the same tick, so a round plays the same however the frames
	# fall (and later still only when the server is that slow).
	_survey_at = int(game.get("_tick")) + maxi(int(game.get("tick_rate")) / 4, 1)
	return


## Keeps the annotated spots and the sweep (or the random survey when nothing annotated) and logs what it cost.
func _finish_survey(key: String, map: Node3D, doc: Dictionary) -> void:
	_surveyed = key
	var started := Time.get_ticks_usec()
	var random: GSRandomManager = game.get("random")
	var stream := random.stream_for(&"bot_survey", hash(str(doc.get("id", ""))) % 65536)

	annotations = _finish_annotation(doc)
	if annotations != null and not annotations.hiding.is_empty():
		spots = _walkable_spots(annotations.hiding_spots(), map)
		sweep = _random_survey(map, stream, SWEEP_POINTS, SURVEY_PROPS / 3)
	else:
		# Nothing annotated (no mesh, or a map with no walls to hide by): the old random survey.
		spots = _random_survey(map, stream, SURVEY_POINTS, SURVEY_PROPS)
		sweep = []
	survey_ms = (Time.get_ticks_usec() - started) / 1000.0 + nav.bake_ms + annotate_ms
	GSLog.debug(CHANNEL, "surveyed the map for the bots", {
		"map": str(doc.get("id", "")), "spots": spots.size(), "nav_ms": snappedf(nav.bake_ms, 0.1), "ms": snappedf(survey_ms, 0.1),
		"links": links_used, "chokepoints": annotations.chokepoints.size() if annotations != null else 0, "cached": annotate_cached,
		"steps": _job_steps,
	})


## The old survey (random points and points beside props, scored by random watchers): the sweep's open-floor places, the fallback without
## annotations, and the yardstick `headless_bots` measures hiding against ([method legacy_picks]).
## Spots a seeker can walk to from its spawn: unjoined places (a slab above the roof) filled the shortlist; all of them when none is joined.
func _walkable_spots(all: Array[Dictionary], map: Node3D) -> Array[Dictionary]:
	if not nav.is_ready():
		return all
	var from := nav.closest((map.call("spawn", "seekers", 0) as Array)[0])
	var joined: Array[Dictionary] = []
	for spot in all:
		if nav.joined(from, spot["at"]):
			joined.append(spot)
	return joined if not joined.is_empty() else all


## Whether the first hiders' spawn can walk to the first seekers' on the mesh.
func _spawns_joined(map: Node3D) -> bool:
	var hider: Vector3 = (map.call("spawn", "hiders", 0) as Array)[0]
	var seeker: Vector3 = (map.call("spawn", "seekers", 0) as Array)[0]
	return nav.joined(hider, seeker)


func _random_survey(map: Node3D, stream: GSRandomStream, points: int, prop_count: int) -> Array[Dictionary]:
	var candidates := PackedVector3Array()

	for _i in range(points):
		candidates.append(nav.random_point(stream))

	# Beside furniture, where people hide: a point a little out from a side of the prop, put
	# on the walkable mesh.
	var props: Array = map.get("props")
	var step := maxi(1, props.size() / maxi(prop_count, 1))
	for i in range(0, props.size(), step):
		var prop: Dictionary = props[i]
		var frame: Transform3D = prop["transform"]
		var size: Vector3 = prop["size"]
		var side := Vector3(1.0, 0.0, 0.0).rotated(Vector3.UP, stream.next_range_f(0.0, TAU))
		var beside := frame.origin + side * (maxf(size.x, size.z) * 0.5 + 0.5)
		var on := nav.closest(beside)
		if on.distance_to(beside) < 0.8:
			candidates.append(on)

	var watchers := PackedVector3Array()
	for _i in range(WATCHERS):
		watchers.append(nav.random_point(stream) + Vector3(0.0, HsPlayer.EYE_HEIGHT, 0.0))

	return GSBotHiding.survey(candidates, watchers, _los)


## What the map means to somebody walking it: [GSNpcAiNavAnnotator] over the baked mesh, seeded with every spawn, doors left out, cached under `user://nav`.
## Returns the job to step, or null on a cache hit; [method _finish_annotation] then adds drop and jump-up links as ride edges.
func _begin_annotation(map: Node3D, doc: Dictionary) -> GSJob:
	annotate_cached = false
	annotate_ms = 0.0
	links_used = 0
	_annotator = null
	_cached = null
	_job_done = true
	if nav.mesh == null or not nav.is_ready():
		return null

	var annotator := GSNpcAiNavAnnotator.new(nav.mesh, map.get_world_3d())
	annotator.agent_radius = HsPlayer.BODY_RADIUS
	annotator.stand_height = HsPlayer.BODY_HEIGHT
	annotator.crouch_height = HsPlayer.BODY_CROUCH
	annotator.eye_height = HsPlayer.EYE_HEIGHT
	annotator.climb = HsPlayer.BODY_STEP
	annotator.random_seed = hash(str(doc.get("id", ""))) % 65536 + 1
	annotator.exclude = _door_rids()
	# Fewer links than the default two metres apart: a camp's cabins on stilts gave four hundred,
	# and a way down every metre is not a hiding place anybody uses.
	annotator.link_spacing = LINK_SPACING
	# A way down of two metres at most: a four-metre drop off a landing was a rail the bot stood
	# at for twenty seconds (the ray at knee height does not see a rail), and nobody drops that
	# far to hide.
	annotator.drop_max = DROP_MAX
	var physics: Object = game.get("physics")
	if physics != null:
		annotator.collision_mask = int(physics.call("layer_mask", &"world")) | int(physics.call("layer_mask", &"prop"))
	var seeds := PackedVector3Array()
	for side in ["hiders", "seekers"]:
		for i in range(((doc.get("spawns", {}) as Dictionary).get(side, []) as Array).size()):
			seeds.append(nav.closest((map.call("spawn", side, i) as Array)[0]))
	annotator.seeds = seeds
	_annotator = annotator

	var loaded := GSNpcAiNavAnnotations.load_file(_cache_path(), annotator.cache_key())
	if loaded.ok:
		_cached = loaded.value
		annotate_cached = true
		return null
	return annotator


func _cache_path() -> String:
	return "user://nav/%s.json" % _annotator.cache_key()


func _finish_annotation(doc: Dictionary) -> GSNpcAiNavAnnotations:
	if _annotator == null:
		return null
	var found: GSNpcAiNavAnnotations = _cached
	if found == null:
		if _annotator.state != GSJob.State.DONE or _annotator.result == null or not _annotator.result.ok:
			GSLog.warn(CHANNEL, "the map could not be annotated; the bots use a random survey", {"map": str(doc.get("id", ""))})
			return null
		found = _annotator.annotations
		var _saved := found.save(_cache_path())

	# Drops and short jumps up: the mesh does not join a table top to the floor, the bot can.
	# A gap is a running jump the stand-ins do not make.
	var ride := 0
	nav.begin_batch()
	for link in found.links:
		var kind := int(link["kind"])
		if kind == GSNpcAiNavAnnotations.LINK_DROP or kind == GSNpcAiNavAnnotations.LINK_JUMP_UP:
			# Both ends on the mesh itself: a link end off it made the engine's path query fail.
			if nav.closest(link["from"]).distance_to(link["from"]) > 0.3 or nav.closest(link["to"]).distance_to(link["to"]) > 0.3:
				continue
			nav.add_ride(link["from"], link["to"], ride, 1.5)
			ride += 1
			if kind == GSNpcAiNavAnnotations.LINK_JUMP_UP:
				_jump_feet.append(link["from"])
	nav.end_batch()
	links_used = nav.rides().size()
	return found


## Links a map's bake joined, keyed by map and radius, so a later round on the same map skips the rim scan.
static var _join_cache: Dictionary = {}


## gs-bot's own drops, hops and stitches over the rims, which join the islands a bake leaves round stairs, steps and seams; a hop or stitch that climbs is jumped at its foot.
func _join_islands() -> void:
	_jump_feet.clear()
	# By map id, not [member _baked]: that carries the map node's instance id, so every round missed.
	var cache_key := "%s@%.3f" % [str((game.get("map_doc") as Dictionary).get("id", "")), _nav_radius]
	if _join_cache.has(cache_key):
		nav.clear_rides()
		# One map update for the whole replay, not one per ride.
		nav.begin_batch()
		for edge in _join_cache[cache_key]:
			nav.add_ride(edge["from"], edge["to"], int(edge["id"]), float(edge["cost"]))
		nav.end_batch()
	else:
		var _stats := GSBotLinks.new().join(nav)
		_join_cache[cache_key] = nav.rides()

	for edge in nav.rides():
		var id := int(edge["id"])
		var is_jump := (id >= GSBotLinks.HOP_ID and id < GSBotLinks.LADDER_ID) or id >= GSBotLinks.STITCH_ID

		if is_jump and float(edge["to"].y) - float(edge["from"].y) > HsPlayer.BODY_STEP:
			_jump_feet.append(edge["from"])



func _los(a: Vector3, b: Vector3) -> bool:
	return bool(game.call("_clear_between", a, b, true))


## The doors' bodies, for a ray that looks past them; gathered once for each map.
func _door_rids() -> Array[RID]:
	var map: Node3D = game.get("map")
	var doors: Object = map.get("doors") if map != null else null
	if doors == null:
		return []
	var specs: Array = doors.get("doors")
	if _door_rid_list.size() != specs.size() or _door_rid_doors != doors:
		_door_rid_list.clear()
		_door_rid_doors = doors
		for door: Dictionary in specs:
			var body: Variant = door.get("body")
			if body is CollisionObject3D:
				_door_rid_list.append((body as CollisionObject3D).get_rid())
	return _door_rid_list


## The door set whose shut panels gs-sim holds, and how many.
var _shut_panels_for: Object = null
var _shut_panels := 0


## Hands gs-sim where each door's panel is when shut, once per door set.
func _cache_shut_panels() -> void:
	var map: Node3D = game.get("map")
	var doors: Object = map.get("doors") if map != null else null
	var total := int(doors.call("count")) if doors != null else 0  # perf-lint: allow dynamic_call (one call a tick)
	if _shut_panels_for == doors and _shut_panels == total:
		return
	_shut_panels_for = doors
	_shut_panels = total
	var at := PackedVector3Array()
	at.resize(total)
	for index in range(total):
		at[index] = (doors.call("panel_transform", index, 0.0) as Transform3D).origin
	_ears.call(&"set_panels", at)  # perf-lint: allow dynamic_call (once per door set)


## The first few seeker spawns.
func _seeker_starts(map: HsMap) -> PackedVector3Array:
	var out := PackedVector3Array()
	for i in range(4):
		out.append(map.spawn("seekers", i)[0])
	return out


## The hiding spots as a hider sees them: out of sight first (exposure), tucked in (enclosure), best behind cover from the seekers' start
## ([method cover_from]). Folded into `exposure` so [GSBotHiding.choose] ranks them as before; the measured share stays in `seen_exposure`.
func _hider_pool(threats: PackedVector3Array) -> Array[Dictionary]:
	if not _pool.is_empty() and _pool_threats == threats:
		return _pool
	_pool.clear()
	_pool_threats = threats
	var covered := {}
	if annotations != null and not annotations.hiding.is_empty():
		var behind := {}
		for threat in threats:
			for spot in annotations.cover_from(threat, threat, 1000.0, "low"):
				behind[spot["at"]] = int(behind.get(spot["at"], 0)) + 1
		for at: Vector3 in behind:
			if int(behind[at]) >= threats.size():
				covered[at] = true
	for spot in spots:
		var copy := spot.duplicate()
		var raw := float(spot["exposure"])
		copy["seen_exposure"] = raw
		copy["covered"] = covered.has(spot["at"])
		copy["exposure"] = clampf(raw - ENCLOSED_BONUS * float(spot.get("enclosure", 0.0)) - (COVER_BONUS if covered.has(spot["at"]) else 0.0), 0.0, 1.0)
		_pool.append(copy)
	return _pool


## How fast a seeker searches: [constant SEARCH_PACE], or the map's own `seeker_pace` (0 to 1)
## where its furniture and floors hide more than a slow search clears in a round (the converted
## flats and restaurants: a pace of 0.28 found two of four hiders in 240 s).
func _search_pace() -> float:
	var doc: Dictionary = game.get("map_doc") if game != null else {}
	var asked := float(doc.get("seeker_pace", 0.0))
	return clampf(asked, 0.1, 1.0) if asked > 0.0 else SEARCH_PACE
