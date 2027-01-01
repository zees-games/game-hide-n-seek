extends "hs_game_base.gd"
## The maps.yml rotation of [HsGame] (a middle layer, split off for size); never used on its own.


## The server's maps.yml, or null when there is none (every map rotates, as it always did).
var rotation_file: GSMapRotationFile = null

# gs-map's rotation file marks and orders [GSMapDef]s in a [GSMapCatalogue]; this game keeps
# its maps as documents, so a def per map id is mirrored here and the file applied to those.
var _rot_catalogue: GSMapCatalogue = null
var _rot: GSMapRotation = null


## Reads maps.yml (`res://maps.yml`, and [member HsConfig.map_rotation_file] in the `--config`
## directory) and applies it. An unreadable file is an ERROR and changes nothing: rotating
## every map is a better failure than rotating none.
func load_rotation() -> GSResult:
	var stem := config.map_rotation_file if config != null else ""
	var dir := GSMapRotationFile.config_dir_arg()
	var found := GSMapRotationFile.find(stem, dir)

	if found == "" and stem != "" and (dir != "" or stem != HsConfig.new().map_rotation_file):
		# The default name being absent is an install with no maps.yml; a name or a directory
		# somebody chose that finds nothing is a typo they would otherwise never hear about.
		GSLog.warn(CHANNEL, "the map rotation file was not found; every map rotates", {
			"file": stem, "config_dir": dir,
		})

	var paths := PackedStringArray()
	for candidate in ["res://maps.yml", found]:
		if candidate != "" and not paths.has(candidate) and FileAccess.file_exists(candidate):
			paths.append(candidate)

	var read := GSMapRotationFile.load_files(paths, "game-hide-n-seek")

	if not read.ok:
		GSLog.error(CHANNEL, "the map rotation file could not be read; every map rotates", {
			"why": read.error.message,
		})
		rotation_file = null
		apply_rotation()
		return read

	rotation_file = read.value
	if rotation_file.has_rotations():
		GSLog.info(CHANNEL, "the map rotation file", {
			"paths": ", ".join(rotation_file.sources), "active": rotation_file.active_name(),
		})

	apply_rotation()
	return read


## Marks every catalogue map in or out of rotation from the file. With no file, or one with no
## rotations, every map is in: what this game did before maps.yml.
func apply_rotation() -> void:
	if catalogue == null:
		return

	catalogue.in_rotation_fn = Callable()
	catalogue.rotation_order = []

	if rotation_file == null or not rotation_file.has_rotations():
		_rot = null
		_rot_catalogue = null
		return

	_rot_catalogue = GSMapCatalogue.new()

	for id in catalogue.playable(PackedStringArray()):
		var def := GSMapDef.new()
		def.id = id
		def.display_name = catalogue.display_name(id)
		def.scene_path = "doc:%s" % id
		def.content_id = StringName(catalogue.content_ref(id))
		var _added := _rot_catalogue.add(def)

	_rot = GSMapRotation.of(_rot_catalogue)
	# An empty rotation plays every installed map: the same set as having no file.
	rotation_file.fallback_in = func(_map: GSMapDef) -> bool: return true
	var _applied := rotation_file.apply(_rot)
	var marks := {}

	for def in _rot_catalogue.maps:
		marks[def.id] = def.in_rotation

	# Ids the mirror has not seen (a pack map subscribed since) are out of a file's rotation
	# unless it matches them, which needs a re-apply; the next apply_rotation does that.
	catalogue.in_rotation_fn = func(id: StringName) -> bool: return bool(marks.get(id, true))  # hot-script: hook callback for events, setup or a script override, not on a traced tick path. Per-tick work here: WRITE IT IN RUST.
	catalogue.rotation_order = _rot.order.duplicate()


## Whether maps.yml's active rotation plays [param id]. A map the catalogue lacks is not.
func in_rotation(id: StringName) -> bool:
	return catalogue != null and catalogue.maps.has(id) and catalogue.in_rotation(id)


## Whether the next map is drawn at random: the rotation's mode when a file is in force,
## [member HsConfig.shuffle_maps] otherwise.
func shuffles_maps() -> bool:
	if _rot != null:
		return _rot.mode == GSMapRotation.Mode.RANDOM

	return config.shuffle_maps


## maps.yml's `commands:` block (prefix and names), or empty with no file.
func rotation_commands() -> Dictionary:
	return rotation_file.commands() if rotation_file != null else {}


## The name a game-specific command answers to: maps.yml's `commands: names:` role (and prefix)
## over [param default]. The first name is the one registered; see [method command_aliases].
func command_name(role: String, default: String) -> String:
	return command_aliases(role, default)[0]


## Every name [param role] answers to, primary first.
func command_aliases(role: String, default: String) -> PackedStringArray:
	var target := GSCommandNamesHolder.new()
	GSCommandNames.apply(target, rotation_commands())
	return GSCommandNames.all_of(target.prefix, target.names, {role: default}, role)


class GSCommandNamesHolder extends RefCounted:
	var prefix: String = ""
	var names: Dictionary = {}
