extends Node3D
## Hinged door. Press E to open or close it. The door is a real collider, so
## closing it changes occlusion and the sound's path.

@export var open_angle := 100.0
@export var duration := 0.45
@export var open := false

var _tween: Tween


func _ready() -> void:
	rotation_degrees.y = open_angle if open else 0.0


func get_prompt() -> String:
	return "Close door" if open else "Open door"


func interact() -> void:
	open = not open
	if _tween != null:
		_tween.kill()
	_tween = create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_tween.tween_property(self, "rotation_degrees:y", open_angle if open else 0.0, duration)
