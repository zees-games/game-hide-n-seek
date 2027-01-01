extends GSFpsController

## The first-person controller, with the one modifier this game adds: somebody held still (a seeker while the hiders hide, a hider just caught).
## A modifier, not a check in the loop: it travels in the snapshot and a predicting client applies it on the same ticks as the server, where a rule applied around the controller would be skipped by every replayed tick. Registered in [method _register_extensions] in the same order everywhere, because the id travels.

## Held still and unable to jump or crouch.
const HOLD := &"hs_hold"


func _register_extensions() -> void:
	var held := GSFpsModifier.make(HOLD)
	held.deny_move = true
	held.deny_jump = true
	held.deny_crouch = true
	held.max_speed_scale = 0.0
	var _id := motor.register_modifier(held)


## A person thrown by a toy (a trampoline, a bounce pad): which one, by its index in the map's
## toy box. Not during a replay, which is a tick already heard.
signal bounced(index: int)

## `func(feet: Vector3, velocity: Vector3) -> Dictionary`: the velocity a toy under the feet
## throws this person at, `{velocity, index}`, or empty. The game's ([method HsGame._launch]).
var launcher: Callable = Callable()


## For gs-player-controller's roster walk (its API 79). A walked tick may only call [method _on_pre_simulate] when it leaves
## the state alone, so HsPlayer asks [method is_thrown] first and a tick with a throw is an ordinary one.
const WALK_HOOKS := true

## The tick [method is_thrown] found no toy to throw this person on, so [method _on_pre_simulate] need not look again.
var _unthrown_tick: int = -1


## Whether a toy throws this person on [param tick], asked before it: the state must not change in between.
## gs-sim answers this and the two hooks below itself (`walk_hooks.rs`) and calls them only on a class that overrides them;
## a parent call from such a class lands here.
# hot-script: hook the native tick asks it only where a game overrides it. Per-tick work here: WRITE IT IN RUST.
func is_thrown(tick: int) -> bool:
	return GSSimToyWalk.is_thrown(self, tick)


## The trampolines and pads, before the move: a pure function of where the toys stand, on every end that simulates this
## person, so a predicting client is thrown on the very tick the server throws it.
func _on_pre_simulate(tick: int, _delta: float) -> void:
	GSSimToyWalk.before(self, tick)


## `func(feet: Vector3, delta: float, ground_id: int) -> Dictionary`: how far a turning roundabout under the feet carries
## this person this tick, `{offset, yaw, index}`, or empty. The game's ([method HsGame._carry], gs-props' `carry_for`).
var carrier: Callable = Callable()


## A roundabout's rider goes round with it, after the move, on every end that simulates this person: a rotation about the
## hub. A client uses the spin it measures from the poses shown. The view is not turned: a command's yaw is the player's.
func _on_post_simulate(_tick: int, delta: float) -> void:
	GSSimToyWalk.after(self, delta)
