## Draws a song at one moment, [member time] (seconds into the song). The
## picture is worked out from that time alone: no node moves by itself and
## nothing waits on timers, so the live preview, seeking and the exported
## video always agree with the audio, frame for frame.
##
## The motion matches the original ALMAMPlayer: notes scroll right to left
## past the middle of a 1920×1080 frame; a note lights up, glows, dips and
## swells a little as it plays (more with velocity), a drawn pulse pops at
## the playhead, pitch bends shift the playing notes (or, with Wavy notes,
## curve them: see [member Look.wavy]), and tracks with more
## parallax move faster, and the track list sets who is in front (the top
## track). Everything is drawn from shapes, never from pictures, so it is
## sharp at any size.
class_name Visualizer
extends Node2D

const WIDTH := 1920.0
const HEIGHT := 1080.0
const PLAYHEAD := WIDTH / 2.0
const PORTRAIT_SIZE := Vector2i(1080, 1920)
## Seconds a legato icon takes to glide to the next note (see
## [member Look.icon_glide]): two frames at 60 fps, so it reads as one icon
## moving, not as a jump.
const ICON_GLIDE_S := 2.0 / 60.0
## Seconds an icon takes to fade where its line stops, with Wavy notes.
const LINE_FADE_S := 0.1

var song: Song
var look: Look
## Draw on nothing: no black, no background picture, so the frame's
## transparent parts stay transparent (for an alpha video).
var transparent := false
## How many notes the last picture drew (the exporter uses it to tell a
## frame with nothing on it from one that should be moving).
var drawn := 0
## The time the last picture was actually drawn for (NAN before the first):
## the exporter checks it, so a frame is never saved with an older picture.
var drawn_time := NAN
## Seconds into the song (negative: before it starts; the tracks rise in).
var time := 0.0:
	set(v):
		time = v
		queue_redraw()

var _background_area := Rect2(0, 0, WIDTH, HEIGHT)

var _tex_cache := {} # path → Texture2D (the background picture only)
var _background: Texture2D
var _background_path := "?"
var _bands := {} # note → [what its band was made for, its line, its Band, its highlight's Band]
var _icons := {} # track name → [the chosen icon, the icon shown] (worked out once)
var _glow_tex: GradientTexture2D # one soft round glow, smooth to its edge
var _body := StyleBoxFlat.new()
var _sheen := StyleBoxFlat.new()

func configure_frame(viewport: SubViewport, aspect: Look.Aspect, preview: bool) -> void:
	var frame_size := Vector2i(int(WIDTH), int(HEIGHT))
	scale = Vector2.ONE
	position = Vector2.ZERO
	var background_width := WIDTH
	match aspect:
		Look.Aspect.SQUARE:
			background_width = HEIGHT
			if preview:
				frame_size.x = frame_size.y
				position.x = -(WIDTH - HEIGHT) / 2.0
		Look.Aspect.PORTRAIT:
			frame_size = PORTRAIT_SIZE
			# Scale both axes equally so the scroller keeps its logical coordinates,
			# including the off-screen notes that can still show an icon at the playhead.
			var factor := frame_size.y / HEIGHT
			scale = Vector2.ONE * factor
			position.x = frame_size.x / 2.0 - PLAYHEAD * factor
			background_width = frame_size.x / factor
	_background_area = Rect2((WIDTH - background_width) / 2.0, 0, background_width, HEIGHT)
	viewport.size_2d_override = frame_size
	viewport.size_2d_override_stretch = true
	queue_redraw()

func _init() -> void:
	var g := Gradient.new()
	g.offsets = PackedFloat32Array([0.0, 0.18, 0.4, 0.62, 0.82, 1.0])
	g.colors = PackedColorArray([Color(1, 1, 1, 1.0), Color(1, 1, 1, 0.62), Color(1, 1, 1, 0.28),
			Color(1, 1, 1, 0.1), Color(1, 1, 1, 0.025), Color(1, 1, 1, 0.0)])
	_glow_tex = GradientTexture2D.new()
	_glow_tex.gradient = g
	_glow_tex.fill = GradientTexture2D.FILL_RADIAL
	_glow_tex.fill_from = Vector2(0.5, 0.5)
	_glow_tex.fill_to = Vector2(1.0, 0.5)
	_glow_tex.width = 256
	_glow_tex.height = 256
	_body.anti_aliasing = true
	_body.shadow_offset = Vector2.ZERO
	_sheen.anti_aliasing = true

