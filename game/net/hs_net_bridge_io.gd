extends "hs_net_bridge_state.gd"
## The packets in and out of [HsNetBridge]: input, voice, ticks, the server's event handlers (a middle layer, split off for size); never used on its own.




## A view changed on the server. Told to its owner only, because who somebody is watching is private;
## a stand-in (peer zero) is told nothing, which `_tell` guarantees.
func _on_spectate_changed(player_id: String) -> void:
	if game == null or game.spectate == null or game.spectate.manager == null:
		return

	var session_id := session_of(StringName(player_id))
	var peer_id := peer_for_player(session_id)

	if peer_id <= 0 or not _ready_peers.has(peer_id):
		return

	var view := game.spectate.manager.view(String(player_id))
	var target := session_of(StringName(view.target)) if view.target != "" else 0
	var killer := session_of(StringName(view.killer)) if view.killer != "" else 0

	_tell(peer_id, HsEvents.Kind.SPECTATE, HsEvents.write_spectate(
		session_id, int(view.mode), target, killer, view.death_position
	))


## Somebody who is out asked to look at somebody else; the server's list, the server's rule. A refusal goes back as a notice rather than
## being dropped, because a key that silently does nothing is reported as broken.
func _spectate_step(peer_id: int, direction: int) -> void:
	var session_id := player_for_peer(peer_id)

	if session_id == 0 or game.spectate == null:
		return

	var moved: GSResult = game.spectate.step(player_key(session_id), direction)

	if not moved.ok:
		notice(peer_id, moved.error.message)


## Somebody who is out pressed the free-roam key. The mode is the server's; the refusal
## ("Free roam is off on this server") goes back as a notice, like a refused step.
func _spectate_roam(peer_id: int) -> void:
	var session_id := player_for_peer(peer_id)

	if session_id == 0 or game.spectate == null:
		return

	var toggled: GSResult = game.spectate.toggle_roam(player_key(session_id))

	if not toggled.ok:
		notice(peer_id, toggled.error.message)


## Sends one encoded voice packet to the server. Client side.
func send_voice(payload: PackedByteArray) -> void:
	if link != null and net != null and not net.is_server:
		link.send_voice(1, payload)
