extends GSNetInterest

const HsGame := preload("../hs_game.gd")

## Who a client is told about: everybody, except that a seeker is told nothing about the hiders while they hide.
## The blindfold made true on the wire: a client never told where somebody is cannot draw them, whatever it does to its renderer. During the hide a seeker's snapshots carry no hider and no toy (a ball rolling from a hider's path is the hider); their mirrors stand where the round put them.
## Evaluated every snapshot, nothing lingers: the default caches for a quarter second and keeps sending a departed entity, which would be a second of where everybody ran. Two dozen players is not worth caching.

## The world whose phase and sides this reads. Set by the bridge.
var game: HsGame = null

var _native: RefCounted = GSNativeHooks.make(&"GSSimHideInterest", "no client is told about anybody")


func _init() -> void:
	strategy_name = "hideseek"
	evaluation_interval_sec = 0.0


## One peer's whole list in one call to gs-sim.
@warning_ignore("native_method_override")
# hot-script: hook the native tick asks it only where a game overrides it. Per-tick work here: WRITE IT IN RUST.
func _evaluate_into(out: Variant, observer: Object, all: Variant, _context: Dictionary) -> void:
	if _native != null:
		_native.fill(out, observer, all, game)
