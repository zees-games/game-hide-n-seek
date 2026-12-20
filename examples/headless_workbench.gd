extends GSGameWorkbenchSuite

## game-hide-n-seek: the workbench over the config binder, one edit per profile set, the export and its cfg round trip.
## Run: godot --headless --path . res://examples/headless_workbench.tscn

const HsConfig := preload("../game/hs_config.gd")


func _make_config() -> GSConfig:
	return HsConfig.new()


func _make_binder(config: GSConfig) -> GSGameConfigBinder:
	return HsConfig.make_binder(config)


## One hider and one seeker point, so F9 has spawns to move.
func _make_spawn_model() -> GSGameMapEditSpawns:
	var doc := {"spawns": {"hiders": [{"at": [0, 0, 0], "yaw": 0.0}], "seekers": [{"at": [4, 0, 0], "yaw": 0.0}]}}
	return GSGameMapEditSpawns.make("hide-n-seek", func() -> String: return "check", func(_m: String) -> Array: return GSGameMapEditSpawns.doc_points(doc, PackedStringArray(["hiders", "seekers"])))
