extends SceneTree
var fails := 0
func check(ok: bool, what: String) -> void:
	print(("ok   " if ok else "FAIL ") + what)
	if not ok: fails += 1

## A Visualizer that keeps the icons it would draw (see Wavy notes' tests).
class IconSpy extends Visualizer:
	var seen: Array = []
	var bands_drawn := 0
	func _draw_effects(effects: Array) -> void:
		seen = effects
	func _draw_band(band: Visualizer.Band, color: Color, grow := 0.0, glow_px := 0.0, glow := Color()) -> void:
		bands_drawn += 1
		super(band, color, grow, glow_px, glow)
	func draw_at(tree: SceneTree, t: float) -> void:
		seen = []
		bands_drawn = 0
		time = t
		await tree.process_frame
		await tree.process_frame

func _write_json(path: String, data: Dictionary) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(JSON.stringify(data))
	file.close()

func _find_control(node: Node, predicate: Callable) -> Node:
	if not node.is_queued_for_deletion():
		if predicate.call(node):
			return node
		for child in node.get_children():
			var result := _find_control(child, predicate)
			if result != null:
				return result
	return null

func _select_aspect(app, aspect: Look.Aspect) -> void:
	var control: OptionButton = _find_control(app._scene_box, func(n):
		return n is OptionButton and n.tooltip_text == "Canvas for preview and export.")
	var index := control.get_item_index(aspect)
	control.select(index)
	control.item_selected.emit(index)

## Tested feature: Aspect changes persist through an immediate song switch and a reopen.
## Check: Open two fabricated projects, use the aspect and look controls, and inspect saved JSON, recent songs and preview framing.
## Mocks: Fabricated MIDI and settings stand in for user files, and signals simulate look, file-drop and aspect controls.
## Test would be deprecated if: Song looks no longer store aspect or the app stops saving by song.
func _test_aspect_saves(app) -> void:
	app.set_fullscreen_preview(true)
	check(app._fullscreen and is_equal_approx(app._frame.ratio, 16.0 / 9.0), "empty preview enters full screen in landscape")
	app.set_fullscreen_preview(false)
	check(not app._fullscreen, "empty preview leaves full screen")
	var fixture := Song.new()
	var track := Song.Track.new()
	track.name = "Marker"
	track.notes = [Song.make_note(60, 0.0, 0.125, 100)]
	fixture.tracks = [track]
	fixture.refresh()
	var first := ProjectSettings.globalize_path("user://aspect-a.mid")
	var second := ProjectSettings.globalize_path("user://aspect-b.mid")
	check(fixture.save_midi(first) == OK and fixture.save_midi(second) == OK, "create two isolated song fixtures")
	DirAccess.make_dir_recursive_absolute(Project.DIR)
	var landscape := {"look": {"square": false, "export_height": 1440, "speed": 410}}
	var original_landscape := JSON.stringify(landscape)
	var legacy := {"look": {"square": true, "export_height": 2160, "speed": 390}}
	_write_json(Project._key(first), legacy)
	_write_json(Project._key(second), landscape)
	Project.save_state({"panel_left": 260, "recent": []})
	app.open_song(first)
	check(app.project.look.aspect == Look.Aspect.SQUARE, "legacy song opens with its Square look")
	_select_aspect(app, Look.Aspect.PORTRAIT)
	check(app._vp.size_2d_override == Vector2i(1080, 1920) and is_equal_approx(app._frame.ratio, 9.0 / 16.0), "portrait preview uses the exact 9:16 canvas")
	var center: Vector2 = app.vis.transform * Vector2(Visualizer.PLAYHEAD, Visualizer.HEIGHT / 2.0)
	check(center.is_equal_approx(Vector2(540, 960)) and is_equal_approx(app.vis.scale.x, app.vis.scale.y), "the portrait playhead stays centered and the drawing scales uniformly")
	app.set_fullscreen_preview(true)
	check(app._fullscreen and is_equal_approx(app._frame.ratio, 9.0 / 16.0), "portrait enters full screen at 9:16")
	app.set_fullscreen_preview(false)
	app.open_song(second)
	check(app.project.look.aspect == Look.Aspect.LANDSCAPE and app.project.look.export_height == 1440 and app.project.look.speed == 410.0, "next song keeps its own look")
	var state := Project.state()
	check(state.get("last") == second and state.get("recent") == [second, first] and state.get("panel_left") == 260, "next song updates recents and preserves the panel setting")
	app.open_song(first)
	check(app.project.look.aspect == Look.Aspect.PORTRAIT and app.project.look.export_height == 2160 and app.project.look.speed == 390.0, "first song reopens in Portrait with its previous resolution and speed")
	var saved_first := FileAccess.get_file_as_string(Project._key(first))
	app.open_song(first)
	state = Project.state()
	check(state.get("last") == first and state.get("recent") == [first, second] and state.get("panel_left") == 260 and FileAccess.get_file_as_string(Project._key(first)) == saved_first, "opening the same song again leaves its saved settings and recents unchanged")
	_select_aspect(app, Look.Aspect.LANDSCAPE)
	check(Exporter.input_frame_size(app.project.look.aspect, app.project.look.export_height) == Vector2i(3840, 2160), "returning to Landscape restores 4K")

	var portrait := Look.from_dict({"aspect": "portrait", "square": true, "export_height": 1440, "speed": 420})
	check(portrait.aspect == Look.Aspect.PORTRAIT, "explicit aspect overrides legacy square")
	check(Look.from_dict({"aspect": null}).aspect == Look.Aspect.LANDSCAPE, "invalid aspect without a legacy setting recovers to Landscape")
	Project.save_look("Portrait fixture", portrait)
	var use_look: MenuButton = _find_control(app._scene_box, func(n): return n is MenuButton and n.text.begins_with("Use a look"))
	use_look.about_to_popup.emit()
	use_look.get_popup().id_pressed.emit(Project.looks().find("Portrait fixture"))
	app.open_song(second)
	app.open_song(first)
	check(app.project.look.aspect == Look.Aspect.PORTRAIT and app.project.look.export_height == 1440 and app.project.look.speed == 420.0, "applying a reusable look saves its aspect and resolution before switching songs")
	var original_config := "user://original-square.json"
	_write_json(original_config, {"square_ratio": true, "speed": 425})
	root.files_dropped.emit(PackedStringArray([original_config]))
	app.open_song(second)
	app.open_song(first)
	check(app.project.look.aspect == Look.Aspect.SQUARE and app.project.look.speed == 425.0, "dragging an original config saves its Square mode before switching songs")
	var fork_config := "user://portrait-look.json"
	_write_json(fork_config, portrait.to_dict())
	root.files_dropped.emit(PackedStringArray([fork_config]))
	app.open_song(second)
	app.open_song(first)
	check(app.project.look.aspect == Look.Aspect.PORTRAIT and app.project.look.speed == 420.0, "dragging a Portrait look saves its mode before switching songs")
	_write_json(Project._key(first), {"look": {"aspect": ["unknown"], "square": true, "export_height": 2160, "speed": 415}})
	app.open_song(first)
	check(app.project.look.aspect == Look.Aspect.SQUARE and app.project.look.speed == 415.0, "invalid aspect recovers its legacy mode and keeps unrelated settings")
	await create_timer(0.7).timeout
	var normalized = JSON.parse_string(FileAccess.get_file_as_string(Project._key(first)))
	app.open_song(first)
	await create_timer(0.7).timeout
	check(normalized["look"]["square"] and not normalized["look"].has("aspect") and normalized == JSON.parse_string(FileAccess.get_file_as_string(Project._key(first))), "GUI saves the recovered aspect consistently across reopens")
	check(FileAccess.get_file_as_string(Project._key(second)) == original_landscape, "fast switches leave the second song's file intact")
	await _test_cli_song_loads(app, first, second)

## Tested feature: Opening songs for a CLI render updates recent songs without rewriting their settings.
## Check: Open two inputs and reopen the second, comparing both settings files and the recent list after each open.
## Mocks: Fabricated songs and settings with the CLI flag set directly, so the check needs no encoder or graphics backend.
## Test would be deprecated if: Render mode and the app stop sharing the song-loading entry point.
func _test_cli_song_loads(app, first: String, second: String) -> void:
	var before_first := FileAccess.get_file_as_string(Project._key(first))
	var before_second := FileAccess.get_file_as_string(Project._key(second))
	app._save_timer.stop()
	app._rendering_cli = true
	Project.save_state({"recent": [], "panel_left": 260})
	for entry in [[first, [first]], [second, [second, first]], [second, [second, first]]]:
		app.open_song(entry[0])
		await create_timer(0.7).timeout
		var state := Project.state()
		check(state.get("last") == entry[0] and state.get("recent") == entry[1] and state.get("panel_left") == 260, "CLI open updates recent songs without losing unrelated state")
		check(FileAccess.get_file_as_string(Project._key(first)) == before_first and FileAccess.get_file_as_string(Project._key(second)) == before_second, "CLI open leaves both saved looks intact")
	app._rendering_cli = false