## Call after the song or look changed in ways that need reloading
## (the background picture).
func refresh() -> void:
	_icons.clear()
	_bands.clear()
	_background_path = "?"
	queue_redraw()

func texture(path: String) -> Texture2D:
	if path == "":
		return null
	if _tex_cache.has(path):
		return _tex_cache[path]
	var t: Texture2D = null
	if FileAccess.file_exists(path):
		var img := Image.load_from_file(path)
		if img != null:
			t = ImageTexture.create_from_image(img)
	_tex_cache[path] = t
	return t

func spacing() -> float:
	if song == null:
		return 10.0
	var span: float = max(1, song.highest - song.lowest)
	return (look.vertical_offset + look.top_margin) / span

## How thick the notes are: follows the spacing between pitches.
func note_height() -> float:
	return clampf(spacing() * 0.86 * look.thickness, 6.0, 44.0)

## The same two, for one track: it may have its own vertical placement and thickness.
func spacing_for(tl: Look.TrackLook) -> float:
	if song == null:
		return 10.0
	var span: float = max(1, song.highest - song.lowest)
	return (look.offset_of(tl) + look.top_margin_of(tl)) / span

func note_height_for(tl: Look.TrackLook) -> float:
	return clampf(spacing_for(tl) * 0.86 * look.thickness_of(tl), 6.0, 44.0)

static func _ease(x: float) -> float:
	x = clampf(x, 0.0, 1.0)
	return 0.5 - 0.5 * cos(PI * x) # sine in-out, as the original's tweens

