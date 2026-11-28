@tool
@icon("images/spatial_reflection_navigation_agent_3d.svg")
extends Node3D
class_name SpatialReflectionNavigationAgent3D

## Carries a [SpatialAudioPlayer3D]'s sound around walls, so you hear it from
## the doorway or corner it would really reach you through.
##
## Put this node where the sound is and make the player its child. The agent
## fills the open space around it with small cells and works out how far sound
## travels to reach each one. Every frame it finds the corner the sound comes
## around on its way to the listener, points the player at it, and gives the
## player the full route length for its volume and filters.
## [br][br]
## Doors and moving walls are picked up on their own. Call [method rebuild]
## after loading or moving large parts of the level.

## Emitted when the route changes shape: a new corner, or a switch between
## direct and routed sound.
signal path_updated(path_world: PackedVector3Array, direct_path: bool)
## Emitted when the listener can't see the source and no route reaches them.
signal path_failed(origin_world: Vector3, target_world: Vector3)
## Emitted every physics frame with the player's new position.
signal audio_proxy_position_updated(proxy_world: Vector3)
## Emitted when a fill of the space finishes. Argument is the reached cell count.
signal graph_rebuilt(point_count: int)

enum RouteState {
	DIRECT, ## The listener can see the source.
	ROUTED, ## The sound reaches the listener around one or more corners.
	NO_ROUTE, ## No open route. The player falls back to plain occlusion.
}

const _INF := 1.0e20
## Share of a cell the solid check covers. Below 1 so faces that only touch don't count.
const _CELL_FILL := 0.96
const _MAX_CELLS := 150000
## Time the first fill may take in one go, so routing works from the first frame.
const _FIRST_BUILD_MS := 300.0
## Inside this distance of a corner, the player aims past it along the route.
const _NEAR_DISTANCE := 1.5
## How far in front of a wall the player stops.
const _EMITTER_MARGIN := 0.25
const _MIN_EMITTER_DISTANCE := 0.25
## Longest time a blocked route waits for a new fill.
const _HOLD_MS := 500
## Halvings used to slide a corner onto the wall edge.
const _TIGHTEN_STEPS := 6
## Parent values that aren't cells.
const _P_SOURCE := -1
const _P_NONE := -2

@export_group("Routing")
## Turns routing on. When off, the player sits on this node and only uses occlusion.
@export var routing_enabled := true:
	set(value):
		routing_enabled = value
		if not value and is_inside_tree():
			_release_player()

## The player to move. Leave empty to use the first [SpatialAudioPlayer3D] child.
@export var audio_player: SpatialAudioPlayer3D:
	set(value):
		if _player != null and _player != value:
			_release_player()
		audio_player = value
		_player = null
		update_configuration_warnings()

## How much of the player's audible range (inner radius plus falloff distance)
## the cells fill. Sound can't be heard past that range, so the fill never goes
## further. Lower it to save time in large open levels. Select the agent in the
## editor to see the range.
@export_range(5.0, 100.0, 1.0, "suffix:%") var fill_range := 100.0:
	set(value):
		fill_range = clampf(value, 5.0, 100.0)
		_dirty = true

## Optional. An [AudioPathArea3D] whose shapes keep the fill inside the rooms
## that matter. Leave empty to use the first [AudioPathArea3D] child. With no
## area, the fill reaches the whole range.
## [br][br]
## For a moving source, put the area in the level and assign it here, so it
## stays still while the source moves.
@export var path_area: AudioPathArea3D

## How far the fill reaches in metres, worked out from [member fill_range].
## Read only.
@export_custom(PROPERTY_HINT_NONE, "suffix:m", PROPERTY_USAGE_EDITOR | PROPERTY_USAGE_READ_ONLY) var fill_distance: float:
	get:
		return snappedf(_route_range(), 0.1)
	set(_value):
		pass

## Size of each cell. Smaller cells fit through narrower gaps but take longer
## to fill. 0.5 m suits doors and corridors.
@export_range(0.2, 2.0, 0.05, "suffix:m") var cell_size := 0.5:
	set(value):
		cell_size = maxf(value, 0.05)
		_clear_cells()

## Physics layers that block sound.
@export_flags_3d_physics var collision_mask := 1:
	set(value):
		collision_mask = value
		_clear_cells()

@export_group("Sound")
## How long the sound takes to blend when it switches to a new corner or
## between direct and routed. Your own movement is never delayed; this only
## smooths the switch.
@export_range(0.0, 0.5, 0.01, "suffix:s") var smoothing := 0.15

## Volume lost for every 90 degrees the sound bends around corners.
@export_range(0.0, 24.0, 0.5, "suffix:dB") var bend_loss_db := 3.0

## Lowpass cutoff after a 90 degree bend. Sharper bends sound darker. 20000 Hz
## turns the filter off.
@export_range(200.0, 20000.0, 10.0, "suffix:Hz") var bend_lowpass_hz := 4000.0

@export_group("Updates")
## Rechecks the cells in the background, and straight away around any body
## that moves, so doors and moving walls change the routes.
@export var watch_for_changes := true

## Time per frame the agent may spend filling and rechecking cells.
@export_range(0.5, 16.0, 0.5, "suffix:ms") var frame_budget_ms := 2.0

@export_group("Debug")
## Draws the route and where the player sits.
@export var debug_draw_route := false

