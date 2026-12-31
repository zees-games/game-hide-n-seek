extends "hs_game_catching.gd"
## The round's rules in play of [HsGame]: catching, doors, toys, taunts, beacons (a middle layer, split off for size); never used on its own.


func _on_round_started(number: int) -> void:
	round_number = number
	_round_seed = config.seed_value + number * 7919
	random.reseed(_round_seed)

	# A new map once this one has had its rounds, or as soon as the players voted for one.
	if next_map_id != &"" or (_rounds_on_map >= config.rounds_per_map and not _map_unplayed):
		_lay_out_map()

	_map_unplayed = false
	_decided = false
	_winner = 0
	_winner_name = ""
	seek_elapsed = 0.0
	bots.reset()
	_to_respawn.clear()

	if taunts != null:
		taunts.reset()

	# Every door back to how the map has it: last round's open cupboard is not this round's
	# clue.
	if map.doors != null:
		map.doors.reset()

	# And every toy home: a ball kicked into last round's hiding place is not a pointer to it.
	if map.toys != null:
		map.toys.reset()

	_draw_sides()
	_first_caught_before = first_caught
	first_caught = &""
	_place_everybody()

	if progress != null:
		progress.on_round_began()

	_set_phase(Phase.HIDE)
	round_began.emit(number, map.id())

	GSLog.info(CHANNEL, "round began", {
		"number": number, "map": String(map.id()), "seed": _round_seed,
		"players": players.size(), "seekers": ", ".join(_names(players_on(SEEKERS))),
	})


func _on_round_ended(number: int, winner: int, _outcome: int) -> void:
	_set_phase(Phase.IDLE)
	_rounds_on_map += 1

	if not _decided:
		_winner_name = "the round ran out"

	if progress != null:
		progress.on_round_over(winner)

	round_over.emit(number, winner, _winner_name)
	GSLog.info(CHANNEL, "round over", {"number": number, "winner": _winner_name})


## Who seeks first this round: [GSTeamRotation], with the server's mode and the players'
## wishes — or, under FIRST_CAUGHT, whoever was caught first last round and the draw for the
## rest.
func _draw_sides() -> void:
	var keys: Array[StringName] = []

	for id: StringName in players:
		keys.append(id)

	keys.sort_custom(func(a: StringName, b: StringName) -> bool: return String(a) < String(b))

	var wishes := {}

	if config.allow_side_choice:
		for id in keys:
			match (players[id] as HsPlayer).side_wish:
				SEEKERS:
					wishes[id] = 1
				HIDERS:
					wishes[id] = -1

	var want := seekers_for(keys.size())
	var chosen: Array[StringName] = []
	var why := ""

	# The one picked by being caught first is picked whatever they wished: being found first
	# IS the wish, and a server that wants wishes to win has the other three modes.
	if config.seeker_pick == HsConfig.Pick.FIRST_CAUGHT and want > 0 and keys.has(first_caught):
		chosen.append(first_caught)
		why = "%s was caught first" % String(first_caught)

	var rest: Array[StringName] = []

	# Nobody behind a loading cover is drawn to seek while there are others to draw: a seeker
	# that cannot see would be frozen out of the round. If too few are loaded, take them all.
	var ready: Array[StringName] = []

	for id in keys:
		if not chosen.has(id):
			rest.append(id)
			if not is_loading(id):
				ready.append(id)

	if ready.size() >= want - chosen.size():
		rest = ready

	var mode := GSTeamRotation.Mode.RANDOM if config.seeker_pick == HsConfig.Pick.FIRST_CAUGHT \
		else config.seeker_pick as GSTeamRotation.Mode

	if want - chosen.size() > 0:
		var picked: Dictionary = GSTeamRotation.pick(
			rest, want - chosen.size(), mode, seeker_history, _round_seed, wishes
		)

		for id: StringName in picked["picked"]:
			chosen.append(id)

		why = "%s%s" % [why + "; " if why != "" else "", str(picked["why"])]

	GSTeamRotation.note(seeker_history, keys, chosen, round_number)

	for id in keys:
		_set_side(id, SEEKERS if chosen.has(id) else HIDERS)

	if not keys.is_empty():
		GSLog.debug(CHANNEL, "seekers drawn", {"why": why})


