extends GSGameAudio

const HsAmbience := preload("hs_ambience.gd")
const HsPaths := preload("hs_paths.gd")

## What this game makes a noise about, and the noise, on the client. Never on a server, and never deciding anything.
## In a hiding game the sounds ARE the game: a taunt is heard where the hider is, a catch has its own noise, and the seekers' release is a horn every hider hears.
## [method sound_catalogue] names the ids and paths under `audio/` and [method sound_recipes] the synthesised stand-in for each until an `.ogg` is dropped in ([GSAudioSinkGodot] consults the file first). Taunts are CC0 files in `taunts/`, played from a pooled voice on the hider. The scaffolding is gs-audio's [GSGameAudio].

const CHANNEL := "hs.audio"

static var SOUND_DIR := HsPaths.rebase("res://audio")

var _taunts: Dictionary[String, AudioStream] = {}

## A round begins and the hiders scatter.
const HIDE := &"hide"
## The seekers are let go.
const SEEK := &"seek"
## The last seconds of hiding.
const COUNTDOWN := &"countdown"
## A hider caught, somewhere. Positional.
const CAUGHT := &"caught"
## You, caught. Flat.
const YOU_ARE_CAUGHT := &"you_are_caught"
const ROUND_WON := &"round_won"
const ROUND_LOST := &"round_lost"
const UI_CLICK := &"ui_click"
const UI_DENY := &"ui_deny"


static func ids() -> Array[StringName]:
	var out: Array[StringName] = [
		HIDE, SEEK, COUNTDOWN, CAUGHT, YOU_ARE_CAUGHT, ROUND_WON, ROUND_LOST, UI_CLICK, UI_DENY,
	]
	# A typed array plus a typed array is an untyped one: appended, not added.
	out.append_array(GSAudioStock.ids())
	return out


static func sound_catalogue() -> GSAudioCatalogue:
	var c := GSAudioCatalogue.new()

	# Footsteps and ambience beds, the family's stock.
	GSAudioStock.add_to(c)

	c.add(_flat(HIDE, &"UI", 1, 85))
	c.add(_flat(SEEK, &"UI", 1, 90))
	var beep := _flat(COUNTDOWN, &"UI", 1, 70)
	beep.cooldown_ms = 400
	c.add(beep)
	c.add(_placed(CAUGHT, 60.0, 10.0, 3, 70, 0.95, 1.05))
	c.add(_flat(YOU_ARE_CAUGHT, &"SFX", 1, 100))
	c.add(_flat(ROUND_WON, &"UI", 1, 80))
	c.add(_flat(ROUND_LOST, &"UI", 1, 80))

	var click := _flat(UI_CLICK, &"UI", 2, 60)
	click.cooldown_ms = 60
	c.add(click)
	var deny := _flat(UI_DENY, &"UI", 1, 60)
	deny.cooldown_ms = 250
	c.add(deny)

	# The map's toys: gs-props' stock toy sounds (Kenney, CC0, and a horn made for it), shipped
	# in the addon, each carrying as far as its row says.
	var _toys := GSGameAudio.add_rows(c, GSPropBodySounds.rows(), 0.0, 6.0, 4, 40)
	# A body landing: gs-player-char's stock death sounds (Kenney, CC0), shipped in the addon.
	var _falls := GSGameAudio.add_rows(c, GSPlayerDeathSounds.rows(), 45.0, 8.0, 3, 50)
	return c


static func sound_recipes() -> Dictionary:
	return {
		HIDE: GSAudioSynth.Voice.SPAWN,
		SEEK: GSAudioSynth.Voice.SHOT_HEAVY,
		COUNTDOWN: GSAudioSynth.Voice.BLIP,
		CAUGHT: GSAudioSynth.Voice.HURT,
		YOU_ARE_CAUGHT: GSAudioSynth.Voice.DIE,
		ROUND_WON: GSAudioSynth.Voice.PICKUP,
		ROUND_LOST: GSAudioSynth.Voice.DENY,
		UI_CLICK: GSAudioSynth.Voice.CLICK,
		UI_DENY: GSAudioSynth.Voice.DENY,
		# Stand-ins only for a build without gs-props' toy files.
		GSPropBodySounds.BOUNCE: GSAudioSynth.Voice.IMPACT,
		GSPropBodySounds.THUMP: GSAudioSynth.Voice.IMPACT,
		GSPropBodySounds.KNOCK: GSAudioSynth.Voice.IMPACT,
		GSPropBodySounds.PIN: GSAudioSynth.Voice.CLICK,
		GSPropBodySounds.WOOD: GSAudioSynth.Voice.IMPACT,
		GSPropBodySounds.RUBBER: GSAudioSynth.Voice.IMPACT,
		GSPropBodySounds.PUNCH: GSAudioSynth.Voice.HURT,
		GSPropBodySounds.METAL: GSAudioSynth.Voice.CLICK,
		GSPropBodySounds.BELL: GSAudioSynth.Voice.PICKUP,
		GSPropBodySounds.CLICK: GSAudioSynth.Voice.CLICK,
		GSPropBodySounds.WATER: GSAudioSynth.Voice.STEP,
		GSPropBodySounds.BOING: GSAudioSynth.Voice.SPAWN,
		GSPropBodySounds.HORN: GSAudioSynth.Voice.BLIP,
		# Stand-ins only for a build without gs-player-char's files.
		GSPlayerDeathReactions.SOUND_THUD: GSAudioSynth.Voice.IMPACT,
		GSPlayerDeathReactions.SOUND_FACE_PLANT: GSAudioSynth.Voice.IMPACT,
		GSPlayerDeathReactions.SOUND_SLUMP: GSAudioSynth.Voice.STEP,
		GSPlayerDeathReactions.SOUND_WHOOSH: GSAudioSynth.Voice.SPAWN,
	}