## Draws every reached cell, coloured by route length, and rings at the fill
## range.
@export var debug_draw_cells := false:
	set(value):
		debug_draw_cells = value
		_cells_mesh_dirty = true

## While the player's debug panel is on, press this key to draw or hide the
## route.
@export var debug_toggle_route_key: Key = KEY_F4

## While the player's debug panel is on, press this key to draw or hide the
## cells.
@export var debug_toggle_cells_key: Key = KEY_F5


# Neighbour offsets: faces, then edges, then corners.
static var _OFFS: Array[Vector3i] = []
## For each offset, the indexes of the side offsets that must be open to cross
## diagonally.
static var _SUBK: Array = []
static var _NEAR_OFFS: Array[Vector3i] = []

var _player: SpatialAudioPlayer3D
var _space: PhysicsDirectSpaceState3D
var _ray := PhysicsRayQueryParameters3D.new()
var _box_query := PhysicsShapeQueryParameters3D.new()
var _box := BoxShape3D.new()
var _listener_body: Node = null
## The path area's shapes as [Shape3D, world to shape transform] pairs, and
## the key they were read with.
var _area_shapes: Array = []
var _area_key: Array = []

# Cells, kept between fills. A cell's index never changes until rebuild().
var _g_index := {}
var _g_cell: Array[Vector3i] = []
var _g_pos := PackedVector3Array()
var _g_open := PackedByteArray()
# 26 neighbour indexes per cell, -1 where blocked. Worked out on first use.
var _g_adj := PackedInt32Array()
var _g_adj_ok := PackedByteArray()
var _watch_i := 0
# Bodies that fill cells: instance id -> [body, last transform, local box].
var _bodies := {}

# The fill being built.
var _building := false
var _b_dist := PackedFloat32Array()
var _b_parent := PackedInt32Array()
var _b_closed := PackedByteArray()
var _b_heap_k := PackedFloat32Array()
var _b_heap_v := PackedInt32Array()
var _b_source := Vector3.ZERO
var _b_max_len := 0.0
var _b_reached := 0
var _b_usec := 0

# The finished fill used for routing.
var _q_ready := false
var _q_n := 0
var _q_dist := PackedFloat32Array()
var _q_parent := PackedInt32Array()
var _q_source := Vector3.ZERO
var _q_reached := 0
var _q_build_ms := 0.0

var _dirty := true
var _cells_mesh_dirty := true
var _hold_until_ms := 0

# Route state.
var _state: RouteState = RouteState.NO_ROUTE
var _corner := -1
var _route := PackedVector3Array()
var _route_length := 0.0
var _bend_deg := 0.0
var _emitter := Vector3.ZERO
var _listener_pos := Vector3.ZERO

# Blending of corner switches. Only the jump is blended, so the listener's
# own movement is never delayed.
var _switched := false
var _blend_valid := false
var _blend_t := 1.0e9
var _blend_rot := Quaternion.IDENTITY
var _blend_len := 0.0
var _blend_bend := 0.0
var _out_dir := Vector3.FORWARD
var _out_length := 0.0
var _out_bend := 0.0

var _debug_mesh: ImmediateMesh
var _debug_instance: MeshInstance3D
var _cells_mesh: ImmediateMesh
var _cells_instance: MeshInstance3D
var _range_mesh: ImmediateMesh
var _range_instance: MeshInstance3D


static func _static_init() -> void:
	var faces: Array[Vector3i] = []
	var edges: Array[Vector3i] = []
	var corners: Array[Vector3i] = []
	for x in range(-1, 2):
		for y in range(-1, 2):
			for z in range(-1, 2):
				var o := Vector3i(x, y, z)
				var n := absi(x) + absi(y) + absi(z)
				if n == 1:
					faces.append(o)
				elif n == 2:
					edges.append(o)
				elif n == 3:
					corners.append(o)
	_OFFS = faces + edges + corners
	for o in _OFFS:
		var subs := PackedInt32Array()
		# Every offset made from a strict subset of this one's axes.
		for mask in range(1, 7):
			var s := Vector3i(o.x if mask & 1 else 0, o.y if mask & 2 else 0, o.z if mask & 4 else 0)
			if s == Vector3i.ZERO or s == o:
				continue
			var k := _OFFS.find(s)
			if not subs.has(k):
				subs.append(k)
		_SUBK.append(subs)
	for x in range(-1, 2):
		for y in range(-1, 2):
			for z in range(-1, 2):
				_NEAR_OFFS.append(Vector3i(x, y, z))


func _ready() -> void:
	_ray.collide_with_areas = false
	_ray.collide_with_bodies = true
	_box_query.collide_with_areas = false
	_box_query.collide_with_bodies = true
	_box_query.shape = _box
	set_physics_process(not Engine.is_editor_hint())
	set_process(Engine.is_editor_hint())


func _process(_delta: float) -> void:
	# Editor only: show how far the fill reaches while the agent or its player
	# is selected.
	var selected := false
	if Engine.has_singleton("EditorInterface"):
		var nodes: Array = Engine.get_singleton("EditorInterface").get_selection().get_selected_nodes()
		var player := _resolve_player()
		selected = self in nodes or (player != null and player in nodes)
	_draw_range(selected)


func _exit_tree() -> void:
	if not Engine.is_editor_hint():
		_release_player()


