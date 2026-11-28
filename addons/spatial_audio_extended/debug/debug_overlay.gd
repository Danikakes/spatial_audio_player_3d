extends CanvasLayer
## Holds the debug panels of every SpatialAudioPlayer3D in one scroll list.
## The mouse wheel scrolls the list from anywhere on screen, even while the
## mouse is captured, and the nearest sources are kept at the top.

## Pixels the list moves per wheel step.
const SCROLL_STEP := 64.0
## Seconds between re-sorting the panels by distance.
const SORT_INTERVAL := 0.25

@onready var _scroll: ScrollContainer = %DebugScroll
@onready var _list: VBoxContainer = %SourceList

var _sort_left := 0.0


func _input(event: InputEvent) -> void:
	var wheel := event as InputEventMouseButton
	if wheel == null or not wheel.pressed:
		return
	var dir := 0.0
	if wheel.button_index == MOUSE_BUTTON_WHEEL_UP:
		dir = -1.0
	elif wheel.button_index == MOUSE_BUTTON_WHEEL_DOWN:
		dir = 1.0
	else:
		return
	# Over the list with a free mouse, the list scrolls itself.
	if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED and _scroll.get_global_rect().has_point(wheel.position):
		return
	var step := SCROLL_STEP * (wheel.factor if wheel.factor > 0.0 else 1.0)
	_scroll.scroll_vertical += int(dir * step)


func _process(delta: float) -> void:
	_sort_left -= delta
	if _sort_left > 0.0:
		return
	_sort_left = SORT_INTERVAL
	_sort_by_distance()


## Puts the panels of the closest sources first.
func _sort_by_distance() -> void:
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var from := cam.global_position
	var panels: Array = []
	for p in _list.get_children():
		var source := p.get_meta(&"source", null) as Node3D
		var d := INF
		if source != null and is_instance_valid(source) and source.is_inside_tree():
			d = from.distance_squared_to(source.global_position)
		panels.append([d, p])
	panels.sort_custom(func(a, b): return a[0] < b[0])
	for i in panels.size():
		if panels[i][1].get_index() != i:
			_list.move_child(panels[i][1], i)