func _draw() -> void:
	drawn_time = time
	if not transparent:
		draw_rect(Rect2(0, 0, WIDTH, HEIGHT), Color.BLACK)
	if look == null:
		return
	if not transparent:
		_draw_background()
	if song == null:
		return
	var count := song.tracks.size()
	# the list's last track is drawn first (behind), its first track last
	# (in front), whatever their speeds
	var order: Array = []
	for i in range(count - 1, -1, -1):
		var tr: Song.Track = song.tracks[i]
		order.append([look.track_look(tr.name, i, count), tr])
	# the tracks rise in over the first second
	var intro := _ease((time + 1.0) / 0.5)
	var intro_y := 128.0 * (1.0 - _ease((time + 1.5) / 1.0))
	var effects: Array = []
	var shown := 0
	var bands := {} # the ones this picture uses: the rest are let go
	for pair in order:
		var tl: Look.TrackLook = pair[0]
		var tr: Song.Track = pair[1]
		if not tl.visible:
			continue
		var px_per_s: float = look.speed * tl.parallax
		var color: Color = tl.color
		# this track's own placement, thickness and reactions (or the scene's)
		var base_y := HEIGHT + look.offset_of(tl)
		var gap := spacing_for(tl)
		var note_h := note_height_for(tl)
		var vel_strength := look.velocity_of(tl)
		var glow_amt := look.glow_of(tl)
		var hit_light := look.hit_light_of(tl)
		var radius: float = [note_h / 2.0, note_h * 0.28, 2.0][tl.shape]
		var bend := Song.bend_at(tr, time) * 4.0 * gap * look.bend_of(tl)
		# notes whose rectangle can reach the screen
		var from_t := time - PLAYHEAD / px_per_s - tr.longest - 0.5
		var to_t := time + PLAYHEAD / px_per_s + 0.1
		var i := Song.first_from(tr, from_t)
		# for legato icons: the last note before this one, as [its hit icon (see
		# icon_shown), its effect's index or -1]
		var last := []
		var showing := [] # the same, for every icon this track shows so far (Wavy notes)
		while i < tr.notes.size():
			var n: Song.Note = tr.notes[i]
			i += 1
			if n.start > to_t:
				break
			if n.pitch < tl.low or n.pitch > tl.high:
				continue
			var dur: float = n.end - n.start if not tl.staccato else 0.1
			# the note lets go faster for a hard release (note-off velocity)
			var release_t := 0.27
			if vel_strength >= 0.01 and n.release >= 0:
				release_t = lerpf(0.5, 0.1, n.release / 127.0)
			var x := PLAYHEAD + (n.start - time) * px_per_s
			var w: float = note_h * 1.2 if tl.staccato else max(dur * px_per_s, note_h * 0.9)
			if x + w < 0:
				continue
			var y := base_y - (n.pitch - song.lowest) * gap + intro_y
			# Wavy notes: the note's line along its pitch (empty if it stays level)
			var line: bool = look.wavy and not tl.staccato
			var curve := PackedVector2Array()
			var made: Array = []
			if line:
				made = _band_for(tr, n, w, px_per_s, 4.0 * gap * look.bend_of(tl), note_h, radius)
				bands[n] = made
				curve = made[1]
			# playing: light up and dip (more with velocity), then back
			var on := time - n.start
			var lit := 0.0 # 0..1: how far into its hit the note is
			var light := 0.0 # what its hit adds to its color (Hit light × lit)
			var dip := 0.0
			var swell := 0.0
			var dip_px := 6.0 if vel_strength < 0.01 \
					else 0.25 + n.velocity * vel_strength * 0.7
			if on >= 0.0:
				var off: float = time - (n.start + max(dur, 0.1))
				var up := _ease(on / 0.17)
				var down := 1.0 - _ease(off / release_t) if off > 0.0 else 1.0
				# written as before Hit light existed, so old looks render bit for bit
				light = hit_light * up * down
				lit = 0.3 * up * down / 0.3
				dip = dip_px * up * down
				swell = 0.03 * _ease(on / 0.2)
				# a Dots track's note sounds to its real end, not just its dot
				if not line:
					y += bend_shift(bend, time - max(n.end, n.start + 0.1))
			var c := hit_color(color, light, intro)
			if dur > 1.0 and on > 0.0:
				var fade := lerpf(1.0, 0.941, clampf(on / 1.494, 0.0, 1.0))
				c = Color(c.r * fade, c.g * fade, c.b * fade, c.a)
			# with Wavy notes it swells in thickness only: stretching it along its
			# length would carry its curve away from the music (and from its icon)
			draw_set_transform(Vector2(x, y + dip), 0.0, Vector2.ONE if line else Vector2.ONE * (1.0 + swell))
			var body_h := note_h * (1.0 + swell) if line else note_h
			_body.bg_color = c
			_body.set_corner_radius_all(int(w / 2.0) if tl.staccato else int(radius))
			if lit > 0.02 and glow_amt > 0.01:
				_body.shadow_color = Color(color.r, color.g, color.b, 0.5 * glow_amt * lit * intro)
				_body.shadow_size = int(note_h * 0.95 * glow_amt * lit)
			else:
				_body.shadow_size = 0
			if curve.is_empty():
				draw_style_box(_body, Rect2(0, -body_h / 2.0, w, body_h))
			else:
				_draw_band(made[2], c, (body_h - note_h) / 2.0, _body.shadow_size, _body.shadow_color)
			shown += 1
			if w >= note_h * 0.9 and note_h >= 10.0:
				# a soft highlight along the top edge
				var inset := note_h * 0.22
				_sheen.bg_color = Color(1, 1, 1, 0.17 * intro)
				_sheen.set_corner_radius_all(int(note_h * 0.12))
				if curve.is_empty():
					draw_style_box(_sheen, Rect2(inset, -note_h / 2.0 + note_h * 0.12, w - inset * 2.0, note_h * 0.24))
				else:
					_draw_band(made[3], _sheen.bg_color)
			draw_set_transform(Vector2.ZERO)
			# its pulse, at the playhead (with Wavy notes, riding on its line)
			var hold := dur if line else maxf(dur - 0.025, 0.065)
			var icon_y := y + dip
			if not curve.is_empty():
				icon_y += curve_y(curve, clampf(on, 0.0, n.end - n.start) * px_per_s)
			var icon := [n.start, hold, icon_y, vel_factor(n.velocity, vel_strength), NAN, 1.0, 1.0]
			if line and on >= 0.0:
				# the track's earlier icons give way to this one at once
				for other in showing:
					if effects[other[1]] != null and takes_over(other[0], icon, Song.SAME_MOMENT):
						effects[other[1]] = null
			elif look.icon_glide and on >= 0.0 and not last.is_empty() and takes_over(last[0], icon):
				# the last note's icon was still showing: it gives way to this
				# one, which goes on from where, how big and how clear it was
				if last[1] >= 0:
					effects[last[1]] = null
				var from := icon_shown(last[0], n.start - last[0][0])
				icon[4] = from[0]
				icon[5] = from[1]
				icon[6] = from[2]
			var fx := -1
			if on >= 0.0 and on < hold + 0.17:
				fx = effects.size()
				effects.append([tl, n, icon, on, _icon_of(tr, tl), line])
				showing.append([icon, fx])
			if last.is_empty() or n.start > last[0][0]:
				last = [icon, fx]
	drawn = shown
	_bands = bands
	_draw_effects(effects)