func _unhandled_input(event: InputEvent) -> void:
	if Engine.is_editor_hint():
		return
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo:
		return
	var player := _resolve_player()
	if player == null or not player.display_debug_info:
		return
	if key.keycode == debug_toggle_route_key:
		debug_draw_route = not debug_draw_route
		get_viewport().set_input_as_handled()
	elif key.keycode == debug_toggle_cells_key:
		debug_draw_cells = not debug_draw_cells
		get_viewport().set_input_as_handled()


func _get_configuration_warnings() -> PackedStringArray:
	var w := PackedStringArray()
	if _resolve_player() == null:
		w.append("Add a SpatialAudioPlayer3D as a child, or assign Audio Player.")
	return w


#region PUBLIC

## Throws away every cell and fills the space again. Use after loading or
## moving large parts of the level. Doors and other moving bodies are picked
## up on their own while [member watch_for_changes] is on.
func rebuild() -> void:
	_clear_cells()


## Same as [method rebuild]. Kept for older scripts.
func force_recompute() -> void:
	rebuild()


## The current route from the source to the listener, corners included.
func get_current_path_world() -> PackedVector3Array:
	return _route


func get_route_state() -> RouteState:
	return _state


func has_valid_path() -> bool:
	return _state != RouteState.NO_ROUTE


func is_direct_path() -> bool:
	return _state == RouteState.DIRECT


## Distance the sound travels to the listener, around corners.
func get_route_length() -> float:
	return _route_length


## Same as [method get_route_length]. Kept for older scripts.
func get_path_length() -> float:
	return _route_length


## Total angle the sound bends on its way to the listener.
func get_bend_degrees() -> float:
	return _bend_deg


## Number of open cells the last fill reached.
func get_reached_cell_count() -> int:
	return _q_reached
#endregion


#region FRAME

func _physics_process(delta: float) -> void:
	var player := _resolve_player()
	if player == null or not routing_enabled or not is_inside_tree():
		return
	_space = get_world_3d().direct_space_state
	_refresh_area()
	var listener: Node3D = player.call("_get_listener")
	_update_exclusions(listener)

	var start := Time.get_ticks_usec()
	var budget := int(frame_budget_ms * 1000.0)
	if not _q_ready:
		# The first fill runs in one go, so routing works from the first frame.
		budget = int(_FIRST_BUILD_MS * 1000.0)
	elif global_position.distance_to(_b_source if _building else _q_source) > cell_size * 0.5:
		# The source moved: fill again from its new spot.
		_dirty = true
	if watch_for_changes and _q_ready and _watch_bodies():
		# A door or wall moved: start over so the fill uses the new layout.
		_building = false
		_dirty = true
	if _dirty and not _building:
		_begin_build()
	if _building:
		if _build_step(start + budget):
			_finish_build()
	elif watch_for_changes and _q_ready:
		_watch_step(start + budget / 2)

	if listener == null:
		return
	_solve(listener.global_position)
	_place(player, delta)
	_draw_debug()


func _resolve_player() -> SpatialAudioPlayer3D:
	if _player != null and is_instance_valid(_player):
		return _player
	_player = audio_player
	if _player == null:
		for c in get_children():
			if c is SpatialAudioPlayer3D:
				_player = c
				break
	return _player


func _release_player() -> void:
	if _player == null or not is_instance_valid(_player):
		return
	if _player.get_parent() == self:
		_player.position = Vector3.ZERO
	else:
		_player.global_position = global_position
	_player.clear_external_distance()
	_player.set_external_lowpass(-1.0)
	_player.clear_external_volume_db_offset()
	_player.clear_external_navigation_debug_data()
	_blend_valid = false


func _update_exclusions(listener: Node3D) -> void:
	var body: Node = null
	if listener != null:
		body = SpatialAudioPlayer3D._find_character_body(listener)
	if body == _listener_body:
		return
	_listener_body = body
	var ex: Array[RID] = []
	if body is CollisionObject3D:
		ex.append((body as CollisionObject3D).get_rid())
	_ray.exclude = ex
	_box_query.exclude = ex


## How far the player can be heard.
func _audible_range() -> float:
	var p := _resolve_player()
	if p != null:
		if p.enable_volume_attenuation:
			return p.inner_radius + p.falloff_distance
		if p.max_distance > 0.0:
			return p.max_distance
	return 50.0


## How far the fill reaches: the share of the audible range set by fill_range.
func _route_range() -> float:
	return _audible_range() * fill_range / 100.0


func _resolve_area() -> AudioPathArea3D:
	if path_area != null and is_instance_valid(path_area) and path_area.is_inside_tree():
		return path_area
	for c in get_children():
		if c is AudioPathArea3D:
			return c
	return null


## Reads the path area's shapes. Throws the cells away when a shape is added,
## resized or moved more than half a cell, since they were checked against the
## old shapes.
func _refresh_area() -> void:
	var area := _resolve_area()
	var shapes: Array = []
	var key: Array = []
	if area != null:
		var read: Array = area._get_shapes()
		shapes = read[0]
		key = read[1]
	if not _area_same(key):
		_clear_cells()
		_area_key = key
	_area_shapes = shapes


func _area_same(key: Array) -> bool:
	if key.size() != _area_key.size():
		return false
	for i in key.size():
		var a: Array = key[i]
		var b: Array = _area_key[i]
		if a[0] != b[0] or a[1] != b[1]:
			return false
		var xa: Transform3D = a[2]
		var xb: Transform3D = b[2]
		if xa.origin.distance_to(xb.origin) > cell_size * 0.5 or not xa.basis.is_equal_approx(xb.basis):
			return false
	return true


