extends RefCounted
## Whether a subclass keeps one of this game's systems in script: GameSpice Core's [GSNativeHooks], with the stock script found by file
## name, so it holds inside a mounted pack too. An override of a ported method always wins; the log says so once.


## Whether [param owner]'s script defines one of [param hooks] again below this game's own [param file].
static func overridden(owner: Object, file: String, hooks: PackedStringArray, system: String) -> bool:
	var stock: Script = null
	var script: Script = owner.get_script()

	while script != null:
		if script.resource_path.get_file() == file:
			stock = script
		script = script.get_base_script()

	return stock != null and GSNativeHooks.overridden(owner, stock, hooks, system)
