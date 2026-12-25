extends GSGameHud

const HsGame := preload("hs_game.gd")
const HsPlayer := preload("hs_player.gd")
const HsBindings := preload("hs_bindings.gd")
const HsController := preload("hs_controller.gd")

## What a player needs on screen: the clock and who it counts for, their side, how close they are to being caught, and a blindfold for the seekers while the hiders hide.
## The blindfold is a black rect UNDER every widget, since seekers still see the HUD and menus; the world behind it is not drawn, and a blindfolded seeker is also held by a server-owned modifier (see [HsController], [HsInterest]) so it does not rely on an honest client.
## The clock is a [GSScoreStrip] and the door prompt a [GSKeyPrompt]. Hints read the bindings table the Controls page edits, so a rebound key is never a lie.

## The blindfold is not quite black: a seeker should be able to tell it from a client that
## stopped drawing.
const BLINDFOLD_COLOUR := Color(0.03, 0.025, 0.04)

## Seconds left at which the clock turns red.
const LOW_CLOCK_SEC := 10.0

## [method changed] slot for the blindfold's countdown.
const BLINDFOLD_LINE := 0

## The map name's pale blue, which is also the glance pieces' highlight.
const MAP_COLOUR := Color(0.80, 0.88, 0.98)


## This game's accent over whichever theme the player picked in the menu (its highlight and
## the plates' edge). The plates, the words and their outline are the theme's, dark by default,
## so a light or high-contrast theme can change them. Static so a render tool can use it.
static func piece_theme() -> Theme:
	var t := Theme.new()
	var type := GSHudPiece.THEME_TYPE
	t.set_color(&"plate_edge", type, Color(MAP_COLOUR, 0.3))
	t.set_color(&"highlight", type, MAP_COLOUR)
	return t


func _hud_theme() -> Theme:
	return piece_theme()


var game: HsGame = null
var player: HsPlayer = null

## `func(action: StringName) -> String`: the key an action is on, from the bindings.
var key_fn: Callable = Callable()

## The seekers' blindfold while the hiders hide, under the HUD's widgets.
var blindfold: ColorRect = null

## The clock, the hiders hidden and the seekers either side of it, and the caption and map
## name under it.
var strip: GSScoreStrip = null
## "Open the pantry door" with the use key drawn as a key, while one is in reach.
var prompt: GSKeyPrompt = null
var _hints: Label = null
var _disc: Panel = null
## The disc's plate as last drawn, made again only when its colour changes.
var _disc_style: StyleBoxFlat = null
var _disc_label: Label = null
var _as: Label = null
var _lock: Label = null
var _seen_back: ColorRect = null
var _seen_fill: ColorRect = null
var _seen_label: Label = null
var _meter_back: ColorRect = null
var _meter_fill: ColorRect = null
var _meter_label: Label = null
var _blindfold_label: Label = null
var _crosshair: GSCrosshair = null


func bind(p_game: HsGame, p_player: HsPlayer) -> void:
	game = p_game
	player = p_player

	if _root == null:
		_build()


## Anchors a control to [param preset] with these four offsets.
func _rect(c: Control, preset: Control.LayoutPreset, left: float, top: float, right: float, bottom: float) -> void:
	c.set_anchors_and_offsets_preset(preset)
	c.offset_left = left
	c.offset_top = top
	c.offset_right = right
	c.offset_bottom = bottom


