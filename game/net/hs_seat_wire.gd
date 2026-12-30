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

## The one wire every behaviour shares, or null without the library.
static var seat: Object = _make_wire()

## The bridge's tick on both ends and a predicted player's step, all in gs-sim, or null without the library.
static var net: Object = _make_net()

## A player's input and tick, one object for every behaviour, or null without the library.
static var player_work: RefCounted = _make_work()


static func _make_wire() -> Object:
	if not GSSim.has(&"seat_wire"):
		return null

	var made: Object = ClassDB.instantiate(&"GSSimSeatWire")
	made.setup(PULLS, SERVER_PULLS, ADOPTS, COMMANDS, false)

	return made


static func _make_net() -> Object:
	var made: Object = GSNativeHooks.make(&"GSSimHideSeekNet", "no match ticks: nobody moves and no input is sent or read")

	if made != null:
		made.setup(seat, _make_kit(), GSGameToyNet)

	return made


## The scripts [member net] makes its commands and messages of.
static func _make_kit() -> Array[Variant]:
	return [
		func() -> GSNetInput: return HsNetCommand.new(),
		GSNetInput, GSNetWriter, GSNetReader, GSResult,
	]


static func _make_work() -> RefCounted:
	if net == null:
		return null

	var made: RefCounted = GSNativeHooks.make(&"GSSimNetPlayerWork", "players take no input and do not tick")

	if made != null:
		made.input_by(net, &"apply_input", false)
		made.step_by(net, &"simulate", GSFpsNetSync)

	return made


## One player, on registration or after a tick.
# native-twin: GSSimSeatWire.pull
static func pull(behaviour: GSNetBehaviour) -> void:
	if seat != null:
		seat.pull(behaviour, GSFpsNetSync.timer_scale)


## A snapshot, onto the player it is about. A predicted player's node is not moved.
# native-twin: GSSimSeatWire.applied
static func applied(behaviour: GSNetBehaviour, tick: int) -> void:
	if seat != null:
		seat.applied(behaviour, tick, GSFpsNetSync.timer_scale, false)


## A frame between snapshots, onto a remote player.
# native-twin: GSSimSeatWire.interpolated
static func interpolated(behaviour: GSNetBehaviour) -> void:
	if seat != null:
		seat.interpolated(behaviour, GSFpsNetSync.timer_scale)
