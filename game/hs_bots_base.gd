extends RefCounted
## The constants and state of [HsBots] (its base layer, split off for size); never used on its own.

const HsPlayer := preload("hs_player.gd")

const CHANNEL := "hs.bots"

## Places surveyed: points across the walkable floor, and beside the props.
const SURVEY_POINTS := 260
const SURVEY_PROPS := 160
const WATCHERS := 80

## Annotator slices stepped each tick while it runs: fixed, so a seeded round starts the hide at
## the same tick wherever the frames fall.
const ANNOTATE_STEPS_PER_TICK := 6

const DROP_MAX := 2.0

## Metres between two links along one stretch of edge (the annotator's default is 2).
const LINK_SPACING := 6.0

## The seeker's sweep places beside the annotator's hiding spots: a few random points on the
## mesh so the open floor is looked at too, after the tour.
const SWEEP_POINTS := 120

## What a hider thinks of a spot beyond its exposure: how tucked in it is (the share of sixteen
## directions blocked within 2 m) is worth this much exposure, and cover from the seekers' start
## (crouched behind something from every one of them) this much more.
const ENCLOSED_BONUS := 0.30
const COVER_BONUS := 0.25

## Eye heights the quality measure's watchers stand at come from the player; this many of them.
const QUALITY_WATCHERS := 120

## How far ahead of a walking bot an open door's panel counts as in the way.
const DETOUR_LOOK := 1.6

## How fast a seeker searches, as a share of a run (1.7 m/s); chasing is a sprint. At a run the seekers
## searched a house in a minute. A map's own `seeker_pace` (0 to 1) wins, where its furniture and floors hide more. Tuned with STILL_LOW_SIGHT against `headless_bots` hider win rates.
const SEARCH_PACE := 0.28

var game: Node = null

var nav: GSBotNav = GSBotNav.new()

## `[{at, exposure, ...}]`, the annotator's hiding spots for the map built (the random survey
## when the map has no annotations), or empty.
var spots: Array[Dictionary] = []

## A few random places beside [member spots] that the seekers' sweep looks at too.
var sweep: Array[Dictionary] = []

## The map's annotations ([GSNpcAiNavAnnotator]): links, spots, chokepoints. Null until made.
var annotations: GSNpcAiNavAnnotations = null

## How long the annotation took (or was loaded), milliseconds, and whether it came from the cache.
var annotate_ms: float = 0.0
var annotate_cached: bool = false

## Drop and jump-up links handed to the mesh.
var links_used: int = 0
var _islands_joined := false

var _annotator: GSNpcAiNavAnnotator = null
var _cached: GSNpcAiNavAnnotations = null
var _job: GSJob = null
var _job_done: bool = false
var _job_steps: int = 0

## Where each jump-up link starts: a bot near one with its next corner above it hops.
var _jump_feet: PackedVector3Array = PackedVector3Array()

## Hiders' pool for this round, from [method _build_hider_pool]; cleared by [method reset].
var _pool: Array[Dictionary] = []
var _pool_threats: PackedVector3Array = PackedVector3Array()
var _watch_eyes: PackedVector3Array = PackedVector3Array()

## Which map the survey is of, and which the mesh was baked for.
var _surveyed: String = ""
var _baked: String = ""
## The agent radius the mesh was baked with; narrowed to one cell when a doorway closes the spawns off from each other.
var _nav_radius := HsPlayer.BODY_RADIUS
var _narrowing := false
var _survey_at: int = 0

## The stand-ins' mind, gs-sim's GSSimHideBrain: who sees whom, where everybody goes and what they press; null without it.
var _brain: Object = null
## Whether the brain has this round's places, and which survey, mesh and mode they were of.
var _placed := false
var _placed_survey: String = ""
var _placed_bake: String = ""
var _placed_legacy := false
## player id -> the stream an overridden goal draws from.
var _own_streams: Dictionary[Variant, Variant] = {}

## player id -> the bot's own state (mode, why, path, goal, spot...), a copy to read made anew each time.
var _state: Dictionary[Variant, Variant]:
	get:
		return _brain.states() if _brain != null else {}

## gs-sim's GSSimHideTick: the sounds of the last second, who hears them, the doorways and the end of the bots' tick; null without it.
var _ears: Object = _make_ears()
## Doors stand-ins have shut behind them this round, for the suite.
var doors_shut: int:
	get:
		return int(_tally("doors_shut", 0))

## The longest any stand-in has spent this round walking and still within 1.5 m
## of one spot beside an open door's panel (seconds), who, and where: `headless_bots` holds it
## down, which covers every door the rounds walk through.
var longest_stuck: float:
	get:
		return float(_tally("longest_stuck", 0.0))
var longest_stuck_at: Vector3:
	get:
		return _tally("longest_stuck_at", Vector3.ZERO)
var longest_stuck_who: StringName:
	get:
		return StringName(_tally("longest_stuck_who", &""))
var _door_rid_list: Array[RID] = []
var _door_rid_doors: Object = null

## How long the last survey took, milliseconds.
var survey_ms: float = 0.0

## The stand-ins as Christian's review saw them (hiders stood where they spawned, the seeker walked
## a straight line), kept so `headless_bots` can arm its checks: each must fail with this on, or it
## measures nothing. Never set by the game itself.
var legacy: bool = false


## One of the brain's running measures of the round, or [param none] without it.
# native-twin: GSSimHideBrain.tally
func _tally(key: String, none: Variant) -> Variant:
	return _brain.tally().get(key, none) if _brain != null else none


## The native half of the bots' ears, or null without the library.
static func _make_ears() -> Object:
	var ears: Object = GSNativeHooks.make(&"GSSimHideTick", "the stand-ins stand still")
	if ears != null:
		ears.set_eyes(HsPlayer.EYE_HEIGHT, HsPlayer.BODY_CROUCH - 0.15)
	return ears