## Who is caught this tick: by a touch, by being watched, or both, as the server is set.
## A touch is two capsules within tag_range with no wall between (the wall test stops a tag through a partition).
## Being watched is a meter that drains when nobody watches, so breaking line of sight is the answer.
## GSSimHideRound found [param id] caught by [param by], by sight or by touch.
func _on_caught_by(id: StringName, by: StringName, sight: bool) -> void:
	var _caught := catch(id, by, CAUGHT_SIGHT if sight else CAUGHT_TAG)


## [param id] is caught: by [param by] (a seeker, or empty for a fall), [param how] one of the
## CAUGHT_ constants. Server side; public so a suite and an admin can do it directly.
## A caught hider becomes a seeker where they stand, held still so they cannot pass the catch on.
func catch(id: StringName, by: StringName, how: StringName) -> bool:
	var hider: HsPlayer = players.get(id)

	if hider == null or team_of(id) != HIDERS or hider.caught or hider.watching or not hider.is_alive():
		return false

	if phase != Phase.SEEK:
		return false

	hider.caught = true
	hider.sight_meter = 0.0
	hider.watched_by = &""
	hider.marked = false

	if first_caught == &"":
		first_caught = id

	if authoritative and by != &"" and players.has(by):
		(players[by] as HsPlayer).points += config.catch_points

	if progress != null:
		progress.on_caught(id, by, how)

	if match_node != null:
		var _fed := match_node.report_kill(String(by), String(id), how, _tick)

	if taunts != null:
		taunts.forget(id)

	if config.caught_become_seekers:
		_set_side(id, SEEKERS)
		# A fall is put back at the start by the respawn that called this.
		if config.caught_seek_from == HsConfig.CAUGHT_SEEK_START and how != CAUGHT_FELL and map != null:
			var spot := map.spawn(_spawn_side(SEEKERS), players_on(SEEKERS).size() - 1)
			hider.place_at(spot[0], spot[1])
		_hold(hider, config.caught_freeze_seconds)
	else:
		_bench(hider)

	caught.emit(id, by, how)
	bots.on_caught(id)
	GSLog.debug(CHANNEL, "caught", {"id": String(id), "by": String(by), "how": String(how)})
	_check_round(true)
	return true


## Holds [param player] still for [param seconds] from now. 0 lets them go at once.
func _hold(player: HsPlayer, seconds: float) -> void:
	if seconds <= 0.0:
		player.held_until = -1.0
		var _let_go := player.controller.remove_modifier(HsController.HOLD)
		return

	player.held_until = _now() + seconds
	var _held := player.controller.add_modifier(HsController.HOLD)


## How far the use key reaches a toy: a ball at your feet, a switch at arm's length.
const TOY_REACH := 2.3


## The trampolines and bounce pads, for every player's movement on both ends
## ([member HsController.launcher]): `{velocity, index}` or empty.
func _launch(feet: Vector3, velocity: Vector3) -> Dictionary:
	if map == null or map.toys == null:
		return {}
	return map.toys.launch_for(feet, velocity)


## A turning roundabout under a person, for their movement on both ends
## ([member HsController.carrier]): `{offset, yaw, index}` or empty.
func _carry(feet: Vector3, delta: float, ground_id: int) -> Dictionary:
	if map == null or map.toys == null:
		return {}
	return map.toys.carry_for(feet, delta, ground_id)


## A person thrown by a toy: its count goes up, which every client hears. Server side.
func _on_bounced(index: int) -> void:
	if authoritative and map != null and map.toys != null:
		map.toys.launched(index)


## A use the server made, applied on a client.
func apply_door(index: int, open: bool, flip: bool, tick: int) -> void:
	if map != null and map.doors != null:
		map.doors.apply(index, open, flip, tick)


## The flashlight config, made on first use.
func flashlight_conf() -> GSFlashlightConfig:
	if flashlight_config == null:
		flashlight_config = HsFlashlight.make_config()
		flashlight_binder = HsFlashlight.make_binder(flashlight_config)
		GSLog.result(CHANNEL, "flashlight config", flashlight_binder.load_layers())
	return flashlight_config


## A new map sets everybody's light by the map (dark ones start lit). Server side.
# native-twin: GSSimHideRound.light_up
## Whether whoever's light the map now sets starts with it on: asked once for all of them.
func _on_lights_asked() -> bool:
	return HsFlashlight.starts_on(flashlight_conf(), str(map_doc.get("id", "")), map_doc)


## A living player switches their light, on any side. Refused where the map or the config disallows it. Server side.
func toggle_flashlight(id: StringName) -> bool:
	var player: HsPlayer = players.get(id)
	var cfg := flashlight_conf()

	if player == null or not player.is_alive() or player.watching \
			or not GSFlashlightRules.allowed_on(cfg, str(map_doc.get("id", ""))):
		return false

	player.flashlight = not player.flashlight
	return true