func _build() -> void:
	_build_screen()

	blindfold = _cover("Blindfold", BLINDFOLD_COLOUR)
	_build_blind()

	_blindfold_label = _label(30)
	_rect(_blindfold_label, Control.PRESET_CENTER, -520.0, -40.0, 520.0, 40.0)
	_blindfold_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_blindfold_label.add_theme_color_override("font_color", Color(0.98, 0.78, 0.45))

	# The glance pieces read their colours from the theme on the type GSHudPiece; set on
	# the root, every piece under it inherits them. See [method piece_theme].
	_root.theme = piece_theme()
	_follow()

	# Top centre, full width because the strip centres itself on its own middle. Its plates
	# span 388 pixels round the middle, clear of the key hints top left at 1280 x 720.
	strip = GSScoreStrip.new()
	strip.name = "Clock"
	strip.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	strip.offset_top = 14.0
	strip.offset_bottom = 94.0
	_root.add_child(strip)

	# Top left: the keys this side has, as the player has them bound.
	_hints = _label(15)
	_rect(_hints, Control.PRESET_TOP_LEFT, 22.0, 18.0, 420.0, 260.0)

	_shout = _label(40)
	_rect(_shout, Control.PRESET_CENTER_TOP, -600.0, 170.0, 600.0, 240.0)
	_shout.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_shout.add_theme_color_override("font_color", Color(0.99, 0.86, 0.40))

	_build_disc()

	_as = _label(17)
	_rect(_as, Control.PRESET_BOTTOM_LEFT, 112.0, -296.0, 600.0, -266.0)

	_lock = _label(15)
	_rect(_lock, Control.PRESET_BOTTOM_LEFT, 112.0, -264.0, 600.0, -240.0)
	_lock.add_theme_color_override("font_color", Color(0.85, 0.92, 1.0))

	# The forced-taunt meter, under the disc's words: how long a hider has before they give
	# themselves away for standing still.
	_meter_back = _bar(Color(0.0, 0.0, 0.0, 0.45))
	_meter_fill = _bar(Color(0.98, 0.62, 0.20, 0.95))

	# The sight meter, in the middle of the screen where a hider is looking: it fills while a
	# seeker is watching them, and a full one is caught. Only under the sight rule.
	_seen_back = _centre_bar(Color(0.0, 0.0, 0.0, 0.5))
	_seen_fill = _centre_bar(Color(0.98, 0.42, 0.12, 0.95))
	_seen_label = _label(16)
	_rect(_seen_label, Control.PRESET_CENTER, -200.0, 68.0, 200.0, 90.0)
	_seen_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_seen_label.add_theme_color_override("font_color", Color(1.0, 0.72, 0.5))
	_meter_label = _label(15)
	_rect(_meter_label, Control.PRESET_BOTTOM_LEFT, 112.0, -256.0, 420.0, -236.0)

	watching_label = _label(20)
	watching_label.name = "Watching"
	_rect(watching_label, Control.PRESET_CENTER_BOTTOM, -520.0, -140.0, 520.0, -104.0)
	watching_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	watching_label.add_theme_color_override("font_color", Color(0.80, 0.90, 1.0))

	# What the use key would do, under the crosshair while a door is in reach.
	prompt = GSKeyPrompt.new()
	prompt.name = "DoorPrompt"
	prompt.font_size = 15
	_rect(prompt, Control.PRESET_CENTER, -240.0, 14.0, 240.0, 46.0)
	prompt.visible = false
	_root.add_child(prompt)

	_build_crosshair()


func _build_disc() -> void:
	# Bottom left: a disc in the side's colour with a letter on it, what you are, and what is
	# happening to you.
	# Above the chat box, which also draws bottom-left.
	_disc = Panel.new()
	_disc.name = "Disc"
	_rect(_disc, Control.PRESET_BOTTOM_LEFT, 22.0, -300.0, 102.0, -220.0)
	_disc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_disc)

	_disc_label = Label.new()
	_disc_label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_disc_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_disc_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_disc_label.add_theme_font_size_override("font_size", 26)
	_disc_label.add_theme_color_override("font_color", Color.WHITE)
	_disc_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.6))
	_disc_label.add_theme_constant_override("outline_size", 4)
	_disc.add_child(_disc_label)


func _build_crosshair() -> void:
	# A dot, as before: no arms, no outline, no spread.
	_crosshair = dot_crosshair(func() -> bool: return player != null and player.is_alive())
	_root.add_child(_crosshair)


