@tool
@icon("images/audio_path_area_3d.svg")
extends Area3D
class_name AudioPathArea3D
## Keeps a [SpatialReflectionNavigationAgent3D]'s fill inside shapes you size
## in the editor, such as the rooms of a building.
##
## Optional. Add it as a child of the agent, or anywhere in the level and
## assign it to the agent's [member SpatialReflectionNavigationAgent3D.path_area].
## Give it [CollisionShape3D] children and size them like any collision shape.
## It uses boxes, spheres, cylinders and capsules.
## [br][br]
## Cells outside every shape count as solid, so sound only travels around
## corners inside the area. Outside it, the sound isn't routed and only
## occlusion applies.
## [br][br]
## Only the shapes are used. The area doesn't watch for bodies or other areas,
## and it sits on no physics layers.


func _init() -> void:
	monitoring = false
	monitorable = false
	collision_layer = 0
	collision_mask = 0


func _notification(what: int) -> void:
	if what == NOTIFICATION_CHILD_ORDER_CHANGED and Engine.is_editor_hint():
		update_configuration_warnings()


func _get_configuration_warnings() -> PackedStringArray:
	var w := PackedStringArray()
	var usable := 0
	var skipped := 0
	for c in get_children():
		var cs := c as CollisionShape3D
		if cs == null or cs.shape == null:
			continue
		if _shape_size(cs.shape) == Vector3.INF:
			skipped += 1
		else:
			usable += 1
	if usable == 0:
		w.append("Add a CollisionShape3D child with a box, sphere, cylinder or capsule shape. Without one, the area doesn't limit the fill.")
	elif skipped > 0:
		w.append("Only box, sphere, cylinder and capsule shapes are used. The other shapes are skipped.")
	return w


## True when a point in world space is inside one of the area's shapes.
func has_point(point: Vector3) -> bool:
	for pair in _get_shapes()[0]:
		if _inside_shape(pair[0], pair[1] * point):
			return true
	return false


## The shapes the agent tests cells against, as [Shape3D, world to shape
## transform] pairs, and a key that changes when a shape is added, removed,
## resized or moved.
func _get_shapes() -> Array:
	var shapes: Array = []
	var key: Array = []
	for c in get_children():
		var cs := c as CollisionShape3D
		if cs == null or cs.disabled or cs.shape == null:
			continue
		var size := _shape_size(cs.shape)
		if size == Vector3.INF:
			continue
		var xf := cs.global_transform
		shapes.append([cs.shape, xf.affine_inverse()])
		key.append([cs.shape, size, xf])
	return [shapes, key]


## The sizes that define a shape, or Vector3.INF for shapes the area can't use.
static func _shape_size(s: Shape3D) -> Vector3:
	if s is BoxShape3D:
		return (s as BoxShape3D).size
	if s is SphereShape3D:
		return Vector3((s as SphereShape3D).radius, 0.0, 0.0)
	if s is CylinderShape3D:
		return Vector3((s as CylinderShape3D).radius, (s as CylinderShape3D).height, 0.0)
	if s is CapsuleShape3D:
		return Vector3((s as CapsuleShape3D).radius, (s as CapsuleShape3D).height, 0.0)
	return Vector3.INF


## Whether a point, in the shape's own space, is inside the shape.
static func _inside_shape(s: Shape3D, p: Vector3) -> bool:
	if s is BoxShape3D:
		var h := (s as BoxShape3D).size * 0.5
		return absf(p.x) <= h.x and absf(p.y) <= h.y and absf(p.z) <= h.z
	if s is SphereShape3D:
		return p.length() <= (s as SphereShape3D).radius
	if s is CylinderShape3D:
		var cyl := s as CylinderShape3D
		return absf(p.y) <= cyl.height * 0.5 and Vector2(p.x, p.z).length() <= cyl.radius
	if s is CapsuleShape3D:
		var cap := s as CapsuleShape3D
		var half := maxf(cap.height * 0.5 - cap.radius, 0.0)
		return Vector3(p.x, p.y - clampf(p.y, -half, half), p.z).length() <= cap.radius
	return false