## A hider taunts, by choice. [param taunt_id] empty picks one. Server side.
func taunt(id: StringName, taunt_id: StringName = &"") -> bool:
	var player: HsPlayer = players.get(id)

	if player == null or not player.is_alive() or player.watching or team_of(id) != HIDERS:
		return false

	# Taunts start with the seek. A seeker cannot move yet, so a taunt during the hide is no
	# risk; and the seeker's client is told nothing about where the hiders are then, so it
	# would play the sound from wherever it last saw them, which is the wrong place.
	if phase != Phase.SEEK:
		refused.emit(id, "Taunts start when the seekers are let go.")
		return false

	var may := taunts.may_taunt(id, _now())

	if not may.ok:
		refused.emit(id, may.error.message)
		return false

	var played := taunts.taunt(id, _now(), taunt_id, false, _tick)

	if played.is_empty():
		return false

	player.points += int(played["points"])
	player.taunting_id = played["id"]

	if progress != null:
		progress.on_taunted(id, false)

	taunted.emit(id, played["id"], false)
	bots.on_taunted(id)
	return true


## Every hider standing still too long, made to taunt; and the meter on the way there.
func _on_taunt_due(id: StringName, now: float) -> void:
	var player: HsPlayer = players[id]
	var played := taunts.taunt(id, now, &"", true, _tick + int(player.entity_id % 997))
	if played.is_empty():
		return
	player.points += int(played["points"])
	player.taunting_id = played["id"]
	if progress != null:
		progress.on_taunted(id, true)
	taunted.emit(id, played["id"], true)
	bots.on_taunted(id)


## The last hiders given away: everybody still hidden is marked once few enough are left or
## little enough time is.
## Somebody below the map has fallen. A height test, not a trigger volume: something falling
## fast crosses a thin trigger between two ticks without ever being inside it.
func _watch_world() -> void:
	if map == null or map.doc.is_empty() or _round == null:
		return

	var fallen: Array[Variant] = _round.fallen(players, map.kill_height())

	for id: StringName in fallen:
		var player: HsPlayer = players[id]
		var fall := GSDamage.make(0, player.entity_id, player.health.max_health * 10.0, null)
		fall.tick = _tick
		fall.context = {"why": DIED_FELL}
		var _applied := combat.apply_damage(fall)


## A fall is not the end of anybody here. A hider who falls while the seekers are out is
## caught by it (and seeks, from the seekers' start); anybody else starts again where their side
## does.
func _respawn_the_fallen() -> void:
	if _to_respawn.is_empty():
		return

	var queue := _to_respawn.duplicate()
	_to_respawn.clear()

	for id: StringName in queue:
		var player: HsPlayer = players.get(id)

		if player == null:
			continue

		_heal(player)

		if phase == Phase.SEEK and team_of(id) == HIDERS:
			var _caught := catch(id, &"", CAUGHT_FELL)

		if player.watching:
			continue

		var spot := map.spawn(_spawn_side(team_of(id)), 0)
		player.place_at(spot[0], spot[1])

		if spectate != null:
			spectate.spawned(String(id))


func _on_player_died(player: HsPlayer, damage: GSDamage) -> void:
	var by := entities.key_for_id(damage.attacker)
	var why: StringName = damage.context.get("why", DIED_SLAIN)

	player.marked = false

	if not authoritative:
		player_died.emit(player.player_id, by, why)
		return

	# A fall is a respawn (and, for a hider while the seekers are out, a catch); see
	# [method _respawn_the_fallen]. Anything else — an administrator's slay — is out for the
	# round, which is what a slay means.
	if why == DIED_FELL:
		if not _to_respawn.has(player.player_id):
			_to_respawn.append(player.player_id)
	elif spectate != null:
		spectate.on_died(
			player.player_id, by, why == DIED_FELL,
			damage.point if damage.point != Vector3.ZERO else player.global_position,
			map.kill_height() + 8.0, _tick
		)

	if progress != null and why == DIED_FELL:
		progress.on_fell(player.player_id)

	# How the body falls, picked once, here, and carried on DEATH to every client.
	player.death = decide_death(player, damage)

	player_died.emit(player.player_id, by, why)
	GSLog.debug(CHANNEL, "player died", {"id": String(player.player_id), "by": String(by), "why": String(why)})