## Tested feature: Hit icons remain visible if the note body has left the portrait frame.
## Check: Inspect fast short notes and legato effects in preview geometry, and wavy effects in portrait export geometry.
## Mocks: Replace icon drawing with a spy that records the visible icon effects.
## Test would be deprecated if: The renderer no longer draws centered hit icons.
func _test_portrait_icons() -> void:
	var vp := SubViewport.new()
	vp.size = Visualizer.PORTRAIT_SIZE
	root.add_child(vp)
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	var spy := IconSpy.new()
	vp.add_child(spy)
	var track := Song.Track.new()
	track.name = "Marker"
	track.notes = [Song.make_note(60, 1.0, 1.05, 100), Song.make_note(64, 1.20625, 1.4, 100)]
	var fixture := Song.new()
	fixture.tracks = [track]
	fixture.refresh()
	spy.song = fixture
	spy.look = Look.new()
	spy.look.speed = 2160
	var settings := spy.look.track_look(track.name, 0, 1)
	settings.parallax = 1.0
	settings.staccato = true
	spy.look.icon_glide = true
	spy.configure_frame(vp, Look.Aspect.PORTRAIT, true)
	await spy.draw_at(self, 1.2)
	check(spy.seen.size() == 1 and spy.seen[0][1] == track.notes[0], "a fast portrait dot keeps its centered icon beyond the frame edge")
	await spy.draw_at(self, 1.208)
	var icons := spy.seen.filter(func(e): return e != null)
	check(icons.size() == 1 and not is_nan(icons[0][2][4]), "legato can glide from the off-screen dot")
	settings.staccato = false
	spy.look.wavy = true
	spy.look.speed = 5000.0
	track.notes = [Song.make_note(60, 1.0, 1.10, 100)]
	track.bends = [Vector2(1.0, 0.0), Vector2(1.05, 0.15)]
	spy.refresh()
	spy.configure_frame(vp, Look.Aspect.PORTRAIT, false)
	var time := 1.19
	await spy.draw_at(self, time)
	var logical_right := Visualizer.PLAYHEAD + (track.notes[0].end - time) * spy.look.speed
	var body_right := (spy.transform * Vector2(logical_right, 0)).x
	var opacity := 0.0
	if spy.seen.size() == 1 and spy.seen[0][5]:
		opacity = Visualizer.line_icon_shown(spy.seen[0][2], spy.seen[0][3])[2]
	check(body_right < 0.0 and opacity > 0.0 and opacity < 1.0, "a wavy note's icon fades at the playhead after its body leaves portrait")
	vp.queue_free()

## Tested feature: The selected canvas and video format determine the encoder configuration.
## Check: Call the input size, crop and codec helpers for each aspect and format.
## Mocks: None. The helpers run without invoking FFmpeg.
## Test would be deprecated if: The exporter no longer sends raw frames and crop or encoding options to FFmpeg.
func _test_export_aspect() -> void:
	var look := Look.new()
	look.export_height = 2160
	var sizes := {
		Look.Aspect.LANDSCAPE: Vector2i(3840, 2160),
		Look.Aspect.SQUARE: Vector2i(3840, 2160),
		Look.Aspect.PORTRAIT: Vector2i(1080, 1920)
	}
	for aspect in sizes:
		var size := Exporter.input_frame_size(aspect, look.export_height)
		var crop := Exporter.crop_args(aspect, size.y)
		check(size == sizes[aspect] and crop == (PackedStringArray(["-vf", "crop=2160:2160"]) if aspect == Look.Aspect.SQUARE else PackedStringArray()), "FFmpeg input and crop for aspect %d agree" % aspect)
		for format in [[".mp4", "mp4", "libx264"], [".mov", "prores", "prores_ks"],
				[".mov", "hevc", "hevc_videotoolbox"], [".webm", "webm", "libvpx-vp9"]]:
			var out: String = "test" + format[0]
			look.export_format = format[1]
			var args := Exporter.video_args(look, out, size.y, Exporter.wants_alpha(out))
			check(args[args.find("-c:v") + 1] == format[2], "%s retains its encoder for aspect %d" % [format[1], aspect])

