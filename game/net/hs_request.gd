extends GSNetMessage

const HsEvents := preload("hs_events.gd")

## Anything a client asks the authority for. Reliable, rare, to the server only.
## None is a per-tick intent (moving is the input packet, ordered against its tick): "my world exists", "taunt", "I want to watch somebody else". Nothing here can catch anybody.

const NAME := &"hs.request"
const _kind_limit := HsEvents.Ask.size()
const KIND_BITS := 4
const MAX_BODY := 256

var kind: int = 0
var body: PackedByteArray = PackedByteArray()


## Built with [code]new(kind, body)[/code]; this file does not preload itself. A script that extends [GSNetMessage] and preloads ITSELF, loaded from a module a running [GSServer] loads at runtime, leaks the whole script graph at exit on Godot 4.7.2. The registry decodes with a bare [code]new()[/code], so both arguments default.
func _init(p_kind: int = 0, p_body: PackedByteArray = PackedByteArray()) -> void:
	kind = p_kind
	body = p_body


func _type_name() -> StringName:
	return NAME


## Whether every [enum HsEvents.Ask] fits in [constant KIND_BITS]. What a check reads: the writer
## masks a value to its field, so a kind past it goes out as a smaller one and nothing errors.
static func fits() -> bool:
	return int(HsEvents.Ask.values().max()) < (1 << KIND_BITS)


func reader() -> GSNetReader:
	return GSNetReader.new(body)


func _to_string() -> String:
	return "HsRequest(%s, %d bytes)" % [HsEvents.ask_name(kind), body.size()]
