extends PathFollow3D
## Flies its children around the parent Path3D at a steady speed, bobbing a
## little, so the speaker's rays are cast again from a new spot every update.

## Metres per second along the path.
@export var speed := 4.0
## Height of the bob, in metres.
@export var bob_height := 0.35
## Seconds per bob.
@export var bob_period := 2.6
## Optional child that bobs. The path follow itself stays on the path.
@export var body: NodePath

var _body: Node3D
var _time := 0.0


func _ready() -> void:
	loop = true
	_body = get_node_or_null(body) as Node3D


func _process(delta: float) -> void:
	progress += speed * delta
	if _body != null:
		_time += delta
		_body.position.y = sin(_time * TAU / bob_period) * bob_height
