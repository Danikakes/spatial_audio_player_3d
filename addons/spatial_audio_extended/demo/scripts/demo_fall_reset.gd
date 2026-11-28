extends Area3D
## Sits under the level. Sends the player back to the spawn point if they
## fall off the map.

## Where the player goes back to.
@export var spawn: NodePath


func _ready() -> void:
	body_entered.connect(_on_body_entered)


func _on_body_entered(body: Node3D) -> void:
	if not body is CharacterBody3D:
		return
	var target := get_node_or_null(spawn) as Node3D
	if target == null:
		return
	body.global_transform = target.global_transform
	(body as CharacterBody3D).velocity = Vector3.ZERO
