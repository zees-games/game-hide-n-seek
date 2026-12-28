extends "hs_game_play.gd"

## The simulation. Headless, authoritative, and the only thing that decides anything.
## A round is hiding and then seeking: one or two players are drawn as seekers, the hiders hide for [member HsConfig.hide_seconds] while the seekers are held blindfolded, then seekers catch hiders (a touch, or watching them, as the server decides) and each caught hider seeks where they stand. The round, sides and scoreboard are gs-match's (via [HsRules]); seeker rotation, taunts and health are gs-team's, gs-props' and gs-combat's.
## A catch is measured by the server between two bodies it simulates: a client cannot say "I touched them" (see [method _advance_catching]).

const HsRows := preload("hs_rows.gd")

## The players' movement in one native loop.
var _rows := HsRows.new(self)


func ensure_runtime() -> GSProfileRuntime:
	if profile_runtime == null:
		profile_runtime = GSProfileRuntime.new()
		# A method, not a lambda: a static may keep the runtime past the tree, and a lambda
		# there retains this path-based base script until exit frees it mid-walk (exit 134).
		profile_runtime.permit = _local_permit
	return profile_runtime


func _local_permit(actor: Variant, _flag: String) -> bool:
	return typeof(actor) == TYPE_STRING_NAME and actor == &"local"


func _init() -> void:
	# This game's pick: people pass through people (see `_build_physics`). With bodies solid, headless_bots' stand-in hiders lost 6 rounds of 6; the camera fade keeps a body out of the lens, and `mp_solidplayers 1` restores them.
	body_rules.solid = false


func _ready() -> void:
	if config == null:
		config = HsConfig.new()

	var valid := config.validate()

	if not valid.ok:
		GSLog.error(CHANNEL, "the configuration is not usable", {"why": valid.error.message})
		return

	_round_seed = config.seed_value

	_build_physics()
	if not body_rules.changed.is_connected(_on_body_rules_changed):
		body_rules.changed.connect(_on_body_rules_changed)
	_apply_gravity()
	_build_random()
	_build_props()
	_build_map()
	_build_combat()
	_build_effects()
	_build_match()
	_build_spectate()
	_build_progress()
	_build_taunts()

	if authoritative:
		# Before any document is read: the server's limits on one (`max_map_*`, 0 = none).
		HsMapDoc.apply_limits(config)
		catalogue = HsCatalogue.new()
		var _loaded := catalogue.load_from(config.map_directory)
		# With no server: the map packs on disk, and each one downloaded later.
		GSGameMapPacks.follow(catalogue.add_directory, "maps", _maps_arrived)
		# Subscribed maps (solo) and delivered ones (online) that the content index holds, of the
		# kind provides.json's `accepts` names. Own ids win; the index shows one session only.
		catalogue.follow_content(GSContentIndex.shared(),
			PackedStringArray([HsCatalogue.CONTENT_KIND]))
		# Laid out now, not on the first round: a warmup on an empty world is
		# indistinguishable from a map that failed to load.
		_lay_out_map()

	if register_service:
		GSRegistry.register(SERVICE, self)

	GSLog.info(CHANNEL, "world ready", config.describe())


## A map pack finished downloading: it joins the rotation, and is laid out if there was nothing to play.
func _maps_arrived() -> void:
	var _rotation := load_rotation()
	if map_doc.is_empty():
		_lay_out_map()


func _exit_tree() -> void:
	if register_service:
		GSRegistry.unregister_instance(SERVICE, self)



## The player's motor mask under `mp_solidplayers`, and the standing hull the others stop at
## (a player's body has no shape of its own). With the rule on, a stand-in stops at your
## shoulder instead of walking into your camera (the first play test, 1:37 and 2:20).
func _apply_body_mask(player: HsPlayer) -> void:
	if physics == null or player == null or player.controller == null:
		return
	body_rules.apply_to(player.controller, physics.collision_mask(&"player"), physics.layer_mask(&"player"))
	var tunables := player.controller.tunables
	body_rules.apply_hull(player, tunables.stand_height, tunables.radius)


## `mp_solidplayers` changed: every player's mask and hull now.
func _on_body_rules_changed() -> void:
	for id in players:
		_apply_body_mask(players[id] as HsPlayer)
	apply_pass_through()