## True when a point is inside the path area, or there's no area.
func _in_area(p: Vector3) -> bool:
	if _area_shapes.is_empty():
		return true
	for pair in _area_shapes:
		if AudioPathArea3D._inside_shape(pair[0], pair[1] * p):
			return true
	return false
#endregion


#region CELLS

func _clear_cells() -> void:
	_g_index = {}
	_g_cell = []
	_g_pos = PackedVector3Array()
	_g_open = PackedByteArray()
	_g_adj = PackedInt32Array()
	_g_adj_ok = PackedByteArray()
	_bodies.clear()
	_watch_i = 0
	_building = false
	_q_ready = false
	_q_n = 0
	_q_dist = PackedFloat32Array()
	_q_parent = PackedInt32Array()
	_corner = -1
	_dirty = true


func _world_to_cell(p: Vector3) -> Vector3i:
	return Vector3i(floori(p.x / cell_size), floori(p.y / cell_size), floori(p.z / cell_size))


func _cell_center(c: Vector3i) -> Vector3:
	return (Vector3(c) + Vector3(0.5, 0.5, 0.5)) * cell_size


## Index of a cell, adding it (and checking whether it's solid) on first use.
## -1 when the cell limit is reached.
func _node(c: Vector3i) -> int:
	var i: int = _g_index.get(c, -1)
	if i >= 0:
		return i
	i = _g_pos.size()
	if i >= _MAX_CELLS:
		return -1
	_g_index[c] = i
	_g_cell.append(c)
	_g_pos.append(_cell_center(c))
	_g_open.append(1 if _query_open(c) else 0)
	_g_adj.resize((i + 1) * 26)
	_g_adj_ok.append(0)
	if _building:
		_b_dist.append(_INF)
		_b_parent.append(_P_NONE)
		_b_closed.append(0)
	return i


## Works out which of a cell's 26 neighbours sound can pass to. A diagonal
## step needs the cells beside it open too, so sound can't squeeze through
## the seam between two walls.
func _compute_adj(u: int) -> void:
	var cu := _g_cell[u]
	var idx := PackedInt32Array()
	idx.resize(26)
	var open := PackedByteArray()
	open.resize(26)
	for k in 26:
		var ni := _node(cu + _OFFS[k])
		idx[k] = ni
		open[k] = 1 if ni >= 0 and _g_open[ni] == 1 else 0
	var base := u * 26
	for k in 26:
		var v := -1
		if open[k] == 1:
			v = idx[k]
			for sk in _SUBK[k]:
				if open[sk] == 0:
					v = -1
					break
		_g_adj[base + k] = v
	_g_adj_ok[u] = 1


func _set_open(i: int, open: bool) -> void:
	_g_open[i] = 1 if open else 0
	var c := _g_cell[i]
	for o in _NEAR_OFFS:
		var j: int = _g_index.get(c + o, -1)
		if j >= 0:
			_g_adj_ok[j] = 0
	_dirty = true


## Checks a cell again. Returns true when it changed.
func _recheck(i: int) -> bool:
	var now := _query_open(_g_cell[i])
	if now == (_g_open[i] == 1):
		return false
	_set_open(i, now)
	return true


func _query_open(c: Vector3i) -> bool:
	if not _in_area(_cell_center(c)):
		return false
	_box_query.transform = Transform3D(Basis(), _cell_center(c))
	_box_query.collision_mask = collision_mask
	var hits := _space.intersect_shape(_box_query, 1)
	if hits.is_empty():
		return true
	_track_body(hits[0].collider)
	return false


func _los(a: Vector3, b: Vector3) -> bool:
	_ray.from = a
	_ray.to = b
	_ray.collision_mask = collision_mask
	return _space.intersect_ray(_ray).is_empty()


## Distance from a to the first hit towards b, or -1 when clear.
func _hit_distance(a: Vector3, b: Vector3) -> float:
	_ray.from = a
	_ray.to = b
	_ray.collision_mask = collision_mask
	var hit := _space.intersect_ray(_ray)
	if hit.is_empty():
		return -1.0
	return a.distance_to(hit.position)


## Remembers a body that fills cells, so the cells around it can be checked
## again as soon as it moves (doors, lifts, moving walls).
func _track_body(body: Object) -> void:
	if not body is CollisionObject3D:
		return
	var id := body.get_instance_id()
	if _bodies.has(id):
		return
	var co := body as CollisionObject3D
	var local := AABB()
	var first := true
	for owner_id in co.get_shape_owners():
		var xf := co.shape_owner_get_transform(owner_id)
		for s in co.shape_owner_get_shape_count(owner_id):
			var shape := co.shape_owner_get_shape(owner_id, s)
			if shape == null:
				continue
			var box := xf * shape.get_debug_mesh().get_aabb()
			local = box if first else local.merge(box)
			first = false
	if first:
		return
	_bodies[id] = [co, co.global_transform, local]


