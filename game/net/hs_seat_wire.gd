extends RefCounted
## The replicated half of every seated player, through gs-sim's [code]GSSimSeatWire[/code]: everybody in one call a
## tick, one player per snapshot. Movement is its own; the tables here are this game's:
## `[target, op, source, a, b]`.

## What the world left a player as, onto the behaviour.
const PULLS: Array[Array] = [
	["net_health", "copy", "health.health"],
	["net_max_health", "copy", "health.max_health"],
	["net_points", "clamp", "points", 0, 65535],
	["net_watching", "copy", "watching"],
	["net_taunt_meter", "copy", "taunt_meter"],
	["net_sight_meter", "copy", "sight_meter"],
	["net_caught", "copy", "caught"],
	["net_held", "ask", "controller.has_modifier", "hs_hold"],
	["net_blind", "copy", "blinded"],
	["net_beacon", "any", "beacon", "marked"],
	["net_marked", "and_not", "marked", "beacon"],
	["net_flashlight", "copy", "flashlight"],
]

## The server's alone: a client's own count of these ticks on replays, so copying it made the prediction disagree with every snapshot.
const SERVER_PULLS: Array[Array] = [
	["net_ping", "clamp", "ping_ms", 0, 1023],
	["net_warp", "mask", "warps", 15],
]

## A snapshot onto a mirrored player: what the server decided about it.
const ADOPTS: Array[Array] = [
	["health.max_health", "least", "net_max_health", 1.0],
	["health.health", "copy", "net_health"],
	["health.alive", "above", "net_health", 0.0],
	["points", "copy", "net_points"],
	["ping_ms", "copy", "net_ping"],
	["watching", "copy", "net_watching"],
	["taunt_meter", "copy", "net_taunt_meter"],
	["sight_meter", "copy", "net_sight_meter"],
	["caught", "copy", "net_caught"],
	["held_until", "pick", "net_held", 1.0, -1.0],
	["blinded", "copy", "net_blind"],
	["beacon", "and_not", "net_beacon", "net_marked"],
	["marked", "copy", "net_marked"],
	["flashlight", "copy", "net_flashlight"],
]

## What a peer asked for besides its movement.
const COMMANDS: Array[Array] = [
	["wants_use", "bits", "last_move.buttons", 32],
]

const HsNetCommand := preload("hs_net_command.gd")

static var _wire: Object = null
static var _net: Object = null


## The one wire every behaviour shares, or null without the library.
static func wire() -> Object:
	if _wire == null and GSSim.has(&"seat_wire"):
		_wire = ClassDB.instantiate(&"GSSimSeatWire")
		_wire.call(&"setup", PULLS, SERVER_PULLS, ADOPTS, COMMANDS, false)  # perf-lint: allow dynamic_call the library is optional

	return _wire


## The bridge's tick on both ends and a predicted player's step, all in gs-sim, or null without the library.
static func match_net() -> Object:
	if _net == null:
		_net = GSNativeHooks.make(&"GSSimHideSeekNet", "no match ticks: nobody moves and no input is sent or read")

		if _net != null:
			var kit := [
				func() -> GSNetInput: return HsNetCommand.new(),
				GSNetInput, GSNetWriter, GSNetReader, GSResult,
			]
			_net.call(&"setup", wire(), kit, GSGameToyNet)  # perf-lint: allow dynamic_call the library is optional

	return _net


static var _work: RefCounted = null


## A player's input and tick, one object for every behaviour, or null without the library.
static func work() -> RefCounted:
	var native := match_net()

	if _work == null and native != null:
		_work = GSNativeHooks.make(&"GSSimNetPlayerWork", "players take no input and do not tick")

		if _work != null:
			_work.input_by(native, &"apply_input", false)
			_work.step_by(native, &"simulate", GSFpsNetSync)

	return _work


## One player, on registration or after a tick.
static func pull(behaviour: GSNetBehaviour) -> void:
	var native := wire()

	if native != null:
		native.call(&"pull", behaviour, GSFpsNetSync.timer_scale)  # perf-lint: allow dynamic_call the library is optional


## A snapshot, onto the player it is about. A predicted player's node is not moved.
static func applied(behaviour: GSNetBehaviour, tick: int) -> void:
	var native := wire()

	if native != null:
		native.call(&"applied", behaviour, tick, GSFpsNetSync.timer_scale, false)  # perf-lint: allow dynamic_call the library is optional


## A frame between snapshots, onto a remote player.
static func interpolated(behaviour: GSNetBehaviour) -> void:
	var native := wire()

	if native != null:
		native.call(&"interpolated", behaviour, GSFpsNetSync.timer_scale)  # perf-lint: allow dynamic_call the library is optional
