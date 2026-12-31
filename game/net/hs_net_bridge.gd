extends "hs_net_bridge_io.gd"

## Joins an [HsGame] to a [GSNetManager]: the netcode seam, and the only file here that names both. Map arrives once as `MAP`;
## then only `CAUGHT`, `TEAM` and `TAUNT` cross. gs-net simulates per entity but this game ticks as a whole world,
## so [method ensure_game_ticked] lets the first behaviour on a tick run everything and the rest find it done.


func _exit_tree() -> void:
	# The link and the runtime hold each other through broadcast; left, both outlive the process's exit.
	if profile_link != null:
		profile_link.release()
		profile_link = null


## [param p_game] and [param p_net], in the shape [GSGameNetcode] calls it.
func attach(p_game: Object, p_net: GSNetManager) -> GSResult:
	var world := p_game as HsGame

	if world == null or p_net == null:
		return GSResult.fail(GSError.CODE_INVALID, "A bridge needs a world and a manager.")

	if world.authoritative != p_net.is_server:
		return GSResult.fail(
			GSError.CODE_STATE,
			"The world and the manager disagree about who is authoritative.",
			"world=%s net.is_server=%s" % [world.authoritative, p_net.is_server]
		)

	game = world
	net = p_net

	_entities = Node.new()
	_entities.name = "Entities"
	add_child(_entities)

	net.send_fn = _send

	# Where the other hulls stood on a mover's screen (mp_solidplayers_unlag): the game and the predicted step both ask it.
	game.hull_view = HsHullView.new(game, net, _behaviours)

	var event := net.messages.register(
		HsEvent.NAME, HsEvent,
		GSNetMessage.Delivery.RELIABLE, GSNetMessage.Direction.TO_CLIENT
	)

	if not event.ok:
		return event

	var request := net.messages.register(
		HsRequest.NAME, HsRequest,
		GSNetMessage.Delivery.RELIABLE, GSNetMessage.Direction.TO_SERVER
	)

	if not request.ok:
		return request

	net.messages.on(HsEvent.NAME, _on_event)
	net.messages.on(HsRequest.NAME, _on_request)

	# Edited profiles reach every client, so a remote admin's panel shows what the server holds; edits themselves go through the remote workbench.
	profile_link = GSNetProfileLink.attach(net, world.ensure_runtime())

	# Both ends. The server's tick is `server_tick` and the client's is `client_tick`, which
	# simulates what it predicts and leaves the rest to interpolation. A world still running
	# its own `_physics_process` would move every player twice.
	game.external_tick = true

	# The old map's toys: the server's leave the registry before their nodes go; a client's
	# mirrors stay registered without them, and are handed the new map's when it is built.
	if net.is_server:
		game.world_clearing.connect(_release_toys)
	else:
		game.world_clearing.connect(_unpair_toys)
		game.world_rebuilt.connect(_pair_pending_toys)

	if net.is_server:
		_wire_server()

	return GSResult.success(true)


func _wire_server() -> void:
	# See [HsInterest]: no hider in a seeker's snapshot while the hiders hide.
	var interest := HsInterest.new()
	interest.game = game
	net.interest = interest

	game.player_added.connect(_on_player_added)
	game.player_removed.connect(_on_player_removed)
	game.world_rebuilt.connect(_on_world_rebuilt)
	game.round_began.connect(_on_round_began)
	game.round_over.connect(_on_round_over)
	game.phase_changed.connect(_on_phase_changed)
	game.player_died.connect(_on_player_died)
	game.side_changed.connect(_on_side_changed)
	game.taunted.connect(_on_taunted)
	game.door_used.connect(_on_door_used)
	game.caught.connect(_on_caught)
	# To the one who asked, never broadcast: a refusal is that person's business.
	game.refused.connect(func(id: StringName, why: String) -> void:
		var peer_id := peer_for_player(session_of(id))
		if peer_id > 0:
			notice(peer_id, why))
	if game.spectate != null:
		game.spectate.view_changed.connect(_on_spectate_changed)


## Opens the link under [param parent], whose NAME is half the RPC routing: a [GSServer] and a [GSClientLink] both called `Server`, this node under each.
## Godot routes an RPC by node path, so a link opened anywhere else lands nowhere, with no error on either side.
func open_link(parent: Node) -> void:
	if parent == null or link != null:
		return

	link = HsNetLink.attached_to(parent, self, net != null and net.is_server)
	# Not parent.add_child: the link has to sit under `Server` (RPCs route by path) but must
	# die with this bridge. A bare add_child left a second link after every module reload, and
	# Godot renamed the live one `@Node@n`, so RPCs to real clients were silently lost.
	GSGameLink.attach(link, parent, self, HsNetLink.NODE_NAME)


func describe() -> Dictionary:
	var out := {
		"server": net != null and net.is_server,
		"players": _behaviours.size(),
		"ready_peers": _ready_peers.size(),
		"tick": _tick,
	}

	if not (net != null and net.is_server):
		out["local_player"] = local_player_id

	if link != null:
		out["link"] = link.describe()

	return out


func describe_lines() -> PackedStringArray:
	var lines := PackedStringArray([
		"bridge     %s" % ("server" if net != null and net.is_server else "client"),
		"players    %d" % _behaviours.size(),
		"peers      %d ready" % _ready_peers.size(),
		"tick       %d" % _tick,
	])

	if link != null:
		lines.append_array(link.describe_lines())

	return lines