## Looks for tracked bodies that moved and rechecks the cells they cover.
## Returns true when any cell changed.
func _watch_bodies() -> bool:
	if _bodies.is_empty():
		return false
	var changed := false
	for id in _bodies.keys():
		var entry: Array = _bodies[id]
		var local: AABB = entry[2]
		var old_box: AABB = entry[1] * local
		var body = entry[0]
		if not is_instance_valid(body) or not (body as Node).is_inside_tree():
			_bodies.erase(id)
			changed = _recheck_box(old_box) or changed
			continue
		var xf: Transform3D = (body as Node3D).global_transform
		if xf.is_equal_approx(entry[1]):
			continue
		entry[1] = xf
		changed = _recheck_box(old_box.merge(xf * local)) or changed
	return changed


func _recheck_box(box: AABB) -> bool:
	var a := _world_to_cell(box.position)
	var b := _world_to_cell(box.end)
	var size := b - a + Vector3i.ONE
	if size.x * size.y * size.z > 20000:
		return false
	var changed := false
	for x in range(a.x, b.x + 1):
		for y in range(a.y, b.y + 1):
			for z in range(a.z, b.z + 1):
				var i: int = _g_index.get(Vector3i(x, y, z), -1)
				if i >= 0 and _recheck(i):
					changed = true
	return changed


## Rechecks cells a few at a time, for bodies that appear or vanish without
## being tracked.
func _watch_step(deadline: int) -> void:
	var n := _g_pos.size()
	if n == 0:
		return
	var checked := 0
	while checked < n:
		for _i in 16:
			_recheck(_watch_i)
			_watch_i = (_watch_i + 1) % n
		checked += 16
		if Time.get_ticks_usec() > deadline:
			break


## Rechecks the cells along a segment the route found blocked.
func _recheck_segment(a: Vector3, b: Vector3) -> void:
	var steps := maxi(1, int(a.distance_to(b) / (cell_size * 0.5)))
	for s in steps + 1:
		var c := _world_to_cell(a.lerp(b, float(s) / steps))
		for o in _NEAR_OFFS:
			var i: int = _g_index.get(c + o, -1)
			if i >= 0:
				_recheck(i)
#endregion


#region FILL (any-angle Dijkstra, lazy Theta*)

func _begin_build() -> void:
	_dirty = false
	_box.size = Vector3.ONE * cell_size * _CELL_FILL
	var n := _g_pos.size()
	_b_dist = PackedFloat32Array()
	_b_dist.resize(n)
	_b_dist.fill(_INF)
	_b_parent = PackedInt32Array()
	_b_parent.resize(n)
	_b_parent.fill(_P_NONE)
	_b_closed = PackedByteArray()
	_b_closed.resize(n)
	_b_closed.fill(0)
	_b_heap_k = PackedFloat32Array()
	_b_heap_v = PackedInt32Array()
	_b_source = global_position
	_b_max_len = _route_range()
	_b_reached = 0
	_b_usec = 0
	_building = true

	# Seed every open cell near the source that it can see.
	var c0 := _world_to_cell(_b_source)
	for radius in [1, 2]:
		for x in range(-radius, radius + 1):
			for y in range(-radius, radius + 1):
				for z in range(-radius, radius + 1):
					var i := _node(c0 + Vector3i(x, y, z))
					if i < 0 or _g_open[i] == 0:
						continue
					var d := _b_source.distance_to(_g_pos[i])
					if d < _b_dist[i] and _los(_b_source, _g_pos[i]):
						_b_dist[i] = d
						_b_parent[i] = _P_SOURCE
						_heap_push(d, i)
		if not _b_heap_v.is_empty():
			break


func _adjacent(a: int, b: int) -> bool:
	var d := (_g_cell[a] - _g_cell[b]).abs()
	return d.x <= 1 and d.y <= 1 and d.z <= 1


## Returns true when the fill is finished.
func _build_step(deadline: int) -> bool:
	var t0 := Time.get_ticks_usec()
	var n := 0
	while not _b_heap_v.is_empty():
		n += 1
		if (n & 31) == 0 and Time.get_ticks_usec() > deadline:
			_b_usec += Time.get_ticks_usec() - t0
			return false
		var key := _b_heap_k[0]
		var u := _heap_pop()
		if _b_closed[u] == 1 or key > _b_dist[u] + 0.0001:
			continue
		if _g_adj_ok[u] == 0:
			_compute_adj(u)
		var base := u * 26
		var pu := _g_pos[u]
		# Lazy Theta*: the parent was taken on trust; check it now.
		var p := _b_parent[u]
		if p == _P_SOURCE or not _adjacent(p, u):
			var from := _b_source if p == _P_SOURCE else _g_pos[p]
			if not _los(from, pu):
				var best := _INF
				var best_i := -1
				for k in 26:
					var ni := _g_adj[base + k]
					if ni < 0 or _b_closed[ni] == 0:
						continue
					var d := _b_dist[ni] + _g_pos[ni].distance_to(pu)
					if d < best:
						best = d
						best_i = ni
				_b_closed[u] = 1
				if best_i < 0 or best > _b_max_len:
					# No way in, or only one longer than the sound can be heard.
					_b_dist[u] = _INF
					continue
				# Skip past that neighbour to its own parent when it's in view,
				# so a long straight hallway stays one leg, not a chain of cells.
				var gp := _b_parent[best_i]
				if gp != _P_NONE:
					var gpos := _b_source if gp == _P_SOURCE else _g_pos[gp]
					var gd := (0.0 if gp == _P_SOURCE else _b_dist[gp]) + gpos.distance_to(pu)
					if gd <= best and _los(gpos, pu):
						best = gd
						best_i = gp
				_b_dist[u] = best
				_b_parent[u] = best_i
				p = best_i
		_b_closed[u] = 1
		_b_reached += 1
		var dp := 0.0 if p == _P_SOURCE else _b_dist[p]
		var pp := _b_source if p == _P_SOURCE else _g_pos[p]
		for k in 26:
			var ni := _g_adj[base + k]
			if ni < 0 or _b_closed[ni] == 1:
				continue
			var nd := dp + pp.distance_to(_g_pos[ni])
			if nd > _b_max_len:
				continue
			if nd < _b_dist[ni] - 0.00001:
				_b_dist[ni] = nd
				_b_parent[ni] = p
				_heap_push(nd, ni)
	_b_usec += Time.get_ticks_usec() - t0
	return true


