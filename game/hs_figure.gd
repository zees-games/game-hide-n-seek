extends GSPlayerFigure

## What somebody ELSE looks like: the family's default other player ([GSPlayerFigure]) with their side's colour as the
## whole shirt, the first thing anybody needs to read off a body. Client side only; see `HsPlayer.present_body` for
## when one is shown. Top level, placed every frame by `HsClient.present_frame`.
## Which person comes from the blocky kit's atlas the avatar names (`HsAvatars`, [member GSPlayerFigure.ATLASES]).

## How much of the side's colour goes on the top: all of it (a tint over a teal shirt read as teal, a red one as muddy
## purple).
const TEAM_TINT := 1.0


func _init() -> void:
	team_tint = TEAM_TINT
	channel = "hs.figure"
