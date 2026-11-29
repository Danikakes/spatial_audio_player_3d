extends Node3D
## Sound Lab controller: tracks the station you're in, handles the demo keys
## and looks for things you can use with E.

@export var hud: NodePath
@export var interact_distance := 3.5
## Layers the E ray can hit: the world (doors) and the buttons.
@export_flags_3d_physics var interact_mask := 1 | 8
## Music only the web demo has. When this file is in the project, the
## players below play it instead of their own stream.
@export_file("*.ogg") var web_music := "res://demo_extras/corner_music.ogg"
@export var web_music_players: Array[NodePath] = []

var _hud: CanvasLayer
var _zones: Array[Area3D] = []
var _debug_panel := false
var _debug_shapes := false
var _debug_route := false
var _debug_cells := false
## Every player in the lab. Tab shows a debug panel for each one you can hear.
var _players: Array[SpatialAudioPlayer3D] = []
var _panel_left := 0.0
var _target: Node


func _ready() -> void:
	_hud = get_node(hud) as CanvasLayer
	if ResourceLoader.exists(web_music):
		var music := load(web_music) as AudioStream
		for path in web_music_players:
			(get_node(path) as AudioStreamPlayer3D).stream = music
	for z in get_tree().get_nodes_in_group(&"demo_zone"):
		z.zone_entered.connect(_on_zone_entered)
		z.zone_exited.connect(_on_zone_exited)
	for t in find_children("*", "Node3D", true, false):
		if t.has_signal("fired"):
			t.fired.connect(_on_fired)
		if t is SpatialAudioPlayer3D:
			_players.append(t)


func _current_zone() -> Area3D:
	return _zones.back() if not _zones.is_empty() else null


func _on_zone_entered(zone: Area3D) -> void:
	var old := _current_zone()
	_zones.erase(zone)
	_zones.append(zone)
	_switch(old, zone)


func _on_zone_exited(zone: Area3D) -> void:
	var old := _current_zone()
	_zones.erase(zone)
	if old != _current_zone():
		_switch(old, _current_zone())


func _switch(old: Area3D, new: Area3D) -> void:
	if old != null:
		_apply_shapes(old, false, false, false)
	if new != null:
		_apply_shapes(new, _debug_shapes, _debug_route, _debug_cells)
	_hud.show_zone(new)


## Shows a panel for every player that's playing. Each one hides its own
## panel when you're out of its range.
func _sync_panels() -> void:
	for p in _players:
		if is_instance_valid(p):
			p.display_debug_info = _debug_panel and p.playing


func _apply_shapes(zone: Area3D, shapes: bool, route: bool, cells: bool) -> void:
	for p in zone.get_players():
		p.debug_draw_rays = shapes
		p.debug_draw_radius = shapes
		var agent := p.get_parent() as SpatialReflectionNavigationAgent3D
		if agent != null:
			agent.debug_draw_route = route
			agent.debug_draw_cells = cells


func _on_fired(player: SpatialAudioPlayer3D) -> void:
	_hud.set_focus(player)


## A click locks the mouse again, after Esc or when the page starts.
## Browsers only lock it after a click.
func _unhandled_input(event: InputEvent) -> void:
	var click := event as InputEventMouseButton
	if click != null and click.pressed and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		get_viewport().set_input_as_handled()


func _input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo:
		return
	var zone := _current_zone()
	match key.keycode:
		KEY_F1:
			var off := not SpatialAudioPlayer3D.global_effects_disabled
			SpatialAudioPlayer3D.set_global_effects_disabled(off)
			_hud.set_effects(not off)
		KEY_F2:
			_debug_shapes = not _debug_shapes
			if zone != null:
				_apply_shapes(zone, _debug_shapes, _debug_route, _debug_cells)
		KEY_F4:
			_debug_route = not _debug_route
			if zone != null:
				_apply_shapes(zone, _debug_shapes, _debug_route, _debug_cells)
		KEY_F5:
			_debug_cells = not _debug_cells
			if zone != null:
				_apply_shapes(zone, _debug_shapes, _debug_route, _debug_cells)
		KEY_TAB:
			_debug_panel = not _debug_panel
			_sync_panels()
		KEY_E:
			if _target != null and is_instance_valid(_target):
				_target.interact()
		_:
			if zone != null and zone.curve_keys and key.keycode >= KEY_1 and key.keycode <= KEY_6:
				var focus: SpatialAudioPlayer3D = zone.get_focus()
				if focus != null:
					focus.attenuation_function = key.keycode - KEY_1
			else:
				return
	get_viewport().set_input_as_handled()


func _process(delta: float) -> void:
	_panel_left -= delta
	if _panel_left <= 0.0:
		_panel_left = 0.2
		_sync_panels()


func _physics_process(_delta: float) -> void:
	var cam := get_viewport().get_camera_3d()
	var found: Node = null
	if cam != null:
		var from := cam.global_position
		var to := from - cam.global_basis.z * interact_distance
		var query := PhysicsRayQueryParameters3D.create(from, to, interact_mask)
		var hit := get_world_3d().direct_space_state.intersect_ray(query)
		if not hit.is_empty():
			var n: Node = hit.collider
			while n != null and not n.has_method("interact"):
				n = n.get_parent()
			found = n
	if found != _target:
		_target = found
	_hud.set_prompt(_target.get_prompt() if _target != null else "")