func _finish_build() -> void:
	_building = false
	_q_dist = _b_dist
	_q_parent = _b_parent
	_q_n = _q_dist.size()
	_q_source = _b_source
	_q_reached = _b_reached
	_q_build_ms = _b_usec / 1000.0
	_q_ready = true
	_hold_until_ms = 0
	_b_dist = PackedFloat32Array()
	_b_parent = PackedInt32Array()
	_b_closed = PackedByteArray()
	_corner = -1
	_cells_mesh_dirty = true
	graph_rebuilt.emit(_q_reached)


func _heap_push(k: float, v: int) -> void:
	_b_heap_k.append(k)
	_b_heap_v.append(v)
	var i := _b_heap_k.size() - 1
	while i > 0:
		var parent := (i - 1) >> 1
		if _b_heap_k[parent] <= k:
			break
		_b_heap_k[i] = _b_heap_k[parent]
		_b_heap_v[i] = _b_heap_v[parent]
		i = parent
	_b_heap_k[i] = k
	_b_heap_v[i] = v


func _heap_pop() -> int:
	var top := _b_heap_v[0]
	var last := _b_heap_k.size() - 1
	var k := _b_heap_k[last]
	var v := _b_heap_v[last]
	_b_heap_k.resize(last)
	_b_heap_v.resize(last)
	if last == 0:
		return top
	var i := 0
	while true:
		var l := i * 2 + 1
		if l >= last:
			break
		var r := l + 1
		var m := r if r < last and _b_heap_k[r] < _b_heap_k[l] else l
		if _b_heap_k[m] >= k:
			break
		_b_heap_k[i] = _b_heap_k[m]
		_b_heap_v[i] = _b_heap_v[m]
		i = m
	_b_heap_k[i] = k
	_b_heap_v[i] = v
	return top
#endregion


#region ROUTE

## Finds the corner the sound reaches the listener around.
func _solve(p: Vector3) -> void:
	_listener_pos = p
	var source := global_position
	var prev_state := _state
	var prev_corner := _corner
	if _los(source, p):
		_state = RouteState.DIRECT
		_corner = _P_SOURCE
	elif _q_ready and Time.get_ticks_msec() >= _hold_until_ms:
		_corner = _find_corner(p)
		_state = RouteState.ROUTED if _corner >= 0 else RouteState.NO_ROUTE
	else:
		_state = RouteState.NO_ROUTE
		_corner = _P_NONE

	# Route from the source to the listener.
	_route = PackedVector3Array()
	if _state == RouteState.DIRECT:
		_route.append(source)
	elif _state == RouteState.ROUTED:
		var chain := PackedVector3Array()
		var j := _corner
		var guard := 0
		while j >= 0 and guard < 512:
			chain.append(_g_pos[j])
			j = _q_parent[j]
			guard += 1
		chain.append(source)
		# Make sure nothing has closed along the way since the last fill.
		var prev := p
		for a in chain:
			if prev.distance_to(a) > cell_size * 1.75 and not _los(prev, a):
				# Something closed (a door). The fill is out of date, so stay
				# blocked until the next one rather than trying other corners
				# from it.
				_recheck_segment(prev, a)
				_hold_until_ms = Time.get_ticks_msec() + _HOLD_MS
				_state = RouteState.NO_ROUTE
				_corner = _P_NONE
				break
			prev = a
		if _state == RouteState.ROUTED:
			chain.reverse()
			_route = chain
	_route.append(p)
	if _state == RouteState.ROUTED:
		_tighten_corner()

	if _state != prev_state or _corner != prev_corner:
		_switched = true
	if _state != prev_state and _player != null:
		# Occlusion changes with the switch, so don't wait for the next update.
		_player.request_full_update()
	if _state != prev_state or _corner != prev_corner:
		if _state == RouteState.NO_ROUTE and prev_state != RouteState.NO_ROUTE:
			path_failed.emit(source, p)
		elif _state != RouteState.NO_ROUTE:
			path_updated.emit(_route, _state == RouteState.DIRECT)


## Cell centres sit up to half a cell away from the wall edge the sound really
## bends around. Slides the corner towards the straight line from the listener
## to the next point for as long as both legs stay clear, so it rests on the
## edge itself. That keeps the direction steady when the corner changes.
func _tighten_corner() -> void:
	var n := _route.size()
	var p := _route[n - 1]
	var q := _route[n - 2]
	var nx := _route[n - 3]
	var x := Geometry3D.get_closest_point_to_segment(q, p, nx)
	var lo := 0.0
	var hi := 1.0
	for _i in _TIGHTEN_STEPS:
		var mid := (lo + hi) * 0.5
		var c := q.lerp(x, mid)
		if _los(p, c) and _los(c, nx):
			lo = mid
		else:
			hi = mid
	_route[n - 2] = q.lerp(x, lo)


