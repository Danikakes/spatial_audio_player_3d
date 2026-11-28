extends Node3D
## Speaker model. The ring's emissive material glows while its player is
## playing. Give each speaker its own ring material in the scene.

@export var player: NodePath
@export var ring: NodePath
## Optional fireball mesh shown by flash(). Give it its own transparent material.
@export var blast: NodePath
@export var idle_glow := 0.2
@export var playing_glow := 2.2

var _mat: StandardMaterial3D
var _player: AudioStreamPlayer3D
var _glow := 0.0


func _ready() -> void:
	_player = get_node_or_null(player) as AudioStreamPlayer3D
	var mesh := get_node_or_null(ring) as MeshInstance3D
	if mesh != null:
		_mat = mesh.material_override as StandardMaterial3D


func _process(delta: float) -> void:
	if _mat == null:
		return
	var target := idle_glow
	if _player != null and _player.playing:
		target = playing_glow + sin(Time.get_ticks_msec() * 0.008) * 0.6
	_glow = lerpf(_glow, target, minf(delta * 10.0, 1.0))
	_mat.emission_energy_multiplier = _glow


## Short bright pulse, used when a one-shot sound fires.
func flash() -> void:
	_glow = 8.0
	var ball := get_node_or_null(blast) as MeshInstance3D
	if ball == null:
		return
	var mat := ball.material_override as StandardMaterial3D
	ball.visible = true
	ball.scale = Vector3.ONE * 0.4
	var t := create_tween().set_parallel()
	t.tween_property(ball, "scale", Vector3.ONE * 2.4, 0.6).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_EXPO)
	if mat != null:
		mat.albedo_color.a = 1.0
		t.tween_property(mat, "albedo_color:a", 0.0, 0.6).set_ease(Tween.EASE_IN)
	t.chain().tween_callback(ball.hide)