## Three layers: the building, the people, and the furniture.
## People do not collide with people: shoving is a race decided by who walked into whom, drawn in the past on every client, and a hider pinned by a seeker's body would be playing a different game. So `mp_solidplayers` is 0 by default (`_init`); a touch is a distance the server measures (`tag_range` 1.2 m, past the 0.7 m two bodies keep), so tagging works either way.
func _build_physics() -> void:
	physics = GSPhysicsLayout.custom(&"hideseek", [&"world", &"player", &"prop", &"toy", &"footprint"])

	for layer in physics.layers:
		match layer.id:
			&"player":
				layer.collides_with = [&"world", &"prop"]
			# A loose toy: the rooms, the furniture and the other toys, never a person, who
			# walks through it and pushes it (see [method _advance_toys]).
			&"toy":
				layer.collides_with = [&"world", &"prop", &"toy"]
			# A toy's footprint, for the bots' walkable mesh only: nothing collides with it.
			&"footprint":
				layer.collides_with = []
			_:
				layer.collides_with = [&"player"]

	var built := physics.build()

	if not built.ok:
		GSLog.error(CHANNEL, "the collision layout would not build", {"why": built.error.message})
		physics = null


## The gravity the movement is tuned against, on this world's own physics SPACE: a project
## setting does not travel with a delivered pack.
func _apply_gravity() -> void:
	var world := get_world_3d()

	if world == null:
		return

	PhysicsServer3D.area_set_param(world.space, PhysicsServer3D.AREA_PARAM_GRAVITY, config.gravity)


func _build_random() -> void:
	random = GSRandomManager.new()
	random.name = "Random"
	random.register_as_service = false
	add_child(random)
	var _started := random.setup()
	random.reseed(_round_seed)


func _build_props() -> void:
	props_catalogue = HsProps.new()
	var count := props_catalogue.load_file()

	if count == 0:
		GSLog.error(CHANNEL, "no props: every map will be empty rooms", {})


func _build_map() -> void:
	map = HsMap.new()
	map.name = "Map"
	if spawn_model == null:
		spawn_model = HsSpawnEdit.make_model(self)
	map.spawn_model = spawn_model
	map.physics = physics
	map.catalogue = props_catalogue
	map.draw_world = draw_world
	map.tick_rate = tick_rate
	map.authoritative = authoritative
	map.toy_rules = toy_rules
	map.gravity = config.gravity
	add_child(map)


## Health, and nothing that shoots. What still takes it away is a fall and an administrator,
## and both arrive as damage so gs-moderation's god and buddha work as they do everywhere.
func _build_combat() -> void:
	combat = GSCombatManager.new()
	combat.name = "Combat"
	combat.is_authority = authoritative
	combat.register_service = false

	var damage_rules := GSDamageRules.new()
	damage_rules.friendly_fire = false
	damage_rules.self_damage = true
	combat.rules = damage_rules

	var settings := GSCombatConfig.new()
	settings.lag_compensation = false
	combat.config = settings
	# A trace nothing here fires, set anyway: without one gs-combat warns at every boot that
	# shots pass through walls, and a warning about nothing is how a reader learns to skim.
	var trace := GSTracePhysics.for_world(get_world_3d())

	if physics != null:
		trace.collision_mask = physics.layer_mask(&"world") | physics.layer_mask(&"prop")

	combat.trace = trace
	combat.resolver = GSDamageResolver.with_rules(damage_rules)
	add_child(combat)


func _build_effects() -> void:
	if authoritative and not draw_world:
		return

	var fx := GSFxCatalogue.new()

	var go := GSFxDef.new()
	go.id = &"go"
	go.kind = GSFxDef.Kind.SCREEN
	go.flash_peak = 0.18
	go.flash_colour = Color(0.98, 0.86, 0.35, 1.0)
	go.flash_decay_ms = 380
	fx.add(go)

	var got := GSFxDef.new()
	got.id = &"caught"
	got.kind = GSFxDef.Kind.SCREEN
	got.flash_peak = 0.35
	got.flash_colour = TEAM_COLOURS[1]
	got.flash_decay_ms = 600
	fx.add(got)

	effects = GSFxManager.new()
	effects.name = "Effects"
	effects.catalogue = fx
	effects.config = GSFxConfig.new()
	effects.register_as_service = false
	add_child(effects)
	GSLog.result(CHANNEL, "the effects layer", effects.setup())


