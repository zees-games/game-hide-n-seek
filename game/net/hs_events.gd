extends RefCounted


## The wire format for everything that is not a snapshot or an input.
## Encoders and decoders in pairs that nothing checks are inverses, so `headless_net` round-trips every one (gs-moderation once wrote `"voice muted"` and read back a warning).
## The map travels whole: `MAP` carries the normalised document deflated (see [HsMapDoc]), so a client needs no map files; after that only sides and taunts change.

enum Kind {
	## Who you are, how fast the server ticks, and how long each part of a round is.
	HELLO,
	## The map, as a document. Build it from this.
	MAP,
	## A player is in the world: net id, name, side, face.
	JOIN,
	LEAVE,
	## A player changed sides: the draw at the top of a round.
	TEAM,
	## The round clock and the numbers a client cannot count for itself.
	CLOCK,
	## A round began or ended, and who won.
	ROUND,
	## The round moved on: hiding, seeking.
	PHASE,
	## Somebody is out, and what did it.
	DEATH,
	## Text for one player.
	NOTICE,
	## One routed chat line.
	CHAT,
	## What this one player's camera is on now that they are out. To its owner only.
	SPECTATE,
	## Somebody taunted: which taunt, and whether it was forced on them.
	TAUNT,
	## A hider was caught: by whom (0 for a fall), and how. The side change follows as a TEAM.
	CAUGHT,
	## A door set off: which, which way, and the tick it went. A joiner is sent one per door
	## that has moved this round.
	DOOR,
	## The map's toys' net ids in toy order, then the map's id (both ends build the toys in the
	## same order from the map). Sent after MAP, and to a joiner after theirs; a client registers
	## them whether it has that map or not, and pairs them when it does.
	TOYS,
	## One piece of a map too large for one MAP ([constant HsMapDoc.PART_BYTES] and up): its
	## index, how many pieces, the whole size, then the bytes. Sent in order instead of MAP; a
	## client joins them and builds as from a MAP. Appended, so every kind before it reads the same.
	MAP_PART,
}

enum Ask {
	## I have built my world and can receive. Tell me everything in it.
	READY,
	## I typed a line. The server decides what channel it lands on and who hears it.
	SAY,
	## I am out: show me the next person, the previous one, or the other camera.
	SPECTATE,
	## Taunt: one by index, or any.
	TAUNT,
	## I am out: take me into the free camera, or back onto a player from it.
	ROAM,
	## Switch my flashlight.
	FLASHLIGHT,
}

## The bodies are written and read by gs-sim (hide_seek_port); this file names the kinds.

## The most one MAP or MAP_PART carries: a piece ([constant HsMapDoc.PART_BYTES]) and its
## header. Not a limit on a map: a larger one goes as several MAP_PARTs.
const MAP_BYTES := 65536 + 16


static func kind_name(kind: int) -> String:
	var names := Kind.keys()
	return String(names[kind]) if kind >= 0 and kind < names.size() else "?"


static func ask_name(ask: int) -> String:
	var names := Ask.keys()
	return String(names[ask]) if ask >= 0 and ask < names.size() else "?"


## A chat line's kind field, as gs-sim writes it.
const CHAT_KIND_BITS := 4


## Whether every [enum GSChatMessage.Kind] fits in [constant CHAT_KIND_BITS]. gs-chat owns
## that enum, so it can grow under this game; headless_net reads this.
static func chat_kinds_fit() -> bool:
	return GSChatMessage.KIND_NAMES.size() <= (1 << CHAT_KIND_BITS)
