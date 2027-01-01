extends GSSimHsBridge

var _io_result: Variant = GSResult
var _identity_type: Variant = GSNetIdentity
var _avatar_type: Variant = GSAvatar
var _toy_type: Variant = GSGameToyNet
var Movement: Variant = GSFpsNetSync
var FpsCommand: Variant = GSFpsCommand
var Death: Variant = GSPlayerDeath
const CHAT_KINDS := GSChatMessage.KIND_NAMES
var net: GSNetManager = null
var link: Node = null
var rtt_source: Callable = Callable()
## The signals, state and wire helpers of [HsNetBridge] (a base layer, split off for size); never used on its own.


const HsEvent := preload("hs_event.gd")
const HsEvents := preload("hs_events.gd")
const HsNetCommand := preload("hs_net_command.gd")
const HsNetLink := preload("hs_net_link.gd")
const HsPlayerNet := preload("hs_player_net.gd")
const HsSeatWire := preload("hs_seat_wire.gd")
const HsInterest := preload("hs_interest.gd")
const HsHullView := preload("hs_hull_view.gd")
const HsRequest := preload("hs_request.gd")

const HsGame := preload("../hs_game.gd")
const HsMapDoc := preload("../hs_map_doc.gd")
const _map_doc_type := HsMapDoc
const HsPlayer := preload("../hs_player.gd")

const CHANNEL := "hs.net"

## Bytes of acknowledgement in front of every input packet. [method GSNetManager.encode_ack].
const ACK_BYTES := 4

## Commands in every input packet: this tick's and the four before it, so a lost packet costs no tick unless the next four are lost too.
## Over ENet one command a packet ran the server on the previous command for every drop; measured 80% right at 20% loss with one copy, 99-100% with three.
const INPUT_COPIES := 5

## How often the round clock goes out, in ticks: twice a second, since it changes only on a catch or a second passing.
## The client advances the clock between messages ([method _apply_clock]).
const CLOCK_EVERY := 32

## The client has been told who it is. [param player_id] is the session id.
signal hello_received(player_id: int)

## Somebody joined, left or changed sides. Client side; the HUD and a scoreboard read it.
signal roster_changed(player_id: int)

## A round began or ended. [param why] is the server's sentence about who won.
signal round_changed(number: int, began: bool, winner: int, why: String)

## The round changed half. Client side.
signal phase_received(phase: int)

## Somebody died, and what did it.
signal death_received(player_id: int, by: int, why: StringName)

signal notice_received(text: String)

## Client side: the server moved this client's own camera. [param mode] is
## [enum GSSpectatorView.Mode]; the view has already been adopted by the world's mirror.
signal spectate_received(viewer: int, mode: int, target: int)

## Client side: the map was rebuilt from what the server sent. The HUD names it.
signal map_received(map_id: StringName)

## Client side: somebody taunted.
signal taunt_received(player_id: int, taunt_id: StringName, forced: bool)

## Client side: a door set off, on the server's [param tick].
signal door_received(index: int, open: bool, tick: int)

## Client side: a hider was caught. [param by] is the seeker's session, 0 for a fall.
signal caught_received(player_id: int, by: int, how: StringName)

## Somebody pressed Enter. Server side. The bridge carries chat and decides nothing: who may say what is [GSChatRouter]'s.
signal say_requested(peer_id: int, channel_id: StringName, text: String)

## A voice frame arrived. Server side; the payload is unparsed and must not be trusted —
## [method GSVoiceRouter.relay] is what stamps the speaker, from the peer id below.
signal voice_requested(peer_id: int, payload: PackedByteArray)

## Client side: one routed line, and one voice frame.
signal chat_received(wire: Dictionary)
signal voice_arrived(payload: PackedByteArray)

var game: HsGame = null

## Which session this process is. Zero on a server.
var local_player_id: int = 0


## Where a voice frame goes on the server. Assigned by [GSGameModule] to the services
## layer's `relay_voice`, because the bridge is the only thing that names both ends.
var voice_relay_fn: Callable = Callable()

## `func(session_id: int) -> GSAvatar`: what a player looks like, asked once as they are
## seated. Assigned by the module, which is what has the identity layer; unset, or answering
## null, is the stock person, which is what everybody was before there was one.
var avatar_fn: Callable = Callable()

var _entities: Node = null

## session id -> [HsPlayerNet].
var _behaviours: Dictionary = {}

## The next session id for somebody the world made itself, well above anything gs-server issues. Every wire id is `u<session>` and a player
## called `bot` parses to session ZERO, so two bots would be one entry in [member _behaviours] and carry gs-net's broadcast address.
const FIRST_BOT_SESSION := 900000

var _next_bot_session: int = FIRST_BOT_SESSION

var _player_of_peer: Dictionary = {}
var _peer_of_player: Dictionary = {}
var _ready_peers: Dictionary = {}
## Carries the game's profile runtime over this manager; null when the types would not register.
var profile_link: GSNetProfileLink = null
## Server: peers whose READY came before their seat ([method add_player]). Over ENet with loss READY can overtake `loaded`, and a READY
## dropped here left that client waiting for a world for ever. Admitted when seated.
var _ready_unseated: Dictionary = {}

var _tick: int = 0
var _game_ticked_for: int = -1

## Server only: whether [method GSNetManager.server_tick] is on the stack, and the net ids let go of meanwhile. The world ticks inside the first
## behaviour's `_net_simulate`, so a player removed there would get a fresh lag-compensation track recorded after the registry forgot it,
## and nothing would forget it again. Forgotten here once the manager has let go of its list.
var _in_server_tick := false
var _unregistered_in_tick: Array[int] = []
var _client_ticked_for: int = -1

## The map the clients were last sent, as `[kind, body]` messages (one MAP, or MAP_PARTs in
## order), so a late joiner is sent the same bytes.
var _map_messages: Array = []

## A client's map so far while it arrives in MAP_PARTs: the next index it expects, how many,
## the whole size, and the bytes joined.
var _map_next: int = 0
var _map_count: int = 0
var _map_total: int = 0
var _map_joined: PackedByteArray = PackedByteArray()

## The map's toys on the wire, one behaviour per toy in toy order, and the TOYS event that
## names their net ids (kept for a joiner, as [member _map_messages] is).
var _toy_nets: Array = []
var _toys_body: PackedByteArray = PackedByteArray()

## Client: the map the last TOYS was for. Its mirrors are registered the moment it arrives and
## handed this end's toys when this end has built that map ([method _pair_pending_toys]).
var _toys_map: StringName = &""

## Client: where the mirrors live, which is not under the toys: they are registered before this
## end's map may exist, and stay registered through a map change.
var _toy_holder: Node3D = null


static func player_key(session_id: int) -> StringName:
	return StringName("u%d" % session_id)


## A stand-in by its id alone: a client's copy of a bot has `is_bot` false (only the server's
## bridge sets it), so the board tells one by the session range `add_bot` allocates from.
static func is_bot_key(id: StringName) -> bool:
	return session_of(id) >= FIRST_BOT_SESSION


static func session_of(id: StringName) -> int:
	return String(id).trim_prefix("u").to_int()