## How far a pitch bend moves a note, in px: [param bend_px] is the bend in
## px, positive for a bend up, and y grows downward, so a bend up moves the note
## up. Only a note still sounding moves ([param off]: seconds past its end, < 0
## while it sounds), so a note that has ended doesn't jump when the next one bends.
static func bend_shift(bend_px: float, off: float) -> float:
	return -bend_px if off < 0.0 else 0.0

## A note's color while it plays: [param light] (the look's Hit light, -1..1,
## times how far into its hit the note is, 0..1) added to each of its red, green
## and blue, so a negative Hit light darkens it.
static func hit_color(color: Color, light: float, alpha: float) -> Color:
	return Color(color.r + light, color.g + light, color.b + light, alpha)

## How much a note's velocity sizes its hit icon: none when the look's Velocity
## effect ([param strength]) is off.
static func vel_factor(velocity: int, strength: float) -> float:
	return 0.55 + velocity / 127.0 * 0.5 if strength > 0.01 else 1.0

## A note's hit icon, as [start (s), hold (s), y (px), velocity factor, then
## for a legato icon the place, size and opacity it goes on from (else NAN,
## 1, 1)]. Where it shows [param on] seconds after its note starts, as [y,
## scale, opacity] (floats, not a Vector3, whose 32-bit parts would round): it
## pops in (not a legato icon, which blends from the replaced icon's values over
## [constant ICON_GLIDE_S]), then shrinks and fades after the hold.
static func icon_shown(icon: Array, on: float) -> Array:
	var legato := not is_nan(icon[4])
	var y: float = icon[2]
	var s: float = icon_scale(on, icon[1], legato) * icon[3]
	var a := icon_alpha(on, icon[1])
	if legato:
		y = legato_blend(on, y, icon[4])
		s = legato_blend(on, s, icon[5])
		a = legato_blend(on, a, icon[6])
	return [y, s, a]

## The same for an icon riding on its note's line (Wavy notes): it stays on the
## line at its own size, and fades over [constant LINE_FADE_S] where the line
## stops. It has no movement of its own.
static func line_icon_shown(icon: Array, on: float) -> Array:
	return [icon[2], icon[3], 1.0 - clampf((on - icon[1]) / LINE_FADE_S, 0.0, 1.0)]

## When a hit icon has faded out completely (its opacity reaches 0).
static func icon_gone_at(icon: Array) -> float:
	return icon[0] + icon[1] + 0.1458

## Legato icons: whether the [param new] note's icon takes over from the [param
## old] one's (both as in icon_shown): it does when the old note started
## earlier, its icon still shows when the new one starts, and it would be gone
## no later than the new one's (a long note under a short one keeps its own).
## Starts or ends within [param slack] seconds of each other count as together.
static func takes_over(old: Array, new: Array, slack := 0.0) -> bool:
	return new[0] > old[0] + slack and new[0] < icon_gone_at(old) and icon_gone_at(old) <= icon_gone_at(new) + slack

## The hit icon's scale, before velocity, [param on] seconds into its note,
## which is held [param hold] seconds: it pops in (not a [param legato] icon,
## which is the last note's icon going on), then shrinks away after the hold.
static func icon_scale(on: float, hold: float, legato: bool) -> float:
	var s := 1.0
	if not legato:
		if on < 0.0269:
			s = lerpf(0.8, 1.16, on / 0.0269)
		elif on < 0.0956:
			s = lerpf(1.16, 1.0, (on - 0.0269) / (0.0956 - 0.0269))
	if on > hold:
		s = lerpf(1.0, 0.0, clampf((on - hold) / 0.1667, 0.0, 1.0))
	return s

## The hit icon's opacity [param on] seconds into its note, held [param hold]
## seconds: full, then fading out after the hold.
static func icon_alpha(on: float, hold: float) -> float:
	return 1.0 if on <= hold else 1.0 - clampf((on - hold - 0.0833) / (0.1458 - 0.0833), 0.0, 1.0)