func _bar(colour: Color) -> ColorRect:
	return _bar_at(colour, Control.PRESET_BOTTOM_LEFT, 112.0, -234.0, 312.0, -226.0)


func _centre_bar(colour: Color) -> ColorRect:
	# Under the door prompt's plate (14 to 46), which a hider can have up at the same time.
	return _bar_at(colour, Control.PRESET_CENTER, -120.0, 54.0, 120.0, 64.0)


func _process(delta: float) -> void:
	present_blind(delta)

	if game == null or game.config == null or _root == null:
		return

	var side := game.team_of(player.player_id) if player != null else 0
	var left := game.seconds_left()

	var caption := ""
	match game.phase:
		HsGame.Phase.HIDE:
			caption = "until seekers are released"
		HsGame.Phase.SEEK:
			caption = "until hiders win" if game.config.timeout_winner == HsGame.HIDERS else "time left"
		_:
			caption = "waiting for players" if not game.sides_are_playable() else "between rounds"

	# The caption under the clock rather than over it, as the strip draws every game's: it
	# reads "until hiders win · Pinecrest Park" (a caption ending in "in" read as a missing number).
	var running := game.phase != HsGame.Phase.IDLE
	strip.show_clock(
		GSScoreStrip.clock_text(left) if running else "", running and left <= LOW_CLOCK_SEC,
		caption, str(game.map_doc.get("name", ""))
	)
	if running:
		strip.show_scores(
			game.alive_on(HsGame.HIDERS), game.alive_on(HsGame.SEEKERS), "HIDDEN", "SEEKERS",
			game.side_colour(HsGame.HIDERS), game.side_colour(HsGame.SEEKERS)
		)
	else:
		strip.hide_scores()

	_draw_disc(side)
	_draw_hints(side)
	_draw_meter(side)
	_draw_seen(side)
	_draw_door_prompt()
	_crosshair.suppressed = is_blindfolded()

	tick_shout(delta)


static func _make_disc_style(colour: Color) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = colour
	style.set_corner_radius_all(40)
	style.border_color = Color(1, 1, 1, 0.85)
	style.set_border_width_all(3)
	return style


func _draw_disc(side: int) -> void:
	var shown := player != null and player.is_alive() and not player.watching and side != 0
	_disc.visible = shown

	# Assigned once each: a Label reshapes its text on every change, so clearing first costs that every frame.
	if not shown:
		_as.text = ""
		_lock.text = ""
		return

	var colour := game.side_colour(side)
	if _disc_style == null or _disc_style.bg_color != colour:
		_disc_style = _make_disc_style(colour)
		_disc.add_theme_stylebox_override("panel", _disc_style)
	_disc_label.text = "S" if side == HsGame.SEEKERS else "H"

	if side == HsGame.SEEKERS:
		_as.text = "SEEKER"
		if player.held_until >= 0.0 and game.phase == HsGame.Phase.SEEK:
			_lock.text = "caught — you can move in a moment"
		elif game.config.catches_by_touch() and game.config.catches_by_sight():
			_lock.text = "touch them, or keep them in sight"
		elif game.config.catches_by_sight():
			_lock.text = "keep them in sight to catch them"
		else:
			_lock.text = "touch them to catch them"
		return

	# Nothing under it: the taunt meter is drawn there, and the hints already say what to do.
	_as.text = "HIDER"


func _draw_hints(side: int) -> void:
	# Key hints mean nothing on a touchscreen, and the Menu button stands in their corner.
	if GSPlatform.has_touch() or player == null or not player.is_alive() or player.watching or side == 0 or is_blindfolded():
		_hints.text = ""
		return

	var lines := PackedStringArray()

	var moving := "Shift  Sprint    Ctrl  Crouch    %s  Doors" % _key(HsBindings.USE)

	if side == HsGame.HIDERS:
		lines.append("Hide. Don't get caught.")
		lines.append(moving)
		lines.append("%s / %s  Taunt / pick one" % [_key(HsBindings.TAUNT), _key(HsBindings.TAUNT_MENU)])
	else:
		lines.append("Find the hiders and %s them." % ("tag" if game.config.catches_by_touch() else "watch"))
		lines.append(moving)

	_hints.text = "\n".join(lines)