## The reached cell the listener can see that gives the shortest route.
## Looks at the cells around the listener and the corners they lead to.
func _find_corner(p: Vector3) -> int:
	var k := _world_to_cell(p)
	var cands := {}
	for radius in [1, 2]:
		for x in range(-radius, radius + 1):
			for y in range(-radius, radius + 1):
				for z in range(-radius, radius + 1):
					var i: int = _g_index.get(k + Vector3i(x, y, z), -1)
					if i < 0 or i >= _q_n or _q_dist[i] >= _INF:
						continue
					# The cell, its corner and the corner before that.
					var j := i
					for _d in 3:
						if j < 0:
							break
						cands[j] = true
						j = _q_parent[j]
		if not cands.is_empty():
			break
	if cands.is_empty():
		return -1
	var order: Array = []
	for j in cands:
		order.append([p.distance_to(_g_pos[j]) + _q_dist[j], j])
	order.sort_custom(func(a, b): return a[0] < b[0])
	for n in mini(order.size(), 8):
		var j: int = order[n][1]
		if _los(p, _g_pos[j]):
			return j
	return -1


## Moves the player and hands it the route length, bend loss and filter.
func _place(player: SpatialAudioPlayer3D, delta: float) -> void:
	var source := global_position
	var p := _listener_pos
	if _state == RouteState.NO_ROUTE:
		_blend_valid = false
		_route_length = p.distance_to(source)
		_bend_deg = 0.0
		_emitter = source
		player.global_position = source
		player.clear_external_distance()
		player.set_external_lowpass(-1.0)
		player.clear_external_volume_db_offset()
		_publish_debug(player)
		audio_proxy_position_updated.emit(_emitter)
		return

	# Where the sound comes from this frame, before any blending.
	var n := _route.size()
	var q: Vector3 = _route[n - 2]
	var to_q := q - p
	var lq := to_q.length()
	var length := lq
	for i in range(n - 2):
		length += _route[i].distance_to(_route[i + 1])
	var next := source
	if n >= 3:
		next = _route[n - 3]
	var aim := q
	if lq < _NEAR_DISTANCE and _state == RouteState.ROUTED:
		# Close to the corner, look past it along the route so walking
		# around it turns the sound smoothly.
		var ahead := next - q
		if ahead.length() > 0.001:
			aim = q + ahead.normalized() * minf(_NEAR_DISTANCE - lq, ahead.length())
	var dir := aim - p
	if dir.length() < 0.001:
		dir = source - p
	if dir.length() < 0.001:
		dir = Vector3.FORWARD
	dir = dir.normalized()
	var bend := 0.0
	if _state == RouteState.ROUTED:
		if lq > 0.001:
			bend = _turn(to_q, next - q)
		for i in range(1, n - 2):
			bend += _turn(_route[i] - _route[i - 1], _route[i + 1] - _route[i])
	bend = rad_to_deg(bend)

	# A new corner, or a switch between direct and routed, jumps the result.
	# Blend out only that jump; the listener's own movement still applies
	# straight away.
	if _switched and _blend_valid and smoothing > 0.0:
		_blend_rot = Quaternion(dir, _out_dir) if not dir.is_equal_approx(_out_dir) else Quaternion.IDENTITY
		_blend_len = _out_length - length
		_blend_bend = _out_bend - bend
		_blend_t = 0.0
	_switched = false
	_blend_valid = true
	var w := 0.0
	if smoothing > 0.0 and _blend_t < smoothing:
		_blend_t += delta
		w = 1.0 - smoothstep(0.0, smoothing, _blend_t)
	if w > 0.0:
		dir = (Quaternion.IDENTITY.slerp(_blend_rot, w) * dir).normalized()
		length += _blend_len * w
		bend = maxf(bend + _blend_bend * w, 0.0)
	_out_dir = dir
	_out_length = length
	_out_bend = bend
	_route_length = length
	_bend_deg = bend

	# Sit along that direction, in front of any wall.
	var e := _route_length
	var hit := _hit_distance(p, p + dir * _route_length)
	if hit >= 0.0:
		e = maxf(hit - _EMITTER_MARGIN, _MIN_EMITTER_DISTANCE)
	_emitter = p + dir * e
	player.global_position = _emitter

	player.set_external_distance(_route_length)
	var turns := _bend_deg / 90.0
	player.set_external_volume_db_offset(-bend_loss_db * turns)
	if turns > 0.01 and bend_lowpass_hz < 19999.0:
		var hz := 20000.0 * pow(bend_lowpass_hz / 20000.0, turns)
		player.set_external_lowpass(maxf(hz, 150.0))
	else:
		player.set_external_lowpass(-1.0)
	_publish_debug(player)
	audio_proxy_position_updated.emit(_emitter)


static func _turn(a: Vector3, b: Vector3) -> float:
	if a.length_squared() < 0.000001 or b.length_squared() < 0.000001:
		return 0.0
	return a.angle_to(b)