func _build_match() -> void:
	match_node = GSMatch.new()
	match_node.name = "Match"
	match_node.register_service = false

	var match_config := GSMatchConfig.new()
	match_config.tick_rate = tick_rate
	match_config.auto_start = false
	match_config.log_transitions = false
	# Off: the sides are this game's to draw (see [method _draw_sides]), and they are uneven on
	# purpose.
	match_config.balance_between_rounds = false
	match_node.config = match_config

	var match_rules: GSMatchRules = HsRules.make()
	match_rules.intermission_sec = config.intermission_seconds
	match_rules.warmup_sec = config.warmup_seconds
	match_rules.countdown_sec = 0.0
	match_rules.team_based = true
	match_rules.min_players = 2
	match_rules.set(&"decision_fn", _decision)
	match_rules.time_limit_sec = config.hide_seconds + config.round_seconds + 60.0
	match_node.rules = match_rules

	# Scoped to the match node, which finds nothing: this game places its own players.
	match_node.spawns_ref = GSNodeRef.of_path(^".")
	add_child(match_node)

	match_node.round_started.connect(_on_round_started)
	match_node.round_ended.connect(_on_round_ended)

	var teams: Array[GSTeam] = [
		GSTeam.make(HIDERS, TEAM_NAMES[0], TEAM_COLOURS[0]),
		GSTeam.make(SEEKERS, TEAM_NAMES[1], TEAM_COLOURS[1]),
	]
	match_node.teams.teams = teams
	match_node.teams.force_balance = false
	match_node.teams.allow_choice = false
	match_node.teams.max_difference = 0
	match_node.teams.reindex()


func _build_spectate() -> void:
	spectate = HsSpectate.new()
	spectate.name = "Spectate"
	spectate.players = players
	spectate.sides = sides
	spectate.authoritative = authoritative
	spectate.tick_rate = tick_rate
	spectate.rules = spectate_rules
	add_child(spectate)

	# The config's number is only the starting point: from here `mp_forcecamera` is the rule.
	spectate_rules.force_camera = clampi(config.spectate_camera, 0, 2)
	var ready_now := spectate.setup()

	if not ready_now.ok:
		GSLog.warn(CHANNEL, "spectating is off", {"why": ready_now.error.message})
		remove_child(spectate)
		spectate.queue_free()
		spectate = null


func _build_progress() -> void:
	if not authoritative or not config.keep_progress:
		return

	progress = HsProgress.new()
	progress.name = "Progress"
	progress.players = players
	progress.sides = sides
	add_child(progress)

	var ready_now := progress.setup(config.progress_directory, config.report_progress)

	if not ready_now.ok:
		GSLog.warn(CHANNEL, "progress is off", {"why": ready_now.error.message})
		remove_child(progress)
		progress.queue_free()
		progress = null
		return

	progress.earned.connect(func(id: StringName, title: String, points: int) -> void:
		achievement_earned.emit(id, title, points)
	)


## The taunt list, on both ends: the server decides when a taunt plays, every client plays it.
func _build_taunts() -> void:
	taunts = GSPropTaunts.new()
	taunts.auto_after = config.auto_taunt_seconds
	taunts.auto_radius = config.auto_taunt_radius
	taunts.cooldown = config.taunt_cooldown
	taunts.points_voluntary = config.taunt_points
	taunts.points_forced = config.forced_taunt_points

	var text := FileAccess.get_file_as_string(HsPaths.rebase("res://" + config.taunt_file.trim_prefix("res://")))
	var parsed: Variant = JSON.parse_string(text) if text != "" else null
	var list: Variant = (parsed as Dictionary).get("taunts", []) if parsed is Dictionary else parsed

	if list is Array:
		var _added := taunts.add_all(list)

	if taunts.order.is_empty():
		GSLog.warn(CHANNEL, "no taunts; a hider can only be found by looking", {"file": config.taunt_file})