func _draw_meter(side: int) -> void:
	var shown := side == HsGame.HIDERS and player != null and player.is_alive() \
		and game.phase == HsGame.Phase.SEEK and game.config.show_taunt_meter and player.taunt_meter > 0.02
	_meter_back.visible = shown
	_meter_fill.visible = shown

	if not shown:
		_meter_label.text = ""
		return

	_meter_fill.offset_right = 112.0 + 200.0 * clampf(player.taunt_meter, 0.0, 1.0)
	var until := (1.0 - player.taunt_meter) * game.config.auto_taunt_seconds
	_meter_label.text = "Move, or you taunt in %d s" % int(ceilf(until))


## The sight rule's meter, while somebody is watching a hider.
func _draw_seen(side: int) -> void:
	var shown := side == HsGame.HIDERS and player != null and player.is_alive() \
		and game.phase == HsGame.Phase.SEEK and game.config.catches_by_sight() and player.sight_meter > 0.01
	_seen_back.visible = shown
	_seen_fill.visible = shown

	if not shown:
		_seen_label.text = ""
		return

	_seen_fill.offset_right = -120.0 + 240.0 * clampf(player.sight_meter, 0.0, 1.0)
	_seen_label.text = "YOU'RE BEING WATCHED"


## "Open the pantry door  [E]", while one is in reach and the key would do something.
func _draw_door_prompt() -> void:
	var words := _door_words()

	if words == "":
		prompt.clear()
	else:
		prompt.show_prompt(words, _key(HsBindings.USE))


## "Open the pantry door", "Kick the beach ball", or empty while nothing in reach would do
## anything. A toy looked at first, as the use key takes it first (`HsGame._advance_use`).
func _door_words() -> String:
	if player == null or not player.is_alive() or player.watching or is_blindfolded() \
			or game.map == null or player.controller.has_modifier(HsController.HOLD):
		return ""

	var toy := game.toy_aimed(player)

	if toy >= 0:
		var aimed = game.map.toys.toy(toy)
		return "" if aimed == null else aimed.prompt()

	if game.map.doors == null or not game.config.doors_enabled:
		return ""

	var doors := game.map.doors
	var index := doors.door_for(player.eye_position(), player.aim_direction())

	if index < 0:
		return ""

	var name := str((doors.doors[index]["spec"] as Dictionary)["name"])
	var what := "Shut" if doors.is_open(index) else "Open"
	return "%s%s" % [what, " the " + name if name != "" else ""]


func _key(action: StringName) -> String:
	return str(key_fn.call(action)) if key_fn.is_valid() else String(action)


func present_blind(delta: float) -> void:
	if blind_overlay == null:
		return

	super.present_blind(delta)
	var folded := is_blindfolded()
	fade(blindfold, folded, delta)

	if _blindfold_label != null:
		_blindfold_label.visible = folded

		if folded and game != null:
			var left := game.seconds_left()
			# The strip's own words, so the two clocks on a seeker's screen never disagree by
			# the second one rounds down and the other up.
			if changed(BLINDFOLD_LINE, int(ceilf(maxf(left, 0.0)))):
				_blindfold_label.text = "Counting while they hide\n%s" % GSScoreStrip.clock_text(left)


func is_blind() -> bool:
	return player != null and is_instance_valid(player) and player.blinded


## Whether this player is a seeker while the hiders hide.
func is_blindfolded() -> bool:
	return player != null and is_instance_valid(player) and game != null \
		and game.phase == HsGame.Phase.HIDE and game.team_of(player.player_id) == HsGame.SEEKERS \
		and player.is_alive()
