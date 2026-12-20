extends RefCounted

## F9 spawn editing for hide-n-seek: gs-game's [GSGameMapEditSpawns] over the map document's two sides (hiders are team 1, seekers team 2). [HsMap.spawn] asks the model first, so a saved edit moves where a side starts and a map keeps its own spawns until somebody edits one.

const GAME_ID := "hide-n-seek"
const TEAMS := ["1", "2"]
const SIDES := ["hiders", "seekers"]


## The model over [param game]'s current map, whatever it is when asked.
static func make_model(game: Node) -> GSGameMapEditSpawns:
	var id_fn := func() -> String: return String(game.map.id()) if game.map != null else ""
	var base_fn := func(_map_id: String) -> Array: return GSGameMapEditSpawns.doc_points(game.map.doc, PackedStringArray(SIDES)) if game.map != null else []
	return GSGameMapEditSpawns.make(GAME_ID, id_fn, base_fn)


## The team the model keeps a map side under.
static func team_of_side(side: String) -> String:
	return TEAMS[maxi(SIDES.find(side), 0)]


## Registers the model's profile set on [param wb] before it starts, and attaches F9 to [param host] once its api exists.
static func wire(game: Node, wb: GSGameWorkbench, host: Node, with_editor: bool) -> void:
	if game.spawn_model == null:
		return
	game.spawn_model.register(wb)
	if with_editor:
		game.spawn_model.attach_when_ready(host, wb, func() -> Camera3D: return host.get_viewport().get_camera_3d(), func() -> Node: return game.map)