## Puts somebody in the world. [param wanted_side] is a side, or 0 to be placed.
## Somebody who joins while the seekers are out seeks: a hider dropped into a half-over round has had no time to hide, and benching them leaves them watching for minutes.
func add_player(
	player_id: StringName,
	display_name: String,
	wanted_side: int = 0,
	samples_input: bool = false
) -> HsPlayer:
	if players.has(player_id):
		return players[player_id]

	var side := SEEKERS if wanted_side == SEEKERS else HIDERS

	if authoritative and phase == Phase.SEEK and wanted_side == 0:
		side = SEEKERS

	var player := HsPlayer.new()
	player.name = "Player_%s" % String(player_id)
	player.player_id = player_id
	player.display_name = display_name
	player.samples_input = samples_input
	player.tick_rate = tick_rate
	player.config = config
	player.team = side
	add_child(player)

	if physics != null:
		var applied := physics.apply_to(player, &"player")

		if not applied.ok:
			GSLog.warn(CHANNEL, "a player could not be put on its collision layer", {"why": applied.error.message})

		_apply_body_mask(player)

	var opened := entities.open(
		GSEntity.KIND_PLAYER, player, &"", player_id, float(_tick) / float(maxi(tick_rate, 1))
	)
	player.entity_id = (opened.value as GSEntityHandle).id if opened.ok else 0

	var health := GSHealth.new()
	health.name = "Health"
	health.max_health = config.player_health
	health.health = health.max_health
	player.add_child(health)
	player.health = health

	if combat != null:
		combat.register_health(player.entity_id, health)

	if combat != null and player.controller != null:
		var fall := GSFallDamage.new()
		fall.name = "FallDamage"
		fall.rules = fall_rules
		fall.victim = player.entity_id
		fall.controller = GSNodeRef.of_path(player.controller.get_path())
		fall.controller.mode = GSNodeRef.Mode.ABSOLUTE
		fall.combat = GSNodeRef.of_path(combat.get_path())
		fall.combat.mode = GSNodeRef.Mode.ABSOLUTE
		# No ladders or noclip here; nobody is hurt between rounds (the intermission).
		fall.context_checks = {&"protected": func() -> bool: return phase == Phase.IDLE}
		player.add_child(fall)

	health.died.connect(func(damage: GSDamage) -> void: _on_player_died(player, damage))

	players[player_id] = player
	_rows.reseat()
	sides[player_id] = side

	# The trampolines and pads: in the movement, so a predicting client is thrown on the tick
	# the server throws it.
	player.controller.launcher = _launch
	var _b := player.controller.bounced.connect(_on_bounced)
	# And a turning roundabout carries whoever stands on it, after the move, the same way.
	player.controller.carrier = _carry

	if match_node != null:
		var seated := match_node.add_player(String(player_id), display_name, _tick, side)

		if not seated.ok:
			GSLog.error(CHANNEL, "gs-match refused a player", {"id": String(player_id), "why": seated.error.message})

	place_one(player)
	apply_pass_through()
	GSLog.debug(CHANNEL, "player joined", {"id": String(player_id), "side": side})
	player_added.emit(player_id)
	return player


## Puts one player where their side starts.
func place_one(player: HsPlayer) -> void:
	if map == null or map.doc.is_empty():
		return

	var spot := map.spawn(_spawn_side(team_of(player.player_id)), players.size() - 1)
	player.place_at(spot[0], spot[1])

	if spectate != null:
		spectate.spawned(String(player.player_id))


# hot-script: a leave, not a tick
func remove_player(player_id: StringName) -> void:
	if not players.has(player_id):
		return

	var player: HsPlayer = players[player_id]

	if combat != null and is_instance_valid(combat) and player.entity_id != 0:
		combat.forget(player.entity_id)
		var _closed := entities.close(player.entity_id, GSEntityTable.REASON_OWNER_LEFT)

	if match_node != null:
		match_node.remove_player(String(player_id))

	players.erase(player_id)
	_rows.reseat()
	sides.erase(player_id)
	bots.forget(player_id)
	_to_respawn.erase(player_id)

	if taunts != null:
		taunts.forget(player_id)

	player.queue_free()
	if block_rules != null:
		block_rules.call(&"forget", player_id)
	apply_pass_through()

	if spectate != null:
		spectate.left(String(player_id))

	if progress != null:
		progress.leave(player_id)

	player_removed.emit(player_id)



func _physics_process(delta: float) -> void:
	if not authoritative or match_node == null or external_tick:
		return

	simulate(delta)


## One tick, counted by this world. What an offline client and the suite use.
func simulate(delta: float) -> void:
	_tick += 1
	_step(delta)


## One tick, numbered by the netcode. What the bridge uses.
func tick_once(tick: int) -> void:
	if match_node == null:
		return

	_tick = tick
	_step(delta_for_tick())