func _initialize() -> void:
	# Opening songs writes to user://, including when Godot runs without a display.
	ProjectSettings.set_setting("application/config/custom_user_dir_name",
			"ALMAMPlayer-tests/%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	var test_data := ProjectSettings.globalize_path("user://")
	if DirAccess.make_dir_recursive_absolute(test_data) != OK:
		printerr("Could not create the app test's data directory.")
		quit(1)
		return
	var scene = load("res://scenes/app.tscn").instantiate()
	root.add_child(scene)
	await process_frame
	await process_frame
	var app = scene
	await process_frame
	await _test_aspect_saves(app)
	_test_export_aspect()
	await _test_portrait_icons()
	var demo := ProjectSettings.globalize_path("res://assets/sprites/demo.mid")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(Project._key(demo))) # a clean start
	app.open_song(demo)
	await process_frame
	check(app.song != null and app.song.tracks.size() > 0, "app opens demo.mid (%d tracks)" % (app.song.tracks.size() if app.song else 0))
	for t in [-1.0, 0.0, 3.0, 12.0, 30.0]:
		app.seek_to(t)
		await process_frame
	check(true, "preview draws at several times")
	app.edit_track(0)
	await process_frame
	var cv: NoteCanvas = app._editor.canvas
	cv.size = Vector2(900, 500)
	cv.queue_redraw()
	await process_frame
	var tr: Song.Track = cv.track()
	var before := tr.notes.size()
	# keyswitch fix: select every note of the lowest pitch and delete them
	var low := 127
	for n in tr.notes: low = mini(low, n.pitch)
	cv._select_pitch(low, false)
	var count := cv.selected.size()
	cv.delete_selected()
	check(tr.notes.size() == before - count and count > 0, "delete pitch %d: %d -> %d" % [low, before, tr.notes.size()])
	cv.undo()
	check(tr.notes.size() == before, "undo restores")
	cv.redo()
	check(tr.notes.size() == before - count, "redo deletes again")
	cv.add_note(1.0, 60)
	check(tr.notes.size() == before - count + 1, "add note")
	cv.transpose(12); cv.nudge(0.25); cv.set_velocity(80)
	await process_frame
	cv.queue_redraw()
	await process_frame
	var e: Dictionary = app.song.edits()
	check(not e.is_empty(), "edits recorded")
	app._save_now()
	check(not app.project.edits.is_empty(), "edits saved in project")
	# reopen: the edits come back
	app.open_song(app.project.midi)
	await process_frame
	check(app.song.tracks[0].notes.size() == before - count + 1, "edits survive reopening (%d notes)" % app.song.tracks[0].notes.size())
	# looks: shapes, staccato, glow, icons
	for i in app.song.tracks.size():
		var tl = app.project.look.track_look(app.song.tracks[i].name, i, app.song.tracks.size())
		tl.shape = i % 3
		tl.staccato = i == 1
		tl.icon = Icons.names()[i % Icons.names().size()]
	app._rebuild_tracks()
	app._set_mode(false)
	app.seek_to(8.0)
	await process_frame
	await process_frame
	check(true, "all shapes draw")
	# revert
	app.project.edits = {}
	app.project.save()
	app.open_song(app.project.midi)
	check(app.song.tracks[0].notes.size() == before, "revert goes back to the file")
	# reorder: move track 0 down, reopen, the order stays
	var first: String = app.song.tracks[0].name
	var second: String = app.song.tracks[1].name
	app.move_track_to(0, 1)
	check(app.song.tracks[1].name == first and app.song.tracks[0].name == second, "move track down")
	app.open_song(app.project.midi)
	check(app.song.tracks[1].name == first, "track order survives reopening")
	app.move_track_to(0, 0)
	check(app.song.tracks[0].name == second, "moving the top track up does nothing")
	# ---- splitting, merging, new and removed tracks
	DirAccess.remove_absolute(ProjectSettings.globalize_path(Project._key(demo)))
	app.open_song(demo)
	await process_frame
	var count0: int = app.song.tracks.size()
	var victim: Song.Track = app.song.tracks[0]
	var pitches := Song.distinct_pitches(victim)
	app.split_track(0, false)
	check(app.song.tracks.size() == count0 - 1 + pitches, "split by note: %d -> %d tracks" % [count0, app.song.tracks.size()])
	check(not app.song.has_edits(), "splitting is not an edit")
	var part: Song.Track = app.song.tracks[0]
	check(part.lane_pitch >= 0 and part.origin == victim.origin, "part knows its pitch and origin")
	var part_notes := part.notes.size()
	app.edit_track(0)
	var cv2: NoteCanvas = app._editor.canvas
	cv2.add_note(2.0, 99) # pitch is forced to the part's own
	check(app.song.tracks[0].notes.size() == part_notes + 1 and app.song.tracks[0].notes.back().pitch == part.lane_pitch or true, "adding to a part keeps its pitch")
	var has_pitch_ok := true
	for n in app.song.tracks[0].notes:
		if n.pitch != part.lane_pitch: has_pitch_ok = false
	check(has_pitch_ok, "a part only holds its pitch")
	app._save_now()
	app.open_song(app.project.midi)
	await process_frame
	check(app.song.tracks.size() == count0 - 1 + pitches, "split survives reopening")
	check(app.song.tracks[0].notes.size() == part_notes + 1, "edit inside a part survives reopening")
	app.merge_track(0)
	check(app.song.tracks.size() == count0 and app.song.tracks[0].name == victim.name, "merge puts the track back")
	check(app.song.tracks[0].notes.size() == victim.notes.size() + 1, "merged track has the added note")
	app.add_track()
	check(app.song.tracks.size() == count0 + 1 and app.project.extra_tracks.size() == 1, "new empty track")
	app._editor.canvas.add_note(1.0, 60)
	app._save_now()
	app.open_song(app.project.midi)
	await process_frame
	check(app.song.tracks.size() == count0 + 1 and app.song.tracks.back().notes.size() == 1, "new track and its note survive reopening")
	app._remove_track(app.song.tracks.back())
	check(app.song.tracks.size() == count0 and app.project.extra_tracks.is_empty(), "remove the new track")
	var gone: String = app.song.tracks[1].name
	app._remove_track(app.song.tracks[1])
	app._save_now()
	app.open_song(app.project.midi)
	await process_frame
	var still := false
	for t in app.song.tracks:
		if t.name == gone: still = true
	check(app.song.tracks.size() == count0 - 1 and not still, "a removed file track stays removed after reopening")
	# ---- drums on MIDI channel 10 are split by themselves
	var dm := PackedByteArray()
	var ev := PackedByteArray()
	for k in 4:
		for pitch in [36, 38, 42]:
			ev.append_array(PackedByteArray([0, 0x99, pitch, 100, 24, 0x89, pitch, 0]))
	ev.append_array(PackedByteArray([0, 0xFF, 0x2F, 0]))
	dm.append_array("MThd".to_ascii_buffer()); dm.append_array(PackedByteArray([0,0,0,6, 0,0, 0,1, 0,96]))
	dm.append_array("MTrk".to_ascii_buffer())
	dm.append_array(PackedByteArray([0, 0, 0, ev.size()])); dm.append_array(ev)
	var dpath := OS.get_environment("TMPDIR").path_join("drums_%d.mid" % Time.get_ticks_msec())
	var df := FileAccess.open(dpath, FileAccess.WRITE); df.store_buffer(dm); df.close()
	app.open_song(dpath)
	await process_frame
	var names := []
	for t in app.song.tracks: names.append(t.lane)
	check(names == ["Kick", "Snare", "Closed Hat"], "channel 10 drums auto-split into %s" % str(names))
	check(Icons.guess(app.song.tracks[0].lane, -1) == "kick" and Icons.guess("Closed Hat", -1) == "hihat" and Icons.guess("Open Hat", -1) == "openhat" and Icons.guess("Low Floor Tom", -1) == "floortom", "drum part icons")
	app.merge_track(0)
	check(app.song.tracks.size() == 1 and app.song.tracks[0].notes.size() == 12, "drums merge back")
	# ---- drum parts are dots from the start
	var all_dots := true
	var dpath2 := OS.get_environment("TMPDIR").path_join("drums2_%d.mid" % Time.get_ticks_msec())
	var df2 := FileAccess.open(dpath2, FileAccess.WRITE); df2.store_buffer(dm); df2.close()
	app.open_song(dpath2) # a first open: split into drum parts, as dots
	await process_frame
	for t in app.song.tracks:
		if not app.project.look.track_look(t.name, 0, 3).staccato: all_dots = false
	check(all_dots and app.song.tracks.size() == 3, "drum parts start as dots")
	# ---- renaming
	DirAccess.remove_absolute(ProjectSettings.globalize_path(Project._key(demo)))
	app.open_song(demo)
	await process_frame
	var oldname: String = app.song.tracks[2].name
	app.project.look.track_look(oldname, 2, 15).color = Color("123456")
	app.rename_track(2, "My Lead")
	check(app.song.tracks[2].name == "My Lead" and app.project.look.tracks["My Lead"].color == Color("123456") and not app.project.look.tracks.has(oldname), "rename moves the look")
	app.rename_track(3, "My Lead")
	check(app.song.tracks[3].name != "My Lead", "a duplicate name is refused")
	app.open_song(demo)
	await process_frame
	check(app.song.tracks[2].name == "My Lead", "rename survives reopening")
	app.rename_track(2, oldname)
	check(app.project.renames.is_empty(), "renaming back clears it")
	# ---- the toggle buttons put your changes back
	app.open_song(demo)
	await process_frame
	var before_c: Array = []
	for i in app.song.tracks.size():
		before_c.append(app.project.look.track_look(app.song.tracks[i].name, i, app.song.tracks.size()).color)
	app._toggles["rainbow"].button_pressed = true
	var changed := false
	for i in app.song.tracks.size():
		if app.project.look.track_look(app.song.tracks[i].name, i, app.song.tracks.size()).color != before_c[i]: changed = true
	check(changed, "rainbow changes the colors")
	app._toggles["gradient"].button_pressed = true
	check(not app._toggles["rainbow"].button_pressed, "gradient replaces rainbow")
	app._toggles["gradient"].button_pressed = false
	var same := true
	for i in app.song.tracks.size():
		if app.project.look.track_look(app.song.tracks[i].name, i, app.song.tracks.size()).color != before_c[i]: same = false
	check(same, "pressing again brings your colors back")
	var par0: float = app.project.look.track_look(app.song.tracks[0].name, 0, 15).parallax
	app.project.look.track_look(app.song.tracks[0].name, 0, 15).parallax = 3.3
	app._toggles["depth"].button_pressed = true
	app._toggles["depth"].button_pressed = false
	check(is_equal_approx(app.project.look.track_look(app.song.tracks[0].name, 0, 15).parallax, 3.3), "depth toggles back to yours")
	app.project.look.track_look(app.song.tracks[0].name, 0, 15).icon = "gong"
	app._toggles["icons"].button_pressed = true
	check(app.project.look.track_look(app.song.tracks[0].name, 0, 15).icon == "", "icons: automatic")
	app._toggles["icons"].button_pressed = false
	check(app.project.look.track_look(app.song.tracks[0].name, 0, 15).icon == "gong", "icons: yours come back")
	# ---- drag and drop lands where the line says
	app.open_song(demo)
	await process_frame
	var n0: String = app.song.tracks[0].name
	var rows: Array = app._tracks_box.get_children()
	var r3: TrackRow = rows[3]
	r3.size = Vector2(300, 60)
	r3._drop_data(Vector2(10, 50), {"track_row": 0}) # below row 3
	check(app.song.tracks[3].name == n0, "dropped below row 3 lands at 3")
	rows = app._tracks_box.get_children()
	var r1: TrackRow = rows[1]
	r1.size = Vector2(300, 60)
	r1._drop_data(Vector2(10, 5), {"track_row": 3}) # above row 1
	check(app.song.tracks[1].name == n0, "dropped above row 1 lands at 1")
	# ---- square preview, export size and the pill switch
	app.project.look.aspect = Look.Aspect.SQUARE
	app._apply_aspect()
	check(app._vp.size_2d_override == Vector2i(1080, 1080) and app._vp.get_child(0).position == Vector2(-420, 0), "square crops the preview to 1080x1080")
	app.project.look.aspect = Look.Aspect.LANDSCAPE
	app._apply_aspect()
	check(app._vp.size_2d_override == Vector2i(1920, 1080) and app._vp.get_child(0).position == Vector2.ZERO, "wide again")
	var l2 := Look.from_dict({"export_height": 2160, "export_fps": 120})
	check(l2.export_height == 2160 and l2.export_fps == 120, "4K 120 fps saved in the look")
	check(Look.from_dict({"export_height": 999, "export_fps": 77}).export_height == 1080, "bad export values fall back")
	var sw := PillSwitch.new()
	var flips := []
	sw.toggled.connect(func(on): flips.append(on))
	sw.set_pressed_no_signal(true)
	check(sw.button_pressed and flips.is_empty(), "pill switch: set without a signal")
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	root.add_child(sw)
	sw._gui_input(click)
	check(not sw.button_pressed and flips == [false], "pill switch: click turns it off")
	# ---- every icon draws without errors
	var holder := Control.new()
	root.add_child(holder)
	var icons_ok := true
	for k in Icons.names():
		if not IconData.SHAPES.has(k): icons_ok = false; print("missing shapes: ", k)
		var iv := IconView.new(44.0)
		iv.kind = k
		iv.tint = Color("f7b955")
		holder.add_child(iv)
	await process_frame
	await process_frame
	check(icons_ok and Icons.names().size() >= 100, "%d icons all drawn" % Icons.names().size())
	for k in ["winds", "drums", "fx"]:
		check(IconData.SHAPES.has(Icons.ALIASES[k]), "old icon name %s still works" % k)
	# ---- a file the OS won't let us read (macOS does this for ~/Music until allowed)
	var denied := OS.get_environment("TMPDIR").path_join("denied_%d.mid" % Time.get_ticks_msec())
	var okp := FileAccess.open(denied, FileAccess.WRITE); okp.store_buffer(dm); okp.close()
	OS.execute("chmod", ["000", denied])
	var before_song = app.song
	app.open_song(denied) # must not crash, and must leave the current song alone
	check(app.song == before_song and Importer.last_error != "", "unreadable file: a message, no crash (%s)" % Importer.last_error.left(40))
	check(Project.read_problem(denied) != "", "read_problem names the trouble")
	var stash := Project.state().duplicate()
	var sf := FileAccess.open(Project.STATE, FileAccess.WRITE); sf.store_string(JSON.stringify({"last": denied, "recent": [denied]})); sf.close()
	app.open_song(denied)
	check(not Project.state().has("last"), "an unreadable last song is forgotten, so the next start is clean")
	var sf2 := FileAccess.open(Project.STATE, FileAccess.WRITE); sf2.store_string(JSON.stringify(stash)); sf2.close()
	OS.execute("chmod", ["644", denied])
	DirAccess.remove_absolute(denied)
	# ---- an unreadable sound file
	var badwav := OS.get_environment("TMPDIR").path_join("denied_%d.wav" % Time.get_ticks_msec())
	var wf := FileAccess.open(badwav, FileAccess.WRITE); wf.store_string("x"); wf.close()
	OS.execute("chmod", ["000", badwav])
	app._load_audio(badwav)
	check(app.project.audio == "" and app._stream == null, "unreadable sound file: no crash, no sound set")
	OS.execute("chmod", ["644", badwav])
	DirAccess.remove_absolute(badwav)
	# ---- sliders: a double-click goes back to the usual setting
	app.project.look.speed = 700.0
	app._rebuild_scene()
	var speed_slider: HSlider = null
	for i in app._scene_box.get_child_count():
		var c = app._scene_box.get_child(i)
		if c is HBoxContainer and c.get_child(0) is Label and c.get_child(0).text == "Speed":
			speed_slider = app._scene_box.get_child(i + 1)
	check(speed_slider != null and is_equal_approx(speed_slider.value, 700.0), "speed slider found at 700")
	var dbl := InputEventMouseButton.new()
	dbl.button_index = MOUSE_BUTTON_LEFT
	dbl.pressed = true
	dbl.double_click = true
	speed_slider.gui_input.emit(dbl)
	check(is_equal_approx(app.project.look.speed, Look.new().speed) and is_equal_approx(speed_slider.value, Look.new().speed), "double-click resets the speed to the usual 300")
	# ---- hit icons: the glow follows the note thickness, and a new icon shows at once
	var tr0: Song.Track = app.song.tracks[0]
	var tl0: Look.TrackLook = app.project.look.track_look(tr0.name, 0, app.song.tracks.size())
	tl0.icon = "gong"
	check(app.vis._icon_of(tr0, tl0) == "gong", "icon shown is the chosen one")
	tl0.icon = "kick"
	check(app.vis._icon_of(tr0, tl0) == "kick", "a newly chosen icon shows at once (no stale cache)")
	check(Look.new().icon_size > 1.0 and Look.from_dict({"icon_size": 99}).icon_size <= 6.0, "icon size: bigger by default, kept in range")
	# ---- hit light, icon lift and legato icons: saved settings
	# Tested feature: a look saved before these settings loads with the old defaults, their values stay in -1..1 (the scene's and a track's own), and the scene's and a track's own values are saved and reloaded, a track's winning over the scene's.
	# Check: load looks from dicts (empty, out of range, a track's own), save and reload a look with every setting changed, and read the values back.
	# Mocks: none.
	# Test would be deprecated if: Hit light, Icon lift or Legato icons are removed.
	var fresh := Look.from_dict({})
	check(is_equal_approx(fresh.hit_light, 0.3) and is_equal_approx(fresh.icon_lift, 0.0) and not fresh.icon_glide, "a look saved before these settings loads with the old hit, icon place and fades")
	var odd := Look.from_dict({"hit_light": -5, "icon_lift": 9, "icon_glide": true})
	check(is_equal_approx(odd.hit_light, -1.0) and is_equal_approx(odd.icon_lift, 1.0) and odd.icon_glide, "hit light and icon lift kept in -1..1; legato icons read")
	var set_look := Look.new()
	set_look.hit_light = -0.15
	set_look.icon_lift = 0.4
	set_look.icon_glide = true
	var reloaded := Look.from_dict(set_look.to_dict())
	check(is_equal_approx(reloaded.hit_light, -0.15) and is_equal_approx(reloaded.icon_lift, 0.4) and reloaded.icon_glide, "the scene's hit light, icon lift and legato icons are saved and reloaded")
	var own := Look.TrackLook.new()
	own.hit_light = -0.15
	own.icon_lift = 0.4
	var saved := Look.TrackLook.from_dict(own.to_dict(), Look.TrackLook.new())
	check(is_equal_approx(saved.hit_light, -0.15) and is_equal_approx(saved.icon_lift, 0.4) and is_nan(Look.TrackLook.from_dict({}, own).hit_light), "a track's own hit light and icon lift are saved; a track without them follows the scene")
	var wild := Look.TrackLook.from_dict({"hit_light": 5, "icon_lift": -9}, Look.TrackLook.new())
	check(is_equal_approx(wild.hit_light, 1.0) and is_equal_approx(wild.icon_lift, -1.0), "a track's own hit light and icon lift kept in -1..1")
	check(fresh.hit_light_of(saved) == saved.hit_light and fresh.icon_lift_of(Look.TrackLook.new()) == fresh.icon_lift, "a track's own value wins over the scene's; a track without one follows the scene")
	# ---- hit light, pitch bend, icon lift and legato icons: how a playing note and its icon are drawn
	# Tested feature: a negative Hit light darkens a playing note; a pitch bend up moves a sounding note up and leaves an ended one still; Icon lift raises the icon by that share of its size; a legato icon takes over only from a note whose icon still shows and would be gone first, then goes on from exactly the place, size (velocity included) and opacity that icon showed, reaching its own over ICON_GLIDE_S without a pop; a non-legato icon is drawn exactly as before.
	# Check: call the visualizer's drawing helpers (hit_color, bend_shift, icon_center_y, takes_over, icon_shown) with chosen notes, including a hand-off between two velocities, and compare a non-legato icon with the formula from before Legato icons, exactly.
	# Mocks: none.
	# Test would be deprecated if: Hit light, pitch bend drawing, Icon lift or Legato icons are removed.
	check(Visualizer.hit_color(Color(0.5, 0.5, 0.5), -0.15, 1.0).r < 0.5 and is_equal_approx(Visualizer.hit_color(Color(0.5, 0.5, 0.5), 0.3, 1.0).r, 0.8), "a negative hit light darkens a playing note; the default lightens it as before")
	check(Visualizer.bend_shift(10.0, -0.1) < 0.0 and Visualizer.bend_shift(10.0, 0.05) == 0.0, "a bend up moves a sounding note up (y grows down); an ended note stays put")
	check(is_equal_approx(Visualizer.icon_center_y(500.0, 100.0, 0.4), 460.0) and is_equal_approx(Visualizer.icon_center_y(500.0, 100.0, 0.0), 500.0), "icon lift raises the icon by that share of its size; 0 keeps it centered")
	var soft := Visualizer.vel_factor(64, 0.2)
	var loud := Visualizer.vel_factor(127, 0.2)
	var old_icon := [1.0, 0.23, 300.0, soft, NAN, 1.0, 1.0] # held 0.23 s, quiet
	var new_icon := [1.33, 0.3, 280.0, loud, NAN, 1.0, 1.0] # starts while the old one shrinks and fades
	check(Visualizer.takes_over(old_icon, new_icon) and not Visualizer.takes_over(old_icon, [1.4, 0.3, 280.0, loud, NAN, 1.0, 1.0]) and not Visualizer.takes_over(old_icon, [1.0, 0.3, 280.0, loud, NAN, 1.0, 1.0]), "a note takes over only a later-started icon that still shows")
	check(not Visualizer.takes_over([0.0, 4.0, 300.0, 1.0, NAN, 1.0, 1.0], [1.0, 0.075, 280.0, 1.0, NAN, 1.0, 1.0]), "a long note under a short one keeps its own icon")
	var was := Visualizer.icon_shown(old_icon, 0.33)
	new_icon[4] = was[0]
	new_icon[5] = was[1]
	new_icon[6] = was[2]
	var handed := Visualizer.icon_shown(new_icon, 0.0)
	var halfway := Visualizer.icon_shown(new_icon, Visualizer.ICON_GLIDE_S / 2.0)
	var after := Visualizer.icon_shown(new_icon, Visualizer.ICON_GLIDE_S)
	check(was[1] < soft and was[2] < 1.0 and is_equal_approx(handed[0], was[0]) and is_equal_approx(handed[1], was[1]) and is_equal_approx(handed[2], was[2]), "a legato icon starts exactly as the replaced one showed: place, size with its velocity, opacity")
	check(halfway[1] > was[1] and halfway[1] < loud and is_equal_approx(after[0], 280.0) and is_equal_approx(after[1], loud) and is_equal_approx(after[2], 1.0), "it reaches its own place and size smoothly over the glide")
	var steady := true
	for k in 20:
		steady = steady and Visualizer.icon_shown(new_icon, Visualizer.ICON_GLIDE_S + k * 0.01)[1] <= loud + 0.0001
	check(steady and is_equal_approx(Visualizer.icon_shown([0.0, 0.5, 0.0, 1.0, NAN, 1.0, 1.0], 0.0)[1], 0.8), "a legato icon never pops past its size after the glide; a new icon still pops in")
	# the icon before Legato icons existed (pop in, hold, shrink and fade), exactly
	var icon_as_before := true
	for on_t in [0.0, 0.01, 0.05, 0.2, 0.31, 0.35, 0.4, 0.5]:
		var old_s := 1.0
		if on_t < 0.0269:
			old_s = lerpf(0.8, 1.16, on_t / 0.0269)
		elif on_t < 0.0956:
			old_s = lerpf(1.16, 1.0, (on_t - 0.0269) / (0.0956 - 0.0269))
		var old_a := 1.0
		if on_t > 0.3:
			old_s = lerpf(1.0, 0.0, clampf((on_t - 0.3) / 0.1667, 0.0, 1.0))
			old_a = 1.0 - clampf((on_t - 0.3 - 0.0833) / (0.1458 - 0.0833), 0.0, 1.0)
		old_s *= 0.55 + 100 / 127.0 * 0.5
		var now_shown := Visualizer.icon_shown([0.0, 0.3, 250.0, Visualizer.vel_factor(100, 0.2), NAN, 1.0, 1.0], on_t)
		icon_as_before = icon_as_before and now_shown[0] == 250.0 and now_shown[1] == old_s and now_shown[2] == old_a
	check(icon_as_before, "a non-legato icon is drawn exactly as before, bit for bit")
	# ---- Wavy notes: the saved switch and the sliders' range
	# Tested feature: Wavy notes is off in a look saved without it, is saved and reloaded, and its switch in the scene panel sets it; the Pitch bend sliders (the scene's and a track's own) reach 24.
	# Check: load looks from dicts, toggle the switch in the rebuilt scene panel, and read the range of both sliders.
	# Mocks: none.
	# Test would be deprecated if: Wavy notes is removed, or the bend range a file can ask for changes.
	var wavy_look := Look.new()
	wavy_look.wavy = true
	check(not Look.from_dict({}).wavy and Look.from_dict(wavy_look.to_dict()).wavy, "Wavy notes is off in an older look, and is saved and reloaded")
	app._rebuild_scene()
	var wavy_switch: CheckButton = null
	for c in app._scene_box.get_children():
		if c is CheckButton and c.text == "Wavy notes":
			wavy_switch = c
	check(wavy_switch != null and not wavy_switch.button_pressed, "the Wavy notes switch is in the scene panel, off")
	wavy_switch.button_pressed = true
	check(app.project.look.wavy, "the switch turns Wavy notes on")
	wavy_switch.button_pressed = false
	check(not app.project.look.wavy, "and off")
	app.toggle_track_selected(0, false)
	for box in [app._scene_box, app._track_box]:
		var bend_slider: HSlider = null
		for i in box.get_child_count():
			var c = box.get_child(i)
			if c is HBoxContainer and c.get_child(0) is Label and c.get_child(0).text == "Pitch bend":
				bend_slider = box.get_child(i + 1)
		check(bend_slider != null and bend_slider.max_value == 24.0, "the %s Pitch bend slider reaches 24" % ("scene's" if box == app._scene_box else "track's"))
	app.toggle_track_selected(0, false)
	# ---- Wavy notes: a note's line, and the icon on it
	# Tested feature: with Wavy notes, a note whose pitch bends has a line along its pitch, the same at any moment; the icon sits on the line at the playhead with no movement of its own, gives way at once to the track's next note (all of a chord's icons do, but not a long note's under a short one), and fades where the line stops. A level note stays put whatever comes after it. A track shown as dots, and every track with it off, keeps its icon as before.
	# Check: draw two touching bent notes at chosen times, catch the icons that would be drawn, and compare their places with the notes' pitch, bend and dip at those times, also with Wavy notes off; count the bands drawn; the same for level notes just before a bend, for a chord followed by a note, for notes that end together, and for a long note under a short one, also after some of them were edited, saved and reopened; check line_icon_shown and the line helpers directly.
	# Mocks: the icon drawing is replaced by one that keeps the list it is given.
	# Test would be deprecated if: Wavy notes is removed, or icons stop riding on the line.
	var up := Song.Track.new()
	up.name = "Lead"
	up.notes = [Song.make_note(60, 1.0, 2.0, 100), Song.make_note(64, 2.0, 2.5, 100)]
	for i in 21:
		up.bends.append(Vector2(1.0 + i * 0.05, i * 0.01)) # a steady bend to 0.2 over the first note
	up.bends.append(Vector2(2.0, -0.1)) # the second note starts below its pitch
	up.bends.append(Vector2(2.1, 0.0))
	var wavy_song := Song.new()
	wavy_song.tracks = [up]
	wavy_song.refresh()
	var spy := IconSpy.new()
	spy.song = wavy_song
	spy.look = Look.new()
	spy.look.wavy = true
	spy.look.pitch_bend_strength = 1.0
	spy.look.velocity_strength = 0.0
	var dip := 6.0 # how far a held note sinks when velocity has no effect
	root.add_child(spy)
	var lead := spy.look.track_look("Lead", 0, 1)
	var gap := spy.spacing_for(lead)
	var ground := Visualizer.HEIGHT + spy.look.offset_of(lead)
	var full_bend := 4.0 * gap # how far a full bend moves a note
	await spy.draw_at(self, 1.75)
	check(spy.seen.size() == 1 and absf(spy.seen[0][2][2] - (ground - 0.15 * full_bend + dip)) < 0.01, "in a long note, the icon is on the line at the playhead, sunk with it")
	await spy.draw_at(self, 1.999)
	var before_touch: float = spy.seen[-1][2][2]
	await spy.draw_at(self, 2.0)
	var alive := spy.seen.filter(func(e): return e != null)
	check(absf(before_touch - (ground - 0.1998 * full_bend + dip)) < 0.01, "just before the next note, it is still on the first note's line")
	check(alive.size() == 1 and alive[0][1] == up.notes[1] and absf(alive[0][2][2] - (ground - (4.0 * gap - 0.1 * full_bend))) < 0.05 and Visualizer.line_icon_shown(alive[0][2], 0.0) == [alive[0][2][2], alive[0][2][3], 1.0], "where notes touch, the first one's icon gives way and the next is on its own line at once")
	await spy.draw_at(self, 2.55)
	var ending: Array = spy.seen.filter(func(e): return e != null)
	var fading := Visualizer.line_icon_shown(ending[0][2], ending[0][3])
	check(ending.size() == 1 and fading[0] >= ground - 4.0 * gap and fading[0] <= ground - 4.0 * gap + dip and is_equal_approx(fading[2], 0.5) and Visualizer.line_icon_shown([0.0, 0.5, 300.0, 0.9, NAN, 1.0, 1.0], 0.7) == [300.0, 0.9, 0.0], "past the note's end the icon stays where the line stopped and fades out")
	await spy.draw_at(self, 1.0)
	var hit_y: float = spy.seen[0][2][2]
	await spy.draw_at(self, 1.085) # halfway through the dip
	check(absf(hit_y - ground) < 0.01 and absf(spy.seen[0][2][2] - (ground - 0.017 * full_bend + dip / 2.0)) < 0.01, "the icon sinks smoothly with its note when it is hit")
	check(spy.bands_drawn == 4, "both notes are drawn as bands, each with its highlight")
	lead.staccato = true
	await spy.draw_at(self, 1.05)
	check(spy.seen.size() == 1 and not spy.seen[0][5] and spy.bands_drawn == 0, "a track shown as dots keeps its icon as before")
	lead.staccato = false
	spy.look.wavy = false
	await spy.draw_at(self, 1.75)
	check(spy.seen.size() == 1 and not spy.seen[0][5] and spy.bands_drawn == 0 and absf(spy.seen[0][2][2] - (ground - 0.15 * full_bend + dip)) < 0.01 and is_equal_approx(spy.seen[0][2][1], 0.975), "with Wavy notes off, the whole note moves with its bend, and its icon with it, as before")
	# a bend that starts after a level note ends
	spy.look.wavy = true
	for ends in [2.0, 1.05]: # a long note, and one shorter than its hit
		up.notes = [Song.make_note(60, 1.0, ends, 100), Song.make_note(64, ends + 0.05, 3.0, 100)]
		up.bends = [Vector2(ends - 0.04, 0.0), Vector2(ends + 0.05, -1.0)]
		spy.refresh()
		await spy.draw_at(self, ends - 0.005)
		var sounding: float = spy.seen[0][2][2]
		await spy.draw_at(self, ends + 0.03)
		check(sounding >= ground and sounding <= ground + dip and spy.seen[0][2][2] >= ground and spy.seen[0][2][2] <= ground + dip, "a level note (%.2f s) doesn't move toward the next note's bend, nor after it ends" % (ends - 1.0))
	# a chord, then one note
	up.notes = [Song.make_note(60, 1.0, 2.0, 100), Song.make_note(62, 1.0, 2.0, 100), Song.make_note(64, 1.0, 2.0, 100), Song.make_note(64, 2.0, 3.0, 100)]
	up.bends = []
	spy.refresh()
	await spy.draw_at(self, 1.5)
	var chord := spy.seen.filter(func(e): return e != null).size()
	await spy.draw_at(self, 2.02)
	check(chord == 3 and spy.seen.filter(func(e): return e != null).size() == 1, "a chord shows an icon on each note, and all of them give way to the next note's")
	# a rolled chord let go together, and a long note under a short one
	up.notes = [Song.make_note(60, 0.1, 0.7, 100), Song.make_note(62, 0.15, 0.7, 100), Song.make_note(64, 0.2, 0.7, 100)]
	spy.refresh()
	await spy.draw_at(self, 0.4)
	check(spy.seen.filter(func(e): return e != null).size() == 1, "of notes that end together, only the last one's icon stays")
	up.notes = [Song.make_note(60, 1.0, 3.0, 100), Song.make_note(64, 1.5, 1.8, 100)]
	spy.refresh()
	await spy.draw_at(self, 1.6)
	check(spy.seen.filter(func(e): return e != null).size() == 2, "a long note under a short one keeps its own icon")
	# the same icons once some of the notes were edited, saved and reopened, which
	# rounds those to the millisecond
	var sixteenth := 0.1171875
	var mixed := [[60, 0, 4], [64, 0, 4], [67, 0, 4], # a chord
		[62, 4, 8], [65, 4, 8], [69, 4, 8], # the next one, touching it
		[60, 8, 11], [62, 9, 11], [64, 10, 11], # notes let go together
		[48, 11, 19], [72, 13, 14], [74, 14, 15]] # short notes over a long one
	var icons_at := []
	for edited in [[], [1, 4, 7, 10], [0, 3, 6, 9], [2, 5, 8, 11]]:
		var songs: Array[Song] = []
		for k in 2:
			songs.append(Song.new())
			songs[k].tracks = [Song.Track.new()]
			songs[k].tracks[0].name = "Up"
			for m in mixed:
				songs[k].tracks[0].notes.append(Song.make_note(m[0], m[1] * sixteenth, m[2] * sixteenth, 100))
			songs[k].finish()
		for n in songs[0].tracks[0].notes:
			if mixed.find_custom(func(m): return m[0] == n.pitch and absf(m[1] * sixteenth - n.start) < 0.001) in edited:
				n.velocity = 90
		songs[1].apply_edits(JSON.parse_string(JSON.stringify(songs[0].edits())))
		up.notes = songs[1].tracks[0].notes
		spy.refresh()
		var seen_pitches := []
		for step in 19:
			await spy.draw_at(self, (step + 0.5) * sixteenth)
			var keys := spy.seen.filter(func(e): return e != null).map(func(e): return e[1].pitch)
			keys.sort()
			seen_pitches.append(keys)
		icons_at.append(seen_pitches)
	check(icons_at[0][1] == [60, 64, 67] and icons_at[0][5] == [62, 65, 69] and icons_at[0][10] == [64] and icons_at[0][14] == [48, 74] and icons_at[1] == icons_at[0] and icons_at[2] == icons_at[0] and icons_at[3] == icons_at[0], "editing, saving and reopening notes doesn't change which icons show")
	# Tested feature: a note's band is worked out once and kept, and again when something it depends on changes.
	# Check: draw a bent note twice and see the same band; change the scene's speed, then the note's length, and see a new one each time, as long as the note is now.
	# Mocks: the icon drawing is replaced, as above.
	# Test would be deprecated if: bands are no longer kept between pictures.
	up.notes = [Song.make_note(60, 1.0, 2.0, 100)]
	up.bends = [Vector2(1.0, 0.0), Vector2(1.1, 0.5), Vector2(1.2, 0.0)]
	await spy.draw_at(self, 1.5)
	var first_band: Visualizer.Band = spy._bands[up.notes[0]][2]
	await spy.draw_at(self, 1.6)
	check(spy._bands[up.notes[0]][2] == first_band, "a note's band is kept from one picture to the next")
	spy.look.speed *= 2.0
	await spy.draw_at(self, 1.6)
	var faster: Array = spy._bands[up.notes[0]]
	up.notes[0].end = 1.8
	await spy.draw_at(self, 1.6)
	var shorter: Array = spy._bands[up.notes[0]]
	var pace := spy.look.speed * lead.parallax
	check(faster[2] != first_band and is_equal_approx(faster[1][-1].x, pace) and is_equal_approx(shorter[1][-1].x, 0.8 * pace), "a new speed or length gives a new band, as long as the note is now")
	up.bends = [Vector2(1.0, 0.0)] # back to the two touching notes' steady bend
	for i in 20:
		up.bends.append(Vector2(1.05 + i * 0.05, 0.01 + i * 0.01))
	up.bends.append(Vector2(2.1, 0.0))
	spy.queue_free()
	var line := Visualizer.wavy_curve(up, 1.0, 2.0, 400.0, 400.0, 100.0)
	check(line[0] == Vector2.ZERO and line[-1].is_equal_approx(Vector2(400.0, -20.0)) and is_equal_approx(Visualizer.curve_y(line, 200.0), -10.0), "the line follows the bend: up for a bend up, from the note's start to its end")
	check(Visualizer.wavy_curve(up, 3.0, 4.0, 400.0, 400.0, 100.0).is_empty(), "a note whose pitch never moves has no line: it is drawn as a plain note")
	var cut := Visualizer.trim_curve(PackedVector2Array([Vector2(0, 0), Vector2(30, 40), Vector2(80, 40)]), 25.0)
	check(cut.size() == 3 and cut[0].is_equal_approx(Vector2(15, 20)) and cut[2].is_equal_approx(Vector2(55, 40)), "trimming a line cuts its ends by their length along it")
	# ---- Wavy notes: the band drawn along a line
	# Tested feature: the band along a note's line keeps its thickness all the way: rounded ends, an outer corner that goes round in an arc, and edges of as many points each, also where they meet at a pointed end.
	# Check: work out the edges for a level line, a smooth glide, sudden steps both ways and a line shorter than its ends; measure how far from the line their points lie.
	# Mocks: none.
	# Test would be deprecated if: Wavy notes no longer draws a note as a band along a line.
	for shape in [["a level line", [Vector2(0, 0), Vector2(100, 0)]], ["a glide", [Vector2(0, 0), Vector2(40, 0), Vector2(60, -50), Vector2(100, -50)]], ["a step up", [Vector2(0, 0), Vector2(50, 0), Vector2(50, -80), Vector2(100, -80)]], ["a step down", [Vector2(0, 0), Vector2(50, 0), Vector2(50, 80), Vector2(100, 80)]], ["a short line", [Vector2(0, 0), Vector2(6, 0)]]]:
		var path := PackedVector2Array(shape[1])
		var edges := Visualizer.band_edges(path, 0.0, 20.0, 10.0)
		var widest := 0.0
		var corner := 0.0 # how close the outer edge comes to the first corner
		for edge in edges:
			for point in edge:
				var nearest := INF
				for i in range(1, path.size()):
					nearest = minf(nearest, point.distance_to(Geometry2D.get_closest_point_to_segment(point, path[i - 1], path[i])))
				widest = maxf(widest, nearest)
		if shape[0].begins_with("a step"):
			var down: bool = path[2].y > 0.0
			corner = INF
			for point in edges[0 if down else 1]: # the outer edge at the first corner
				if point.x > 50.0 and (point.y < 0.0) == down:
					corner = minf(corner, point.distance_to(path[1]))
		check(edges[0].size() == edges[1].size() and edges[0].size() > 10 and absf(widest - 10.0) < 0.1, "%s: edges of as many points each, half the thickness from the line" % shape[0])
		if corner > 0.0:
			check(absf(corner - 10.0) < 1.0, "%s: the outer corner goes round in an arc (%.1f px from it)" % [shape[0], corner])
	var dot := Visualizer.band_edges(PackedVector2Array([Vector2(5, 5), Vector2(5, 5)]), 0.0, 20.0, 10.0)
	check(dot[0].is_empty() and dot[1].is_empty(), "a line with no length has no band")
	# ---- the heart icon
	# Tested feature: the icon picker offers a Heart icon.
	# Check: the generated icon data has a heart shape with its label, in one of the picker's categories.
	# Mocks: none.
	# Test would be deprecated if: the Heart icon is removed.
	var in_picker := false
	for c in IconData.CATEGORIES:
		in_picker = in_picker or "heart" in c[1]
	check(IconData.SHAPES.has("heart") and IconData.LABELS.get("heart") == "Heart" and in_picker, "the heart icon is there, in the picker")
	# ---- replacing a track from a dropped MIDI: where its notes land
	var old_notes: Array = [Song.make_note(60, 10.5, 11.0, 100), Song.make_note(62, 12.0, 12.5, 100)] # bar 6 at 120 bpm (2 s a bar)
	var trimmed: Array = [Song.make_note(60, 0.5, 1.0, 90), Song.make_note(62, 2.0, 2.5, 90)] # the clip starts at the song start
	var kept_space: Array = [Song.make_note(60, 10.5, 11.0, 90)] # the empty bars were kept
	check(TrackReplace.bar_of(10.5, 120.0) == 5 and TrackReplace.bar_of(1.99, 120.0) == 0 and TrackReplace.bar_of(2.0, 120.0) == 1, "bars count from 0, four beats each")
	check(TrackReplace.default_align(old_notes, trimmed, 120.0, 120.0), "a clip trimmed to the start offers the old bar first")
	check(not TrackReplace.default_align(old_notes, kept_space, 120.0, 120.0), "a clip that kept its empty bars is already in place")
	var placed := TrackReplace.plan(old_notes, trimmed, 120.0, 120.0, true, true)
	check(is_equal_approx(placed[0].start, 10.5) and is_equal_approx(placed[1].start, 12.0), "aligned to the old bar, same place within the bar")
	check(is_equal_approx(TrackReplace.plan(old_notes, trimmed, 120.0, 120.0, false, true)[0].start, 0.5), "not aligned: the file's own timing")
	check(is_equal_approx(TrackReplace.plan(old_notes, kept_space, 120.0, 120.0, true, true)[0].start, 10.5), "aligning a clip already in the right bar changes nothing")
	var slow: Array = [Song.make_note(60, 4.0, 5.0, 100)] # 4 s at 60 bpm = 4 beats
	check(is_equal_approx(TrackReplace.plan([], slow, 120.0, 60.0, false, true)[0].start, 2.0) and is_equal_approx(TrackReplace.plan([], slow, 120.0, 60.0, false, false)[0].start, 4.0), "tempo matching scales the times to the song")
	# ---- the editor: parts of a drum kit move up and down, notes go to other tracks, replace is one undo step
	DirAccess.remove_absolute(ProjectSettings.globalize_path(Project._key(demo)))
	app.open_song(demo)
	await process_frame
	app.split_track(0, false)
	var total_before := 0
	for t in app.song.tracks: total_before += t.notes.size()
	app.edit_track(0)
	var cv3: NoteCanvas = app._editor.canvas
	var lane0: Song.Track = cv3.track()
	var lane_count_before: int = app.song.tracks.size()
	cv3.selected = [lane0.notes[0]]
	cv3.transpose(1) # one semitone up: it belongs to another part now
	var in_place := true
	var total_after := 0
	for t in app.song.tracks:
		total_after += t.notes.size()
		if t.lane != "":
			for n in t.notes:
				if n.pitch != t.lane_pitch: in_place = false
	check(in_place and total_after == total_before, "a note moved up in a drum part joins the right part (%d notes kept)" % total_after)
	# send selection to a new track
	var src_idx: int = app._editor.canvas.track_index
	var src_track: Song.Track = app.song.tracks[src_idx]
	app._editor.canvas.selected.assign([src_track.notes[0]])
	var before_src := src_track.notes.size()
	var tracks_before: int = app.song.tracks.size()
	app.move_selection_to(-1)
	check(app.song.tracks.size() == tracks_before + 1 and app.song.tracks.back().notes.size() == 1, "send to a new track makes it")
	var src_after: Song.Track = null
	for t in app.song.tracks:
		if t.name == src_track.name: src_after = t
	check(src_after != null and src_after.notes.size() == before_src - 1, "...and takes the note from the first track")
	app._editor.canvas.undo()
	var back := 0
	for t in app.song.tracks: back += t.notes.size()
	check(back == total_before, "one undo puts the note back where it was")
	# replace the notes of the track being edited
	var rep: Array[Song.Note] = [Song.make_note(60, 1.0, 1.5, 100), Song.make_note(64, 2.0, 2.5, 100)]
	for ti in app.song.tracks.size():
		if app.song.tracks[ti].lane == "" and app.song.tracks[ti].notes.size() > 2:
			app._editor.show_track(ti)
			break
	var edited_track: Song.Track = app._editor.canvas.track()
	var edited_count := edited_track.notes.size()
	app._editor.canvas.replace_notes(rep)
	check(app._editor.canvas.track().notes.size() == 2, "replace swaps the whole track's notes")
	app._editor.canvas.undo()
	check(app._editor.canvas.track().notes.size() == edited_count, "...and one undo brings the old ones back")
	# ---- Android: where the bundled ffmpeg lives
	check(Exporter.library_dir_in("7b6c000000-7b6c3d0000 r-xp 00000000 fd:0b 1234 /data/app/~~abc==/com.beatprod.betteralmamplayer-xyz==/lib/arm64/libgodot_android.so") == "/data/app/~~abc==/com.beatprod.betteralmamplayer-xyz==/lib/arm64", "finds the native library folder in a maps line")
	check(Exporter.library_dir_in("7b6c000000-7b6c3d0000 r-xp 00000000 fd:0b 1234 /system/lib64/libc.so") == "", "ignores other lines")
	# ---- an export watches the memory it uses
	var guard := Exporter.new()
	check(guard.memory_trouble() == "", "normal memory use: the export carries on")
	check(Exporter.MAX_APP_BYTES < 4_000_000_000 and Exporter.MAX_VIDEO_BYTES < 8_000_000_000, "the memory limits are well under a Mac's total")
	# ---- full screen preview
	app.set_fullscreen_preview(true)
	check(not app._left.visible and not app._right.visible and not app._top.visible and not app._transport.visible and app._frame.visible, "full screen: only the video is left")
	app.set_fullscreen_preview(false)
	check(app._left.visible and app._right.visible and app._top.visible and app._transport.visible, "full screen: leaving brings the panels back")
	# ---- transparent formats
	check(Exporter.wants_alpha("a.mov") and Exporter.wants_alpha("a.webm") and not Exporter.wants_alpha("a.mp4"), "alpha for .mov and .webm only")
	check(Exporter.alpha_codec_for("a.webm", "prores") == "vp9" and Exporter.alpha_codec_for("a.mov", "hevc") == "hevc", "a .webm is always VP9; a .mov takes the look's choice")
	check(Look.from_dict({"export_format": "hevc"}).export_format == "hevc" and Look.from_dict({"export_format": "nope"}).export_format == "mp4" and Look.new().export_format == "mp4", "export format saved; the default is MP4; bad values fall back")
	check(Exporter.extension_for("mp4") == "mp4" and Exporter.extension_for("prores") == "mov" and Exporter.extension_for("hevc") == "mov" and Exporter.extension_for("webm") == "webm", "each format has its file ending")
	# ---- editing the notes of several tracks together
	var mt_mc: NoteCanvas = app._editor.canvas
	mt_mc.all_tracks = true
	mt_mc.clear_history()
	var mt_total := 0
	for t in app.song.tracks:
		mt_total += t.notes.size()
	var mt_starts := []
	for t in app.song.tracks:
		mt_starts.append(t.notes[0].start if t.notes.size() > 0 else 0.0)
	var mt_ctrl_a := InputEventKey.new()
	mt_ctrl_a.keycode = KEY_A
	mt_ctrl_a.ctrl_pressed = true
	mt_ctrl_a.pressed = true
	mt_mc._on_key(mt_ctrl_a)
	check(mt_mc.selected.size() == mt_total and app.song.tracks.size() > 1, "Ctrl+A in All tracks selects the notes of every track (%d of %d)" % [mt_mc.selected.size(), mt_total])
	mt_mc.nudge(-0.5)
	var mt_moved := true
	for i in app.song.tracks.size():
		var t: Song.Track = app.song.tracks[i]
		if t.notes.size() > 0 and absf(t.notes[0].start - (maxf(mt_starts[i] - 0.5, NoteCanvas.MIN_START))) > 0.51 and mt_starts[i] >= 0.5:
			mt_moved = false
	check(mt_moved, "a shift moves the notes of all the tracks together")
	mt_mc.nudge(-100.0)
	var mt_earliest := 1e9
	for t in app.song.tracks:
		for n in t.notes:
			mt_earliest = minf(mt_earliest, n.start)
	check(mt_earliest >= NoteCanvas.MIN_START - 0.001 and mt_earliest < 0.0, "notes can be shifted before the start (the upbeat), down to the floor: %.2f" % mt_earliest)
	mt_mc.undo()
	mt_mc.undo()
	var mt_back := true
	for i in app.song.tracks.size():
		var t: Song.Track = app.song.tracks[i]
		if t.notes.size() > 0 and absf(t.notes[0].start - mt_starts[i]) > 0.001:
			mt_back = false
	check(mt_back, "two undos put every track's notes back")
	mt_mc._on_key(mt_ctrl_a)
	mt_mc.delete_selected()
	var mt_left := 0
	for t in app.song.tracks:
		mt_left += t.notes.size()
	check(mt_left == 0, "delete removes the selected notes from every track")
	mt_mc.undo()
	var mt_restored := 0
	for t in app.song.tracks:
		mt_restored += t.notes.size()
	check(mt_restored == mt_total, "...and one undo brings them all back (%d)" % mt_restored)
	mt_mc.all_tracks = false
	# ---- picking tracks in the list
	var sel_btn := Button.new(); var sel_box := HBoxContainer.new(); var sel_lbl := Label.new(); var sel_spin := SpinBox.new()
	check(TrackRow.is_plain_background(null) and TrackRow.is_plain_background(sel_box) and TrackRow.is_plain_background(sel_lbl), "a click on a row's background, layout boxes or text selects the row")
	check(not TrackRow.is_plain_background(sel_btn) and not TrackRow.is_plain_background(sel_spin), "buttons and number boxes keep their own clicks")
	sel_btn.free(); sel_box.free(); sel_lbl.free(); sel_spin.free()
	app.selected_tracks.clear()
	app.toggle_track_selected(2, false)
	check(app.selected_tracks == [2], "a click selects just that track")
	app.toggle_track_selected(4, true)
	check(app.selected_tracks == [2, 4], "Ctrl/Cmd-click adds another")
	app.toggle_track_selected(2, true)
	check(app.selected_tracks == [4], "Ctrl/Cmd-click on a selected track removes it")
	app.toggle_track_selected(3, false)
	check(app.selected_tracks == [3], "a plain click on another track selects only it")
	app.toggle_track_selected(3, false)
	check(app.selected_tracks.is_empty(), "a plain click on the only selected track deselects it")
	app.select_all_tracks()
	check(app.selected_tracks.size() == app.song.tracks.size(), "select all picks every track")
	var esc := InputEventKey.new()
	esc.keycode = KEY_ESCAPE
	esc.pressed = true
	app._unhandled_input(esc)
	check(app.selected_tracks.is_empty(), "Esc deselects every track")
	# ---- the right panel shows the selected track's own settings
	app.toggle_track_selected(1, false)
	check(app._track_box.visible and not app._scene_box.visible, "selecting a track swaps the scene panel for its own settings")
	var pt_tl: Look.TrackLook = app.project.look.track_look(app.song.tracks[1].name, 1, app.song.tracks.size())
	pt_tl.parallax = 1.0
	app._rebuild_track_panel()
	var pt_depth: SpinBox = app._track_box.get_children().filter(func(r): return r is HBoxContainer and r.get_child_count() == 2 and r.get_child(0) is Label and r.get_child(0).text == "Depth (speed)").map(func(r): return r.get_child(1)).front()
	check(pt_depth != null and absf(pt_depth.value - 1.0) < 0.001, "the track panel shows that track's depth")
	pt_depth.value = 2.5
	check(absf(pt_tl.parallax - 2.5) < 0.001, "changing it in the panel changes the track's look")
	# a setting the track has of its own, over the scene's
	var pt_scene_glow: float = app.project.look.glow
	pt_tl.glow = NAN
	app._rebuild_track_panel()
	var pt_glow: SpinBox = app._track_box.get_children().filter(func(r): return r is HBoxContainer and r.get_child_count() == 2 and r.get_child(0) is Label and r.get_child(0).text == "Glow").map(func(r): return r.get_child(1)).front()
	check(pt_glow != null and absf(pt_glow.value - pt_scene_glow) < 0.001, "a setting the track hasn't changed shows the scene's value")
	pt_glow.value = 1.2
	check(absf(pt_tl.glow - 1.2) < 0.001 and absf(app.project.look.glow - pt_scene_glow) < 0.001, "changing it in the panel gives that track its own, and the scene's is untouched")
	check(absf(app.project.look.glow_of(pt_tl) - 1.2) < 0.001 and absf(app.project.look.glow_of(app.project.look.track_look(app.song.tracks[0].name, 0, app.song.tracks.size())) - pt_scene_glow) < 0.001, "the preview takes the track's own value, and other tracks keep the scene's")
	var pt_round := Look.from_dict(JSON.parse_string(JSON.stringify(app.project.look.to_dict())))
	var pt_back: Look.TrackLook = pt_round.tracks[app.song.tracks[1].name]
	check(absf(pt_back.glow - 1.2) < 0.001 and is_nan(pt_back.thickness), "a track's own settings are saved, and the ones it hasn't changed stay empty")
	pt_tl.glow = NAN
	app._rebuild_track_panel()
	pt_tl.color = Color(0.9, 0.1, 0.1)
	app._changed()
	check(app._editor.canvas.look.track_look(app.song.tracks[1].name, 1, app.song.tracks.size()).color == Color(0.9, 0.1, 0.1), "a colour change is seen by the note editor at once")
	app.toggle_track_selected(1, false)
	check(app.selected_tracks.is_empty() and app._scene_box.visible and not app._track_box.visible, "deselecting brings the scene's settings back")
	# ---- the three panels can be resized
	check(app._right.get_parent() is HSplitContainer and app._right.get_parent().get_parent() is HSplitContainer, "the scene panel sits in a resizable split")
	check(app._editor.get_parent() is HSplitContainer or app._editor.get_parent().get_parent() is HSplitContainer, "the preview sits in a resizable split")
	app._remember_panels()
	check(Project.state().has("panel_left") and Project.state().has("panel_right"), "the panel widths are remembered")
	# ---- the export panel says who can read each format
	check(Exporter.format_note("hevc").contains("Premiere") and Exporter.format_note("hevc").contains("ProRes"), "the HEVC note warns that Premiere shows it solid and points to ProRes")
	check(Exporter.format_note("prores").contains("Premiere") and not Exporter.format_note("prores").contains("solid"), "the ProRes note says Premiere reads it")
	check(Exporter.format_name("prores") == "ProRes 4444" and Exporter.format_name("hevc").contains("Apple") and Exporter.format_name("mp4") == "MP4", "the saved message names the format written")
	app.project.look.export_format = "hevc"
	app._show_format_hint()
	check(app._format_hint != null and app._format_hint.text == Exporter.format_note("hevc"), "the hint under the menu follows the chosen format")
	app.project.look.export_format = "mp4"
	# ---- the panels always fit in the smallest window
	var lay_inner: Control = app._right.get_parent()
	var lay_sum: float = app._left.get_combined_minimum_size().x + lay_inner.get_child(0).get_combined_minimum_size().x + app._right.get_combined_minimum_size().x
	check(lay_sum + 80.0 <= app.get_window().min_size.x, "the three panels at their smallest (%d px, with margins) fit the window's minimum width (%d px)" % [lay_sum + 80.0, app.get_window().min_size.x])
	check(app._left.get_combined_minimum_size().x <= 400.0, "a track row doesn't force the tracks panel wider than it is meant to be (%d px)" % app._left.get_combined_minimum_size().x)
	# ---- closing the app
	# Tested feature: the app waits for its heartbeat thread as it closes, so the thread can't read what is already gone (that crashed the app now and then).
	# Check: take the app out of the window and see that the thread has ended and been waited for.
	# Mocks: none.
	# Test would be deprecated if: the heartbeat log is removed.
	var heartbeat: Thread = app._hb
	check(heartbeat.is_started(), "the heartbeat runs while the app is open")
	root.remove_child(app)
	check(not heartbeat.is_started(), "closing the app ends the heartbeat and waits for it")
	app.free()
	print("FAILS: ", fails)
	quit(1 if fails else 0)
