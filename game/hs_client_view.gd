extends "hs_client_build.gd"

## The client's view: spectating, the free camera and the per-frame presentation of every body.


func _watched_through_eyes() -> HsPlayer:
	if not is_spectating():
		return null

	var mode := game.spectate.mode_of(player.player_id)

	if mode != GSSpectatorView.Mode.FIRST_PERSON and mode != GSSpectatorView.Mode.FREEZE_CAM:
		return null

	return game.players.get(StringName(game.spectate.watching(player.player_id)))


## The spectator's camera while out, in gs-sim's `GSSimClientFrame`; whether it took the camera.
func _drive_spectator_camera() -> bool:
	return _client_frame != null and _client_frame.call(&"spectator_camera", self, HsBindings.ROAM)  # perf-lint: allow dynamic_call the library is optional


## The free-roam key: into a free camera while out, and back onto a player from it. On a
## connected client the server decides (it owns the mode, and says no with a notice when
## `mp_freeroam 0` or `mp_forcecamera` forbids it); offline the local world is the server.
func toggle_roam() -> void:
	if not is_spectating():
		return

	_free_cam = null
	_roam_look = Vector2.ZERO

	if bridge != null:
		bridge.ask_roam()
		return

	var res := game.spectate.toggle_roam(player.player_id)

	if not res.ok and chat != null:
		chat.notice(res.error.message)


func is_roaming() -> bool:
	return game != null and game.spectate != null and player != null \
		and game.spectate.is_roaming(player.player_id)


func spectate_step(direction: int) -> void:
	if audio != null:
		var _heard := audio.click()

	if bridge != null:
		bridge.ask_spectate(direction)
		return

	if game == null or game.spectate == null or player == null:
		return

	var moved := game.spectate.step(player.player_id, direction)

	if not moved.ok and chat != null:
		chat.notice(moved.error.message)


## gs-sim's GSSimHideDraw: where everybody is drawn, their figures and their beacons, in one call a frame.
static var _draw: Object = GSNativeHooks.make(&"GSSimHideDraw", "nobody is drawn")

## The figures of player classes that draw themselves ([method HsPlayer.present_body] overridden).
static var _figures := GSHumanoidFigureBatch.new()

## Nobody's colour, then each side's ([method HsGame.side_colour]).
static var _colours := PackedColorArray([Color(0.7, 0.7, 0.7)] + HsGame.TEAM_COLOURS)


## Everything a frame draws that a tick does not: the netcode's interpolation, every player in
## their side's colour, then every beacon. Returns how many are shown. Static so the net suite
## drives this and not a copy. [param first_person] hides [param own]'s body.
static func present_frame(
	p_net: GSNetManager,
	p_game: HsGame,
	own: HsPlayer,
	first_person: bool,
	delta: float,
	alpha: float = -1.0,
	watched: HsPlayer = null
) -> int:
	var networked := p_net != null and p_net.is_running()

	if networked:
		p_net.interpolate_frame(alpha)

	# Own player is drawn at the clock's render alpha, not the engine's fraction: the clock
	# stretches its ticks while settling on the server, so the eye would stall then jump.
	# Looked up by name so an older shell draws as before; null offline.
	if own != null and own.controller != null:
		own.controller.set(&"render_clock", p_net.clock if networked else null)

	if p_game == null or _draw == null:
		return 0

	var period := p_game.config.beacon_period if p_game.config != null else 2.0
	var drawn: Array = _draw.call(
		&"present", p_game, p_game.players, own, watched, _figures, _colours, first_person, networked, delta, period
	)

	GSHumanoidFigureBatch.animate_all(drawn[1], drawn[2], drawn[3])
	var _posed := _figures.flush()
	return drawn[0]


## The sound manager the flashlight clicks play through, or null before audio is up.
func _flash_audio_ref() -> GSNodeRef:
	if audio == null or audio.manager == null or not audio.manager.is_inside_tree():
		return null
	return GSNodeRef.of_path(audio.manager.get_path())


## The light on the eye follows the server's state (but not for 0.4 s after our own switch, which is shown at once); everybody else's beam, and ours when the camera is not our eye, comes from the crowd.
func _present_flashlights() -> void:
	if flash == null or not is_instance_valid(flash) or flash_crowd == null:
		_make_flashlights()

	var own_eye := not third_person and not is_spectating()
	if _eye_light != null:
		var _allowed: bool = _eye_light.step(flash, flash_crowd, player, game.players, camera, own_eye, str(game.map_doc.get("id", "")), _flash_msec)
	_beams.call(&"place", game.players, player if own_eye else null, true,
		Vector2(HsPlayer.EYE_HEIGHT, HsPlayer.BODY_CROUCH - 0.15), 0.0, flash_crowd)


## The light on the eye and the crowd that draws everybody else's, whichever is missing.
func _make_flashlights() -> void:
	if flash == null or not is_instance_valid(flash):
		flash = GSFlashlight.new()
		flash.name = "Flashlight"
		flash.config = game.flashlight_conf()
		flash.handle_input = false
		flash.authoritative = false
		flash.audio = _flash_audio_ref()
		flash.switch_requested.connect(_on_flash_switch)
		camera.add_child(flash)
	if flash_crowd == null:
		flash_crowd = GSFlashlightCrowd.new()
		flash_crowd.name = "Flashlights"
		flash_crowd.config = game.flashlight_conf()
		flash_crowd.audio = _flash_audio_ref()
		add_child(flash_crowd)


## Our own switch: shown at once, asked of the server (or done here, offline).
func _on_flash_switch(_want: bool) -> void:
	_flash_msec = Time.get_ticks_msec()
	if bridge != null:
		bridge.ask_flashlight()
	elif game != null and player != null:
		var _switched := game.toggle_flashlight(player.player_id)
