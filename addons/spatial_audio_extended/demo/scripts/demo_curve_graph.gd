extends Control
## Draws the focused player's attenuation curve and where the listener is on it.

var player: SpatialAudioPlayer3D
var distance := -1.0
var accent := Color(0.3, 0.8, 1.0)


func _draw() -> void:
	var r := Rect2(Vector2(0, 4), size - Vector2(0, 22))
	draw_rect(r, Color(1, 1, 1, 0.04))
	if player == null or not is_instance_valid(player):
		return
	var outer := player.inner_radius + player.falloff_distance
	if outer <= 0.0:
		return
	var steps := 64
	var pts := PackedVector2Array()
	for i in steps + 1:
		var d := outer * float(i) / steps
		pts.append(Vector2(r.position.x + r.size.x * d / outer, r.end.y - r.size.y * _gain(d)))
	draw_polyline(pts, accent, 2.0, true)
	var inner_x := r.position.x + r.size.x * player.inner_radius / outer
	draw_line(Vector2(inner_x, r.position.y), Vector2(inner_x, r.end.y), Color(1, 1, 1, 0.15), 1.0)
	var font := get_theme_default_font()
	var grey := Color(0.55, 0.6, 0.68)
	draw_string(font, Vector2(r.position.x, size.y - 2), "0 m", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, grey)
	draw_string(font, Vector2(r.end.x - 60, size.y - 2), "%d m" % int(outer), HORIZONTAL_ALIGNMENT_RIGHT, 60, 12, grey)
	if distance >= 0.0:
		var dx := clampf(distance, 0.0, outer)
		draw_circle(Vector2(r.position.x + r.size.x * dx / outer, r.end.y - r.size.y * _gain(dx)), 5.0, Color.WHITE)


func _gain(d: float) -> float:
	if d <= player.inner_radius:
		return 1.0
	var alpha := clampf((d - player.inner_radius) / maxf(player.falloff_distance, 0.001), 0.0, 1.0)
	return clampf(player.call("_apply_attenuation_function", alpha), 0.0, 1.0)
