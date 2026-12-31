extends GSNetBehaviour

const HsPlayer := preload("../hs_player.gd")
const HsSeatWire := preload("hs_seat_wire.gd")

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


## Both halves of a tick, a peer's command and the step, in gs-sim. The server and the predictor call it directly; the two
## methods below are for a script that calls or extends them.
var _work: RefCounted = HsSeatWire.player_work
