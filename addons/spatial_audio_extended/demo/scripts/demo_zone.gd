extends Area3D
## One station of the Sound Lab. Starts its sounds when the player walks in,
## stops them on the way out and tells the HUD what to show.

signal zone_entered(zone: Area3D)
signal zone_exited(zone: Area3D)

@export var title := ""
@export_multiline var description := ""
@export var tips: PackedStringArray = []
@export var accent := Color(0.3, 0.8, 1.0)
## Players started on enter and stopped on exit. Looping is handled here so
## any stream can be used.
@export var players: Array[NodePath] = []
## The player whose values the HUD shows.
@export var focus_player: NodePath
## Keep looping the players while the zone is active.
@export var loop_players := true
## Stop the players when the player leaves.
@export var stop_on_exit := true
## Number keys 1-6 switch the focus player's attenuation curve.
@export var curve_keys := false

var active := false
var _bodies := 0


func _ready() -> void:
	add_to_group(&"demo_zone")
	monitorable = false
	body_entered.connect(_on_body_entered)
	body_exited.connect(_on_body_exited)
	for p in get_players():
		p.finished.connect(_on_player_finished.bind(p))


func get_players() -> Array[SpatialAudioPlayer3D]:
	var out: Array[SpatialAudioPlayer3D] = []
	for path in players:
		var p := get_node_or_null(path) as SpatialAudioPlayer3D
		if p != null:
			out.append(p)
	return out


func get_focus() -> SpatialAudioPlayer3D:
	return get_node_or_null(focus_player) as SpatialAudioPlayer3D


func _on_body_entered(body: Node3D) -> void:
	if not body is CharacterBody3D:
		return
	_bodies += 1
	if _bodies > 1:
		return
	active = true
	for p in get_players():
		if not p.playing:
			p.play()
	zone_entered.emit(self)


func _on_body_exited(body: Node3D) -> void:
	if not body is CharacterBody3D:
		return
	_bodies = maxi(_bodies - 1, 0)
	if _bodies > 0:
		return
	active = false
	if stop_on_exit:
		for p in get_players():
			p.stop()
	zone_exited.emit(self)


func _on_player_finished(p: SpatialAudioPlayer3D) -> void:
	if active and loop_players:
		p.play()
