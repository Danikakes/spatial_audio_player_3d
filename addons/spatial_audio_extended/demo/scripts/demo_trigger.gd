extends Node3D
## Button that fires a one-shot sound with play_with_delay(). The flash shows
## up at once and the sound arrives later, like real thunder.

signal fired(player: SpatialAudioPlayer3D)

@export var prompt := "Fire"
@export var player: NodePath
## Optional light at the source that flashes when fired.
@export var flash_light: NodePath
## Optional demo_speaker or similar node with a flash() method.
@export var flash_target: NodePath


func get_prompt() -> String:
	return prompt


func interact() -> void:
	var p := get_node_or_null(player) as SpatialAudioPlayer3D
	if p == null:
		return
	p.play_with_delay()
	fired.emit(p)
	var light := get_node_or_null(flash_light) as Light3D
	if light != null:
		light.light_energy = 40.0
		create_tween().tween_property(light, "light_energy", 0.0, 0.35)
	var target := get_node_or_null(flash_target)
	if target != null and target.has_method("flash"):
		target.flash()
