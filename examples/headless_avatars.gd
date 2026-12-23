extends GSGameCheckSuite

const HsFigure := preload("../game/hs_figure.gd")
const HsConfig := preload("../game/hs_config.gd")
const HsGame := preload("../game/hs_game.gd")
const HsPlayer := preload("../game/hs_player.gd")
const HsAvatars := preload("../game/hs_avatars.gd")

## Every player always has a visible body: with no avatar art available (a native build that never imported or shipped the people, a failed load) a figure falls back to the next stock person, and to a coloured capsule only when none loads (gs-player-char's `GSHumanoidAssets.available_body`).
## Run: [code]./game.sh --no-parse test headless_avatars[/code].

const SECTIONS := 4
const CHECKS := 13

var _entered := 0
var _finished := 0


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _run() -> void:
	print("hideseek avatar fallback")
	# First: the sections below take the art away, and a clip library built without it stays empty.
	await _store_items()
	await _empty_set()
	await _one_body_left()
	await _players_in_a_world()
	_report_sections(_entered, _finished, SECTIONS, CHECKS)


## Every stock body's model unavailable: the figure is a capsule, drawn.
func _empty_set() -> void:
	_entered += 1
	print("no avatar art at all")
	_remove_bodies([])
	var all_drawn := true
	for atlas in HsFigure.ATLASES:
		var fig := HsFigure.new()
		add_child(fig)
		fig.build(1.8, atlas, Color.BLUE)
		fig.pose(Vector3.ZERO, 0.0, 0.0)
		all_drawn = all_drawn and _drawn(fig)
		fig.queue_free()
	_check(all_drawn, "all %d people are a visible body with the stock art gone" % HsFigure.ATLASES.size())
	var fig := HsFigure.new()
	add_child(fig)
	fig.build(1.8, HsFigure.ATLASES[0], Color.BLUE)
	_check(not fig.from_art and fig.person.get_child_count() > 0, "the last resort is a capsule, not nothing")
	_check(GSHumanoidAssets.available_body(&"matt") == &"", "no body is reported available")
	fig.queue_free()
	_finished += 1


## Only one of the four people loads: everybody is drawn as that person, with the art.
func _one_body_left() -> void:
	_entered += 1
	print("one stock person left")
	_remove_bodies([&"sam"])
	_check(GSHumanoidAssets.available_body(&"matt") == &"sam", "a missing body is replaced by the next that loads")
	var all_art := true
	for atlas in HsFigure.ATLASES:
		var fig := HsFigure.new()
		add_child(fig)
		fig.build(1.8, atlas, Color.ORANGE)
		fig.pose(Vector3.ZERO, 0.0, 0.0)
		all_art = all_art and _drawn(fig) and fig.from_art
		fig.queue_free()
	_check(all_art, "all six people are drawn with art, as the one body")
	_finished += 1


## The game's own players, the way the client draws them: each has a visible figure with the art set empty.
func _players_in_a_world() -> void:
	_entered += 1
	print("the game's players")
	_remove_bodies([])
	var config := HsConfig.new()
	config.minimum_players = 0
	config.map_ids = PackedStringArray(["hs_practice"])
	var game := HsGame.new()
	game.config = config
	game.tick_rate = 30
	game.authoritative = true
	game.register_service = false
	add_child(game)
	game.set_physics_process(false)
	await get_tree().physics_frame
	var seekers := 0
	var drawn := 0
	for i in 4:
		var player := game.add_player(StringName("u%d" % (500 + i)), "P%d" % i)
		var seeker := i == 0
		game.wish_side(player.player_id, HsGame.SEEKERS if seeker else HsGame.HIDERS)
		seekers += int(seeker)
	game.start()
	for i in 4:
		await get_tree().physics_frame
	for id: StringName in game.players:
		var p: HsPlayer = game.players[id]
		var shown := p.present_body(false, Vector3(float(drawn), 0.0, 0.0), Color.ORANGE if p.team == HsGame.SEEKERS else Color.BLUE)
		if shown and p.figure != null and _drawn(p.figure):
			drawn += 1
	_check(game.players.size() == 4 and drawn == 4, "every one of %d players has a visible body" % game.players.size(), str(drawn))
	_check(seekers == 1, "a seeker among them")
	_remove_bodies(["matt", "lis", "sam", "shaun"].map(func(s: String) -> StringName: return StringName(s)))
	game.queue_free()
	_finished += 1