## Where the hit icon's center sits: [param lift] (the look's Icon lift) times
## the icon's full size [param full] above the note's [param y] (y grows down).
static func icon_center_y(y: float, full: float, lift: float) -> float:
	return y - full * lift

## A legato icon's place, size or opacity [param on] seconds into its note:
## from the replaced icon's value [param from] to its own [param now] over
## [constant ICON_GLIDE_S], then its own.
static func legato_blend(on: float, now: float, from: float) -> float:
	return lerpf(from, now, _ease(on / ICON_GLIDE_S)) if on < ICON_GLIDE_S else now

## The track's icon, worked out once (not on every frame), and again as soon
## as a different one is chosen.
func _icon_of(tr: Song.Track, tl: Look.TrackLook) -> String:
	var cached = _icons.get(tr.name)
	if cached == null or cached[0] != tl.icon:
		cached = [tl.icon, Icons.for_track(tl.icon, tr)]
		_icons[tr.name] = cached
	return cached[1]

## Each note hit draws the track's own icon at the playhead, with a soft
## glow behind it, and it fades out as the note ends.
func _draw_effects(effects: Array) -> void:
	for e in effects:
		if e == null:
			continue
		var tl: Look.TrackLook = e[0]
		var shown_now := line_icon_shown(e[2], e[3]) if e[5] else icon_shown(e[2], e[3])
		var y: float = shown_now[0]
		var s: float = shown_now[1]
		var a: float = shown_now[2]
		var kind: String = e[4]
		var col: Color = tl.color
		var full: float = note_height_for(tl) * 2.6 * look.icon_size_of(tl)
		var center := Vector2(PLAYHEAD, icon_center_y(y, full, look.icon_lift_of(tl)))
		var size: float = full * s
		if size < 1.0:
			continue
		# a soft glow behind the icon: it reaches as far past the icon as a
		# note's own glow reaches past the note (so it scales with thickness),
		# and fades smoothly to nothing, no rings
		var g := look.glow_of(tl)
		if g > 0.01:
			var reach := size * 0.5 + note_height_for(tl) * (0.5 + 0.9 * g)
			draw_texture_rect(_glow_tex, Rect2(center - Vector2.ONE * reach, Vector2.ONE * reach * 2.0), false,
					Color(col.r, col.g, col.b, minf(0.38 * g, 0.6) * a))
		Icons.draw(self, kind, Rect2(center - Vector2.ONE * size / 2.0, Vector2.ONE * size), Color(
			minf(col.r + 0.1, 1.0), minf(col.g + 0.1, 1.0), minf(col.b + 0.1, 1.0), a))

func _draw_background() -> void:
	if _background_path != look.background:
		_background_path = look.background
		_background = texture(look.background)
	if _background == null:
		return
	var area := _background_area
	# cover the area, keeping the picture's shape
	var ts := _background.get_size()
	var k: float = max(area.size.x / ts.x, area.size.y / ts.y)
	var shown := area.size / k
	var src := Rect2((ts - shown) / 2.0, shown)
	draw_texture_rect_region(_background, area, src)