static func _placed(
	id: StringName, max_distance: float, unit_size: float, concurrent: int, priority: int,
	pitch_min: float, pitch_max: float
) -> GSAudioDef:
	return GSGameAudio.make_placed_def(id, SOUND_DIR, max_distance, unit_size, concurrent, priority, pitch_min, pitch_max)


static func _flat(id: StringName, bus: StringName, concurrent: int, priority: int) -> GSAudioDef:
	return GSGameAudio.make_flat_def(id, SOUND_DIR, bus, concurrent, priority)


func setup() -> GSResult:
	# Measured toward the family's -17 LUFS (gs-audio docs/loudness.md): a 40 s stand-in round read -27.1 LUFS, -19.4 at +13 and -17.9 at +15.
	# The bed level is gs-audio's default and the map document's ambient.level.
	var ready_now := setup_manager(sound_catalogue(), 24, 15.0, "hideseek audio")
	if not ready_now.ok:
		return ready_now
	setup_footsteps(&"concrete")
	steps.default_gear = &"light"
	setup_beds(&"amb_outdoor")
	setup_moods(HsAmbience.DEFAULT_MOOD, HsAmbience.make_rules(), &"amb_outdoor")
	ambient.prefix_moods = HsAmbience.PREFIX_MOODS
	var sink := godot_sink()
	if sink != null:
		sink.bank = GSAudioSynth.bank(manager.catalogue, sound_recipes())
		GSLog.info(CHANNEL, "no audio files; synthesised stand-ins are in use", {
			"ids": sound_recipes().size(), "dir": SOUND_DIR,
		})
	return GSResult.success(null)


## Each map's bed outdoors and the ground nobody named, for a document that says neither
## (`"ambience"` and `"surface"` in a map document win). Indoors is found, not listed: see
## [method on_map_doc].
const MAP_SOUND := {
	&"hs_apartments": [&"amb_city", &"concrete"],
	&"hs_camp": [&"amb_night", &"grass"],
	&"hs_castle": [&"amb_wind", &"concrete"],
	&"hs_mall": [&"amb_city", &"concrete"],
	&"hs_manor": [&"amb_outdoor", &"wood"],
	&"hs_museum": [&"amb_city", &"concrete"],
	&"hs_park": [&"amb_outdoor", &"grass"],
	&"hs_school": [&"amb_outdoor", &"concrete"],
	&"hs_ship": [&"amb_wind", &"wood"],
	&"hs_village": [&"amb_outdoor", &"grass"],
	&"hs_warehouse": [&"amb_industrial", &"concrete"],
}


## A map arrived. Its bed and ground, and an indoor zone under every ceiling or roof box: the
## room tone plays where there is something over your head, which is what indoors means, and
## no map has to list its rooms twice.
func on_map_doc(id: StringName, doc: Dictionary) -> void:
	var row: Array = MAP_SOUND.get(id, [&"amb_outdoor", &"concrete"])
	on_map_document(id, doc, row[0], row[1])


## Everybody this client knows steps, once a frame: players and bots alike.
func keep_walkers(bodies: Array) -> void:
	if steps != null:
		steps.keep(bodies)


## A taunt from [param from], which it follows. [param sound] is the path in the taunt list,
## relative to this game's root; [param range_metres] is how far it carries. Returns the voice
## (pooled: it goes back when it finishes), or null when there was nothing to play.
func taunt(from: Node3D, sound: String, range_metres: float) -> AudioStreamPlayer3D:
	if from == null or sound == "":
		return null
	var stream: AudioStream = _taunts.get(sound) if _taunts.has(sound) else _load_taunt(sound)
	return play_attached(from, stream, range_metres, range_metres * 0.18, Vector3(0.0, 0.6, 0.0), &"SFX", &"Taunt")


# A taunt's stream by its list path, rebased once (null when the file is missing; cached too).
func _load_taunt(sound: String) -> AudioStream:
	var stream := cached_stream(HsPaths.rebase("res://" + sound.trim_prefix("res://")))
	_taunts[sound] = stream
	return stream


func on_hide() -> bool:
	return _flat_play(HIDE)


func on_seek() -> bool:
	return _flat_play(SEEK)


func on_countdown() -> bool:
	return _flat_play(COUNTDOWN)


func on_caught(at: Vector3, mine: bool) -> bool:
	if mine:
		return _flat_play(YOU_ARE_CAUGHT)

	return _at(CAUGHT, at)


func on_round_end(won: bool) -> bool:
	return _flat_play(ROUND_WON if won else ROUND_LOST)


func click() -> bool:
	return _flat_play(UI_CLICK)


func deny() -> bool:
	return _flat_play(UI_DENY)


func _at(id: StringName, at: Vector3, volume: float = 1.0) -> bool:
	return play_at_point(id, at, volume)


func _flat_play(id: StringName) -> bool:
	return play_flat(id)


func describe() -> Dictionary:
	var out := describe_base()
	out["ids"] = ids().size()
	return out
