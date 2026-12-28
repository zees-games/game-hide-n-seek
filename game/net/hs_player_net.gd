extends GSNetBehaviour

const HsNetCommand := preload("hs_net_command.gd")
const HsPlayer := preload("../hs_player.gd")
const HsSeatWire := preload("hs_seat_wire.gd")

## Hooks whose work moved into gs-sim: declaring one no longer changes anything, so it is said once.
const MOVED: Array[StringName] = [&"_adopt", &"_forget_the_path"]

## What a networked player replicates: the movement state, their health, and the numbers a hider needs about itself.
## The movement half is [GSFpsNetSync.state_specs], gs-player-controller's own table (type names are STRINGS so the addon can describe a layout without naming gs-net). The game fields are the server's decisions about a player, which a client must not work out for itself.
## Which side somebody is on is not here: it changes once a round, and arrives reliably in a JOIN and a TEAM. A per-tick property for what changes per tick, an event for what changes on a decision.

var player: HsPlayer = null
var bridge: Node = null

var net_position: Vector3 = Vector3.ZERO
var net_velocity: Vector3 = Vector3.ZERO
var net_yaw: float = 0.0
var net_pitch: float = 0.0
var net_crouch: float = 0.0
var net_flags: int = 0
var net_modifiers: int = 0

## The jump timers (coyote, jump buffer, cooldown), owner only, for the owner's rewind. Opt-in on gs-player-controller API 10; see its docs/networking.md.
var net_timers: int = 0

## Hit points, and the one field with a hard cap on the wire.
## Sent against 0..1000 rather than the player's own maximum: raising `player_health` mid-round would otherwise change what every number already sent MEANT.
var net_health: float = 100.0

## What full health is, for the HUD.
var net_max_health: float = 100.0

## Points this match and the server's ping for the player, for everybody's Tab board.
var net_points: int = 0
var net_ping: int = 0

## How full a hider's forced-taunt meter is, 0..1. Owner only: a seeker who could read it
## would know who is about to make a noise.
var net_taunt_meter: float = 0.0

## How full a hider's "being watched" meter is, 0..1, under the sight rule. Owner only, for
## the same reason: a seeker told it would know which way to look.
var net_sight_meter: float = 0.0

## Caught this round, having started it hiding. Everybody's, for the board.
var net_caught: bool = false

## Held still: a seeker blindfolded, or a hider just caught. Owner only, for the HUD; the hold
## itself is a modifier in the movement state.
var net_held: bool = false

## Sitting this round out, having joined after it started.
var net_watching: bool = false


## `HsPlayer.blinded`. Owner only: see [method _register_net_vars].
var net_blind: bool = false

## `HsPlayer.beacon`, or the rule's mark on the last props. Everybody's.
var net_beacon: bool = false

## Which of the two the beacon is: true for the rule's mark, false for an admin's.
var net_marked: bool = false

## `HsPlayer.flashlight`. Everybody's: the beam is drawn for the others.
var net_flashlight: bool = false

## `HsPlayer.warps`, four bits of it: how many times the server has put this player
## somewhere rather than moved them there. See [method _forget_the_path].
var net_warp: int = 0

## The last [member net_warp] this mirror acted on.
var _seen_warp: int = -1

## Retained, not cleared: a player whose packet was lost keeps moving in a straight line
## rather than stopping dead. The controller says the same of its own command.
var last_move: GSFpsCommand = GSFpsCommand.new()

## The view the last command named ([HsNetCommand.view_lag_q], `view_back`, `view_span`) and the tick it was for: what the hull rewind moves the other players' hulls by. Retained across a lost packet like the movement; -1 is no view.
var last_view_q: int = -1
var last_view_back: int = -1
var last_view_span: int = 0
var last_view_tick: int = -1

var last_state_tick: int = -1