## A note's line with Wavy notes: points as px right of its start and px down
## from its pitch, over its drawn width [param w]. Empty if its pitch never
## moves: it is drawn as a plain note then. [param bend_px] is how far a full
## bend moves a note.
static func wavy_curve(tr: Song.Track, start: float, end: float, w: float, px_per_s: float, bend_px: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	var pts := Song.bends_within(tr, start, end)
	var moves := false
	for p in pts:
		if absf(p.y * bend_px) > 0.05:
			moves = true
			break
	if not moves:
		return out
	for p in pts:
		out.append(Vector2((p.x - start) * px_per_s, -p.y * bend_px))
	if out[-1].x < w:
		out.append(Vector2(w, out[-1].y))
	return out

## How far down from its pitch a note's line is, [param x] px from its start.
static func curve_y(curve: PackedVector2Array, x: float) -> float:
	for i in range(1, curve.size()):
		if curve[i].x >= x:
			var a := curve[i - 1]
			var b := curve[i]
			return b.y if b.x - a.x < 0.0001 else lerpf(a.y, b.y, clampf((x - a.x) / (b.x - a.x), 0.0, 1.0))
	return curve[-1].y

## [param curve] without its first and last [param cut] px along its length.
static func trim_curve(curve: PackedVector2Array, cut: float) -> PackedVector2Array:
	var total := 0.0
	for i in range(1, curve.size()):
		total += curve[i].distance_to(curve[i - 1])
	var out := PackedVector2Array()
	var at := 0.0
	for i in range(1, curve.size()):
		var a := curve[i - 1]
		var b := curve[i]
		var d := a.distance_to(b)
		if d > 0.0:
			var t0 := clampf((cut - at) / d, 0.0, 1.0)
			var t1 := clampf((total - cut - at) / d, 0.0, 1.0)
			if t1 > t0:
				if out.is_empty():
					out.append(a.lerp(b, t0))
				out.append(a.lerp(b, t1))
		at += d
	return out

## The two edges (above and below, for a level line) of a band [param h] px
## thick along [param curve], with its ends rounded by [param radius]: as many
## points each, across from each other. [param side] moves the band that many px
## across the curve (negative: above a level one).
static func band_edges(curve: PackedVector2Array, side: float, h: float, radius: float) -> Array[PackedVector2Array]:
	# points every 2 px along its length near its turns, none where it is
	# straight, and closer together where the ends round
	var lens := PackedFloat32Array([0.0])
	for i in range(1, curve.size()):
		lens.append(lens[-1] + curve[i].distance_to(curve[i - 1]))
	var total := lens[-1]
	if curve.size() < 2 or total < 0.01:
		return [PackedVector2Array(), PackedVector2Array()]
	radius = minf(minf(radius, h / 2.0), total / 2.0)
	var at := PackedFloat32Array()
	for k in 9:
		at.append(radius * (1.0 - cos(PI / 2.0 * k / 8.0)))
	var reach := absf(side) + h / 2.0
	var turns := PackedFloat32Array() # how far along the line changes direction
	var heading := Vector2.ZERO
	for i in range(1, curve.size()):
		var next := (curve[i] - curve[i - 1]).normalized()
		if heading != Vector2.ZERO and next != Vector2.ZERO and not next.is_equal_approx(heading):
			turns.append(lens[i - 1])
		if next != Vector2.ZERO:
			heading = next
	var t := 0
	var mid := maxi(1, ceili((total - 2.0 * radius) / 2.0))
	for k in range(1, mid):
		var d := radius + (total - 2.0 * radius) * k / mid
		while t < turns.size() and turns[t] < d - reach - 2.0:
			t += 1
		if t < turns.size() and turns[t] <= d + reach + 2.0:
			at.append(d)
	for k in 9:
		at.append(total - radius * (1.0 - cos(PI / 2.0 * (8 - k) / 8.0)))
	var center := PackedVector2Array()
	for d in at:
		center.append(_along(curve, lens, d))
	var n := center.size()
	var top := PackedVector2Array()
	var bottom := PackedVector2Array()
	for i in n:
		# the way the line goes: just before and after this point, and over as
		# much of its length as the band's far edge is away from it
		var before := (center[i] - center[maxi(i - 1, 0)]).normalized()
		var after := (center[mini(i + 1, n - 1)] - center[i]).normalized()
		if before == Vector2.ZERO:
			before = after
		if after == Vector2.ZERO:
			after = before
		var near := center[i] - _along(curve, lens, maxf(at[i] - reach, 0.0))
		var far := _along(curve, lens, minf(at[i] + reach, total)) - center[i]
		var around := (near + far).normalized()
		if around == Vector2.ZERO:
			around = before
		var turn := near.cross(far) # above 0: it turns down
		var d := minf(at[i], total - at[i])
		var half := h / 2.0
		if d < radius:
			half = h / 2.0 - radius + sqrt(maxf(0.0, radius * radius - (radius - d) * (radius - d)))
		# the outer edge of a turn goes round it in an arc; the inner edge takes
		# the direction over the longer stretch, or it would fold over itself
		var bend := before.angle_to(after)
		var steps := maxi(1, ceili(absf(bend) / 0.2))
		for k in steps:
			var exact := before.rotated(bend * (k + 0.5) / steps)
			top.append(center[i] + _across(exact if (side - half) * turn < 0.0 else around, side - half))
			bottom.append(center[i] + _across(exact if (side + half) * turn < 0.0 else around, side + half))
	return [top, bottom]

## A band's shape, worked out once and drawn many times.
class Band:
	var points := PackedVector2Array() # one edge's points, then the other's
	var outward := PackedVector2Array() # the way out of the band at each point
	var body := PackedInt32Array() # triangles between the edges
	## Triangles of a rim around the band, between its points and as many points
	## further out (numbered after them).
	var rim := PackedInt32Array()

## The shape of the band [method band_edges] gives for the same arguments.
static func make_band(curve: PackedVector2Array, side: float, h: float, radius: float) -> Band:
	var band := Band.new()
	var edges := band_edges(curve, side, h, radius)
	var n := edges[0].size()
	if n == 0:
		return band
	band.points = edges[0].duplicate()
	band.points.append_array(edges[1])
	for i in n - 1:
		band.body.append_array([i, i + 1, n + i, i + 1, n + i + 1, n + i])
	# once around the band, without the points that lie on the one before
	var ring := PackedInt32Array()
	var same := {} # such a point → the one it lies on
	for k in 2 * n:
		var p := k if k < n else 3 * n - 1 - k
		if not ring.is_empty() and band.points[p].is_equal_approx(band.points[ring[-1]]):
			same[p] = ring[-1]
		else:
			ring.append(p)
	band.outward.resize(2 * n)
	var m := ring.size()
	for i in m:
		var next := ring[(i + 1) % m]
		var along := band.points[next] - band.points[ring[i - 1]]
		band.outward[ring[i]] = Vector2(along.y, -along.x).normalized()
		band.rim.append_array([ring[i], next, 2 * n + ring[i], next, 2 * n + next, 2 * n + ring[i]])
	for p in same:
		band.outward[p] = band.outward[same[p]]
	return band

## What a note needs to be drawn with Wavy notes (see [member _bands]): kept from
## the last picture if nothing it depends on has changed, since working it out
## for every picture is too slow for a busy song.
func _band_for(tr: Song.Track, n: Song.Note, w: float, px_per_s: float, bend_px: float, note_h: float, radius: float) -> Array:
	var made_for := [tr.get_instance_id(), n.start, n.end, Song.note_starts_at(tr, n.end), w, px_per_s, bend_px, note_h, radius]
	var kept: Array = _bands.get(n, [])
	if not kept.is_empty() and kept[0] == made_for:
		return kept
	var curve := wavy_curve(tr, n.start, n.end, w, px_per_s, bend_px)
	if curve.is_empty():
		return [made_for, curve, null, null]
	return [made_for, curve, make_band(curve, 0.0, note_h, radius),
			make_band(trim_curve(curve, note_h * 0.22), -note_h * 0.26, note_h * 0.24, note_h * 0.12)]

## Draws [param band] in [param color], [param grow] px bigger all round, with a
## glow reaching [param glow_px] past it.
func _draw_band(band: Band, color: Color, grow := 0.0, glow_px := 0.0, glow := Color()) -> void:
	if band.points.is_empty():
		return
	var edge := _grown(band, grow)
	if glow_px > 0.0:
		_draw_rim(band, edge, band.rim, grow + glow_px, glow)
	_draw_rim(band, edge, band.body + band.rim, grow + 0.6, color) # with a smooth edge

static func _grown(band: Band, px: float) -> PackedVector2Array:
	if px == 0.0:
		return band.points
	var out := band.points.duplicate()
	for i in out.size():
		out[i] += band.outward[i] * px
	return out

## Draws [param triangles] of [param band] from [param edge], its points as drawn,
## out to [param reach] px past the band, where [param color] has faded to nothing.
func _draw_rim(band: Band, edge: PackedVector2Array, triangles: PackedInt32Array, reach: float, color: Color) -> void:
	var colors := PackedColorArray()
	colors.resize(edge.size())
	colors.fill(color)
	var faded := colors.duplicate()
	faded.fill(Color(color.r, color.g, color.b, 0.0))
	RenderingServer.canvas_item_add_triangle_array(get_canvas_item(), triangles, edge + _grown(band, reach), colors + faded)

## [param px] px across a line going [param dir]: down, for a level line.
static func _across(dir: Vector2, px: float) -> Vector2:
	return Vector2(-dir.y, dir.x) * px

## The point [param d] px along [param curve], whose points are [param lens] px along it.
static func _along(curve: PackedVector2Array, lens: PackedFloat32Array, d: float) -> Vector2:
	var i := clampi(lens.bsearch(d), 1, curve.size() - 1)
	var span := lens[i] - lens[i - 1]
	return curve[i - 1].lerp(curve[i], clampf((d - lens[i - 1]) / span, 0.0, 1.0)) if span > 0.0 else curve[i]