## What a member bought on the site reaches the drawn player: an emote, a wearable (again after the person is
## rebuilt) and every site skin.
func _store_items() -> void:
	_entered += 1
	print("store items")
	var config := HsConfig.new()
	config.minimum_players = 0
	config.map_ids = PackedStringArray(["hs_practice"])
	var game := HsGame.new()
	game.config = config
	game.tick_rate = 30
	game.authoritative = true
	game.register_service = false
	add_child(game)
	game.set_physics_process(false)
	await get_tree().physics_frame
	var who := game.add_player(&"u900", "Buyer")
	who.present_body(false, Vector3.ZERO, Color.BLUE)
	var client: Node = (load("res://game/hs_client.gd") as GDScript).new()
	client.set("game", game)
	client.set("player", who)
	var actions := GSGameAvatarActionClient.new()
	add_child(actions)
	actions.figure_fn = Callable(client, "_avatar_figure")
	var person := who.figure.person
	actions._play(0, "thumbs_up", false, 0.0)
	_check(person != null and person.action == &"thumbs_up", "a bought emote plays on the drawn person", str(person.action))

	var wearer := GSAvatarWearables.new()
	wearer.scene_fn = func(_row: Dictionary) -> GSResult: return GSResult.success(Node3D.new())
	actions._wearers[0] = wearer
	actions.worn[0] = PackedStringArray(["w1"])
	var hat := _kept_hat()
	actions.wearable_row_fn = func(_id: String) -> Dictionary: return hat
	var hung := actions.wear(0)
	_check(hung and _hat_on(person), "a bought hat hangs on the drawn person")
	who.present_body(false, Vector3.ZERO, Color.ORANGE)
	await get_tree().process_frame
	_check(who.figure.person != person and actions.wear(0) and _hat_on(who.figure.person), "and again on the person rebuilt with a new shirt")

	for letter: String in ["d", "r"]:
		var site := GSAvatar.make(&"builtin")
		site.set_part(&"top", StringName("top.skin-" + letter))
		who.avatar = HsAvatars.from_site(site)
		_check(who.avatar != null and HsAvatars.schema().part(who.avatar.part_in(HsAvatars.SLOT_SKIN)) != null, "site skin %s is one the server accepts" % letter)
		who.present_body(false, Vector3.ZERO, Color.BLUE)
		if letter == "r":
			_check(who.figure.atlas.ends_with("texture-r.png"), "and is the person drawn", who.figure.atlas)
	client.free()
	actions.queue_free()
	game.queue_free()
	_finished += 1


## A hat whose file is already kept: GameSpice Game hangs only those.
func _kept_hat() -> Dictionary:
	var bytes := "hat".to_utf8_buffer()
	var path := GSAvatarContentCache.new().path_for("wearable/999999999/1")
	var _made := DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var file := FileAccess.open(path, FileAccess.WRITE)
	var _stored := file.store_buffer(bytes)
	file.close()
	return {"id": "w1", "slot": "hat", "contentId": "wearable/999999999/1", "size": bytes.size(), "sha256": GSHash.sha256_bytes(bytes)}


func _hat_on(person: GSHumanoidFigure) -> bool:
	var found := person.skeleton().find_children("*", "BoneAttachment3D", true, false)
	return found.any(func(n: Node) -> bool: return n.get_child_count() > 0 and not n.is_queued_for_deletion())


## Whether [param fig] is shown with something in it to see.
func _drawn(fig: HsFigure) -> bool:
	return fig.visible and fig.person != null and fig.person.visible \
		and (fig.person.find_children("*", "MeshInstance3D", true, false).size() > 0)


## Makes every stock body's model unavailable except [param keep] (the import cache missing it, as a native pack without the people).
func _remove_bodies(keep: Array) -> void:
	for id in GSHumanoidLook.BODIES:
		if not keep.has(id):
			GSHumanoidAssets._scenes[GSHumanoidAssets.body_path(id)] = null
	if keep.is_empty():
		return
	for id in keep:
		GSHumanoidAssets._scenes.erase(GSHumanoidAssets.body_path(id))
