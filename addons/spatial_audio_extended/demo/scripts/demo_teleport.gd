extends Node3D
## Button that sends the player to a marker, facing the way the marker faces.
## The maze has one at its goal, so you don't have to find your way back out.

@export var prompt := "Back to the entrance"
@export var player: NodePath
## Where the player lands. Its -Z axis is the way they face.
@export var target: NodePath


func get_prompt() -> String:
	return prompt


func interact() -> void:
	var body := get_node_or_null(player) as CharacterBody3D
	var to := get_node_or_null(target) as Node3D
	if body == null or to == null:
		return
	body.global_position = to.global_position
	body.velocity = Vector3.ZERO
	# The controller turns its head, not its body, so face the marker's way with the head and look level.
	var head := body.get("HEAD") as Node3D
	if head != null:
		head.rotation = Vector3(0.0, to.global_rotation.y, 0.0)
