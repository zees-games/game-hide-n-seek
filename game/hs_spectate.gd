extends GSSpectatorHost

const HsPlayer := preload("hs_player.gd")

## Where somebody who is out looks, and what the server lets them see: gs-spectate's host with this game's roster and rules. A client runs a MIRROR told each view change in a `SPECTATE` event.
## No delay: every player is always relevant here, so every client already receives every live position and a delayed camera would hide nothing.
## No `class_name`; reached by preload from [HsGame], which it does not preload back.

## How far above the floor a faller's death camera hangs, looking straight down the drop.
## A fall is recorded at the kill height, where nothing is worth seeing, so the camera goes back up over the point they left the field.
const DROP_CAM_RISE := 6.0

## player id -> HsPlayer. The world's own dictionary, shared rather than copied.
var players: Dictionary = {}

## player id -> team id. Also the world's own.
var sides: Dictionary = {}


func _init() -> void:
	death_cam_seconds = 1.5
	freeze_cam_seconds = 1.5
	chase_distance = 4.6
	chase_height = 1.2
	history_seconds = 0.0
	prefer_own_side = true
	name_fn = _name_of
	guard_roam = true


func _channel() -> String:
	return "hs.spectate"


## Dead players stay dead until the next round, so a cycle that included them would be a list of bodies at the kill height.
func _tune_rules(r: GSSpectatorRules) -> GSSpectatorRules:
	r.cycle_includes_dead = false
	r.delay_ticks = 0
	return r
