extends "hs_net_bridge_state.gd"
## The packets in and out of [HsNetBridge]: input, voice, ticks, the server's event handlers (a middle layer, split off for size); never used on its own.




func _on_round_began(number: int, _layout_id: StringName) -> void:
	_broadcast(HsEvents.Kind.ROUND, HsEvents.write_round(number, true, 0))


func _on_round_over(number: int, winner: int, why: String) -> void:
	_broadcast(HsEvents.Kind.ROUND, HsEvents.write_round(number, false, winner, why))


func _on_phase_changed(phase: int) -> void:
	_broadcast(HsEvents.Kind.PHASE, HsEvents.write_phase(phase))



func _on_player_died(player_id: StringName, by: StringName, why: StringName) -> void:
	var who: HsPlayer = game.players.get(player_id) if game != null else null
	_broadcast(HsEvents.Kind.DEATH, HsEvents.write_death(
		session_of(player_id), session_of(by) if by != &"" else 0, why,
		who.death if who != null else null
	))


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


func ensure_game_ticked(tick: int) -> void:
	var native := HsSeatWire.match_net()

	if native != null:
		native.call(&"ensure_ticked", self, tick)  # perf-lint: allow dynamic_call the library is optional


func client_tick(tick: int, command: GSFpsCommand) -> void:
	var native := HsSeatWire.match_net()

	if native != null:
		native.call(&"client_tick", self, tick, command if command != null else GSFpsCommand.new(), INPUT_COPIES, HsGame.Phase.SEEK)  # perf-lint: allow dynamic_call the library is optional



func receive_input(peer_id: int, payload: PackedByteArray) -> GSResult:
	var native := HsSeatWire.match_net()

	if native == null:
		return GSResult.fail(GSError.CODE_FORBIDDEN, "No native match code.")

	return native.call(&"receive_input", net, _player_of_peer, peer_id, payload, ACK_BYTES)  # perf-lint: allow dynamic_call the library is optional


## Text for one player: a refusal, a rate limit, a command's reply. Sent to the one person who asked, because
## "you are talking too fast" is nobody else's business.
func notice(peer_id: int, text: String) -> void:
	_tell(peer_id, HsEvents.Kind.NOTICE, HsEvents.write_notice(text))


## One routed line to one peer. What [GSGameServices] sends through, via the link.
func send_chat(peer_id: int, wire: Dictionary) -> void:
	_tell(peer_id, HsEvents.Kind.CHAT, HsEvents.write_chat(wire))


## A voice frame, in either direction. Not an [HsEvent]: voice is fifty packets a second and every event is reliable, and the message registry
## seals and hashes its message set, so an opaque fifty-hertz blob does not belong in it; [GSVoicePacket] has its own header and validation.
func receive_voice(peer_id: int, payload: PackedByteArray) -> GSResult:
	if payload.is_empty():
		return GSResult.fail(GSError.CODE_INVALID, "An empty voice frame.")

	if net != null and net.is_server:
		if peer_id <= 0 or player_for_peer(peer_id) == 0:
			# A peer with nobody in the world. Refused rather than relayed: the router
			# stamps the speaker from this id, so relaying one that belongs to nobody puts
			# a voice in the game with no name on it.
			return GSResult.fail(
				GSError.CODE_FORBIDDEN, "That peer has nobody in the world."
			)

		# One path or the other, never both: [GSGameModule] assigns `voice_relay_fn` to the services layer's `relay_voice`, and a game that also
		# connected `voice_requested` to the same router would relay every frame twice, doubling the rate limit and reversing sequence numbers.
		if voice_relay_fn.is_valid():
			voice_relay_fn.call(peer_id, payload)
		else:
			voice_requested.emit(peer_id, payload)

		return GSResult.success(null)

	voice_arrived.emit(payload)
	return GSResult.success(null)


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
