extends "hs_client_build.gd"


## gs-sim's GSSimHideDraw: where everybody is drawn, their figures and their beacons, in one call a frame.
static var _draw: Object = GSNativeHooks.make(&"GSSimHideDraw", "nobody is drawn")

## The figures of player classes that draw themselves ([method HsPlayer.present_body] overridden).
static var _figures := GSHumanoidFigureBatch.new()

## Nobody's colour, then each side's ([method HsGame.side_colour]).
static var _colours := PackedColorArray([Color(0.7, 0.7, 0.7)] + HsGame.TEAM_COLOURS)


## The sound manager the flashlight clicks play through, or null before audio is up.
func _flash_audio_ref() -> GSNodeRef:
	if audio == null or audio.manager == null or not audio.manager.is_inside_tree():
		return null
	return GSNodeRef.of_path(audio.manager.get_path())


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
