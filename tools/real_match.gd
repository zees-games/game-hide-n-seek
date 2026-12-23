extends GSGameRealMatch

## Hide-n-Seek's real-match capture on gs-game's shared GSGameRealMatch (docs/real-match.md there): the shipped client offline with bots, one stretch of play.
## It boots into the rotation's first map; --maps changes to another through the server's own map change.


func _change_map(map_id: String, mode: String) -> GSResult:
	if map_id == "boot":
		return await super._change_map(map_id, mode)
	return (client.get("game") as Object).call("change_map_now", StringName(map_id))
