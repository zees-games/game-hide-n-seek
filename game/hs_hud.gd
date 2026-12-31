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


var _platform_class: Script = GSPlatform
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


func _key(action: StringName) -> String:
	return str(key_fn.call(action)) if key_fn.is_valid() else String(action)


func is_blind() -> bool:
	return player != null and is_instance_valid(player) and player.blinded


## Whether this player is a seeker while the hiders hide.
func is_blindfolded() -> bool:
	return player != null and is_instance_valid(player) and game != null \
		and game.phase == HsGame.Phase.HIDE and game.team_of(player.player_id) == HsGame.SEEKERS \
		and player.is_alive()