## After everybody moved: a player who came down onto another's head hurts them (cvars `sv_stomp*`, off by
## default), and bounces. Server-side; a client sees the health arrive.
# hot-script: damage rules on a tick with a fall; GSSimHideRound.stomps finds who is near
func _resolve_stomps() -> void:
	if _pre_vy.is_empty() or not authoritative or not stomp.rules.enabled or combat == null or phase == Phase.IDLE:
		return

	if _round == null:
		return

	var gathered: Array = _round.call(&"stomps", players, _pre_vy, stomp.rules.head_tolerance, stomp.get_script() == GSStomp, HsPlayer)  # perf-lint: allow dynamic_call gs-sim is asked by name; one call a tick
	var hulls: Array = gathered[0]  # perf-lint: allow untyped_array (from gs-sim)
	var near: Dictionary = gathered[1]  # perf-lint: allow untyped_array (from gs-sim)

	for id: StringName in _pre_vy:
		var player: HsPlayer = players[id]

		if not player.is_alive():
			continue

		var state: GSFpsState = player.controller.state
		var victim_id := stomp.find(player.entity_id, state.position, player.controller.tunables.radius,
			-float(_pre_vy[id]), -1, near.get(id, hulls), _tick, tick_rate)

		if victim_id == 0:
			continue

		var hit := GSDamage.make(player.entity_id, victim_id, stomp.amount(), null)
		hit.tick = _tick
		hit.point = state.position
		hit.context = {"why": &"stomp", "ignores_teams": true}
		var _applied := combat.apply_damage(hit)

		if hit.refused:
			continue

		if stomp.rules.bounce > 0.0:
			state.velocity.y = stomp.rules.bounce


func _step(delta: float) -> void:
	_respawn_the_fallen()
	if _clock != null:
		_clock.hide_seek(self, delta, _round, MAP_TUNING)
	_advance_holds()
	_drive_bots()
	_advance_use()
	_advance_doors()

	_pre_vy.clear()
	_move_players(delta)
	_resolve_stomps()

	_advance_toys(delta)

	_watch_world()
	_advance_catching(delta)
	_advance_taunts()
	_advance_beacons()
	_advance_flashlights()

	if combat != null:
		combat.tick(_tick, delta)

	if spectate != null:
		spectate.advance(_tick)

	if sides_are_playable() or phase != Phase.IDLE:
		match_node.tick(_tick)



## What every stand-in presses this tick: [code]hs_bots.gd[/code].
func _drive_bots() -> void:
	bots.drive()


func describe() -> Dictionary:
	return {
		"round": round_number,
		"phase": Phase.keys()[phase],
		"left": "%.0f s" % seconds_left(),
		"map": str(map_doc.get("id", "-")),
		"players": players.size(),
		"hiders": alive_on(HIDERS),
		"seekers": alive_on(SEEKERS),
		"first_caught": String(first_caught) if first_caught != &"" else "-",
		"decided": _winner_name if _decided else "-",
		"maps": catalogue.maps.size() if catalogue != null else 0,
		"phase_id": phase,
	}


## Everybody alive and in play moves: one native loop (hs_rows.gd), or each in turn here.
# hot-script: the loop below runs only where the native rows cannot (an older addon or gs-sim, a subclass's own step)
func _move_players(delta: float) -> void:
	if _round != null and _rows.ready(players):
		_rows.tick(_round, _tick, delta, _pre_vy)
		return

	for id: StringName in players:
		var player: HsPlayer = players[id]

		if player.is_alive() and not player.watching:
			# Only a fall that can stomp is kept: nothing to resolve (and no hull list) on other ticks.
			if stomp.rules.enabled and -player.controller.state.velocity.y >= stomp.rules.min_speed:
				_pre_vy[id] = player.controller.state.velocity.y

			step_against_view(id, _tick, player.simulate.bind(_tick, delta))  # perf-lint: allow dynamic_call the script loop, moved from _step


func describe_lines() -> PackedStringArray:
	var lines := PackedStringArray(["hideseek, round %d" % round_number])
	var facts := describe()

	for key: String in facts:
		lines.append("  %-12s %s" % [key, facts[key]])

	for id: StringName in players:
		var player: HsPlayer = players[id]
		lines.append("  %-8s %-18s %s%s%s" % [
			side_name(team_of(id)), player.display_name,
			"caught" if player.caught else "-",
			" seen %d%%" % int(player.sight_meter * 100.0) if player.sight_meter > 0.0 else "",
			"" if player.is_alive() else " (out)",
		])

	if map != null:
		lines.append_array(map.describe_lines())

	return lines
