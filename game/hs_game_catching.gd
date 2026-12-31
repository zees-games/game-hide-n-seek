extends "hs_game_state.gd"
## Who touches and who watches a hider, for [HsGame] (a middle layer, split off for size); never used on its own.

## Who touches or watches whom is asked of gs-sim once a tick over everybody (GSSimHideRound.catching); without the
## library nobody is caught by touch or by sight.

## Gathers a tick's rows of the players: who can be caught by whom, who walks into the toys.
var _player_rows: Object = GSNativeHooks.make(&"GSSimPlayerRows", "nobody is caught by touch or by sight, and nobody pushes a toy")
var _catch_table: Object = null
var _catch_walls: Object = null
var _catch_solid: Object = null
## This tick's answers, for the overrides that ask the base.
var _judged_hiders: Array[HsPlayer] = []
var _judged_hunting: Array[HsPlayer] = []
var _judged_now := PackedInt32Array()


## The seeker of [param hunting] touching [param hider], or null. A hook: with an override each hider is asked here, else
## the library's answer for the whole tick stands and this is never reached.
# native-twin: GSSimHideRound.judged
func _toucher(hider: HsPlayer, hunting: Array[HsPlayer]) -> HsPlayer:
	return _round.judged(hunting, _judged_now, _judged_hiders, hider, false)


## The seeker of [param hunting] watching [param hider], or null. A hook, as [method _toucher] is.
# native-twin: GSSimHideRound.judged
func _watcher(hider: HsPlayer, hunting: Array[HsPlayer]) -> HsPlayer:
	return _round.judged(hunting, _judged_now, _judged_hiders, hider, true)