func _register_net_vars() -> void:
	GSNativeHooks.moved(self, GSNativeHooks.stock(self, "hs_player_net.gd"), MOVED, "player snapshots", "pull, _net_state_applied or _net_interpolated")

	for spec in GSFpsNetSync.state_specs():
		var declaration := replicate(spec["property"], GSNetVar.Type[spec["type"]])

		if int(spec["bits"]) > 0:
			declaration.bits(int(spec["bits"]))

		if bool(spec["interpolated"]):
			declaration.interpolated()

		if spec["property"] == &"net_crouch":
			declaration.range_of(0.0, 1.0)

	# Owner-only jump timers, appended after the movement specs (declaration order is wire order).
	# Guarded: a shell without API 10 has no GSFpsNetSync.rewind_specs().
	if GSAddonApi.build_level("gs_player_controller") >= 10:
		for spec in GSFpsNetSync.rewind_specs():
			var _timers := replicate(spec["property"], GSNetVar.Type[spec["type"]]).bits(int(spec["bits"])).to_owner_only()

	# Only the server (HsGame, HsServices) writes these, never the owner's prediction: server-driven, so a bump is not a misprediction.
	replicate(&"net_health", GSNetVar.Type.FLOAT_RANGE).range_of(0.0, 1000.0).bits(12).server_driven()
	replicate(&"net_max_health", GSNetVar.Type.FLOAT_RANGE).range_of(0.0, 1000.0).bits(14).server_driven()
	replicate(&"net_points", GSNetVar.Type.UINT).bits(16).server_driven()
	replicate(&"net_ping", GSNetVar.Type.UINT).bits(10).server_driven()
	replicate(&"net_watching", GSNetVar.Type.BOOL).server_driven()
	var _meter := replicate(&"net_taunt_meter", GSNetVar.Type.FLOAT_RANGE).range_of(0.0, 1.0).bits(7).to_owner_only().server_driven()
	var _seen := replicate(&"net_sight_meter", GSNetVar.Type.FLOAT_RANGE).range_of(0.0, 1.0).bits(7).to_owner_only().server_driven()
	var _held := replicate(&"net_held", GSNetVar.Type.BOOL).to_owner_only().server_driven()
	replicate(&"net_caught", GSNetVar.Type.BOOL).server_driven()

	# Per-player state rather than an event, so both survive what an event does not: a client joining after the admin typed `beacon`, a lost snapshot, a field re-laid at the top of a round are baselines the next snapshot corrects.
	# The blind goes to its owner alone, since an opponent receiving it would know the moment somebody could not see.
	# No relevance change for a beacon, unlike game-fatal-contact: every player here is already always relevant (`HsNetBridge`), and setting `always_relevant` back to false would drop the player from every snapshot.
	var _blind := replicate(&"net_blind", GSNetVar.Type.BOOL).to_owner_only().server_driven()
	replicate(&"net_beacon", GSNetVar.Type.BOOL).server_driven()
	replicate(&"net_marked", GSNetVar.Type.BOOL).server_driven()
	replicate(&"net_flashlight", GSNetVar.Type.BOOL).server_driven()
	replicate(&"net_warp", GSNetVar.Type.UINT).bits(4).server_driven()


func _net_apply_input(input: GSNetInput, _tick: int) -> void:
	var command := input as HsNetCommand

	if command != null:
		last_move = command.move
		last_view_q = command.view_lag_q
		last_view_back = command.view_back
		last_view_span = command.view_span
		last_view_tick = command.tick


## On the authority the whole game ticks as one, so the first behaviour through drives the world and the rest find it done. A predicting client simulates its one predicted player, which is all a client may compute.
func _net_simulate(tick: int, delta: float) -> void:
	if player == null:
		return

	if identity != null and identity.is_authoritative:
		if bridge != null:
			bridge.ensure_game_ticked(tick)
	else:
		# The prediction: the controller's own tick, with the same hold modifier the server
		# applies, which travels in the movement state.
		player.controller.apply_command(last_move.duplicate_command())
		bridge.game.step_against_view(player.player_id, tick, player.controller.simulate_tick.bind(tick, delta))

	pull()


## What the simulation left this player as, onto the wire's columns, all in gs-sim. Ping, warps and whatever else only the server
## decides stay as the snapshot said on a predicting client: its own copy differs (a predicted pad, a replay), and copying it
## made the prediction disagree with every snapshot, a replay storm.
func pull() -> void:
	if player != null:
		HsSeatWire.pull(self)


## The server's answer, adopted wholesale. On the owner it is the rewind half of reconciliation and the predictor replays
## every unacknowledged command on top. A predicted entity's node is not moved: the predictor reads the node as what the
## client is showing. A teleport is a warp the interpolator must forget.
func _net_state_applied(tick: int) -> void:
	if player != null:
		HsSeatWire.applied(self, tick)


## Every frame on a remote player. Without this the interpolator's work sits in a property nothing reads.
func _net_interpolated(_tick: int) -> void:
	if player != null:
		HsSeatWire.interpolated(self)