func _publish_debug(player: SpatialAudioPlayer3D) -> void:
	if not player.display_debug_info:
		return
	player.set_external_navigation_debug_data(true, {
		"agent_name": name,
		"state": RouteState.keys()[_state],
		"route_length": _route_length,
		"direct_distance": _listener_pos.distance_to(global_position),
		"corners": maxi(_route.size() - 2, 0),
		"bend_degrees": _bend_deg,
		"emitter_distance": _listener_pos.distance_to(_emitter),
		"cells": _q_reached,
		"cell_size": cell_size,
		"build_ms": _q_build_ms,
		"building": _building,
		"keys": "%s route   %s cells" % [OS.get_keycode_string(debug_toggle_route_key), OS.get_keycode_string(debug_toggle_cells_key)],
	})
#endregion


#region DEBUG DRAWING

func _draw_debug() -> void:
	if debug_draw_route:
		if _debug_instance == null:
			_debug_mesh = ImmediateMesh.new()
			_debug_instance = _make_debug_instance("RouteDebug", _debug_mesh)
		_debug_instance.visible = true
		_debug_mesh.clear_surfaces()
		_debug_mesh.surface_begin(Mesh.PRIMITIVE_LINES)
		var col := Color(0.3, 1.0, 0.45)
		if _state == RouteState.DIRECT:
			col = Color(0.3, 0.8, 1.0)
		elif _state == RouteState.NO_ROUTE:
			col = Color(1.0, 0.3, 0.3)
		for i in range(_route.size() - 1):
			_line(_route[i], _route[i + 1], col)
		var m := Color(1.0, 0.3, 0.9)
		var s := 0.18
		_line(_emitter - Vector3(s, 0, 0), _emitter + Vector3(s, 0, 0), m)
		_line(_emitter - Vector3(0, s, 0), _emitter + Vector3(0, s, 0), m)
		_line(_emitter - Vector3(0, 0, s), _emitter + Vector3(0, 0, s), m)
		_line(_listener_pos, _emitter, Color(m, 0.5))
		_debug_mesh.surface_end()
	elif _debug_instance != null:
		_debug_instance.visible = false

	if debug_draw_cells and _q_ready:
		if _cells_instance == null:
			_cells_mesh = ImmediateMesh.new()
			_cells_instance = _make_debug_instance("CellsDebug", _cells_mesh)
		_cells_instance.visible = true
		if _cells_mesh_dirty:
			_cells_mesh_dirty = false
			_cells_mesh.clear_surfaces()
			_cells_mesh.surface_begin(Mesh.PRIMITIVE_LINES)
			var max_d := maxf(_route_range(), 0.001)
			var h := cell_size * 0.12
			var any := false
			for i in _q_n:
				if _q_dist[i] >= _INF:
					continue
				var c := Color.from_hsv(0.55 - 0.55 * clampf(_q_dist[i] / max_d, 0.0, 1.0), 0.8, 1.0, 0.7)
				var pt := _g_pos[i]
				_line(pt - Vector3(h, 0, 0), pt + Vector3(h, 0, 0), c, _cells_mesh)
				_line(pt - Vector3(0, 0, h), pt + Vector3(0, 0, h), c, _cells_mesh)
				any = true
			if not any:
				_line(global_position, global_position, Color.WHITE, _cells_mesh)
			_cells_mesh.surface_end()
	elif _cells_instance != null:
		_cells_instance.visible = false
	_draw_range(debug_draw_cells)


## Rings around the source at the fill range, and at the audible range when the
## fill stops short of it.
func _draw_range(show: bool) -> void:
	if not show:
		if _range_instance != null:
			_range_instance.visible = false
		return
	if _range_instance == null:
		_range_mesh = ImmediateMesh.new()
		_range_instance = _make_debug_instance("RangeDebug", _range_mesh)
	_range_instance.visible = true
	_range_mesh.clear_surfaces()
	_range_mesh.surface_begin(Mesh.PRIMITIVE_LINES)
	var o := global_position
	var r := _route_range()
	_rings(o, r, Color(0.3, 1.0, 0.45, 0.6))
	var heard := _audible_range()
	if heard > r + 0.01:
		_rings(o, heard, Color(1.0, 0.55, 0.0, 0.3))
	_range_mesh.surface_end()


func _rings(o: Vector3, r: float, c: Color) -> void:
	const SEGMENTS := 64
	var axes := [[Vector3.RIGHT, Vector3.BACK], [Vector3.RIGHT, Vector3.UP], [Vector3.BACK, Vector3.UP]]
	for pair in axes:
		var a: Vector3 = pair[0]
		var b: Vector3 = pair[1]
		var prev := o + a * r
		for i in range(1, SEGMENTS + 1):
			var t := TAU * i / SEGMENTS
			var pt := o + (a * cos(t) + b * sin(t)) * r
			_line(prev, pt, c, _range_mesh)
			prev = pt


func _make_debug_instance(node_name: String, mesh: ImmediateMesh) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = node_name
	mi.mesh = mesh
	mi.top_level = true
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.vertex_color_use_as_albedo = true
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.no_depth_test = true
	mi.material_override = mat
	add_child(mi, false, Node.INTERNAL_MODE_BACK)
	mi.global_transform = Transform3D.IDENTITY
	return mi


func _line(a: Vector3, b: Vector3, c: Color, mesh: ImmediateMesh = null) -> void:
	var m := mesh if mesh != null else _debug_mesh
	m.surface_set_color(c)
	m.surface_add_vertex(a)
	m.surface_set_color(c)
	m.surface_add_vertex(b)
#endregion
