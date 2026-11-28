extends CanvasLayer
## Sound Lab HUD: the current station, live values from the focused player,
## the effects A/B state and key hints. The layout lives in the scene; this
## script only fills it in.

const CURVE_NAMES := ["Linear", "Logarithmic", "Inverse", "Log Reverse", "Natural Sound", "User Defined"]

@export var badge_on_style: StyleBox
@export var badge_off_style: StyleBox

@onready var _card: Control = %Card
@onready var _accent_bar: ColorRect = %AccentBar
@onready var _title: Label = %Title
@onready var _desc: Label = %Description
@onready var _tips: Label = %Tips
@onready var _readout: Control = %Readout
@onready var _source: Label = %SourceValue
@onready var _distance: Label = %DistanceValue
@onready var _level: Label = %LevelValue
@onready var _walls_label: Label = %WallsValue
@onready var _lowpass: Label = %LowpassValue
@onready var _reverb: Label = %ReverbValue
@onready var _air_label: Label = %AirValue
@onready var _curve_key: Label = %CurveKey
@onready var _curve: Label = %CurveValue
@onready var _level_bar: ProgressBar = %LevelBar
@onready var _graph: Control = %CurveGraph
@onready var _badge: PanelContainer = %Badge
@onready var _badge_label: Label = %BadgeLabel
@onready var _prompt: Control = %Prompt
@onready var _prompt_label: Label = %PromptLabel

var _focus: SpatialAudioPlayer3D
var _walls := 0
var _cutoff := 20000.0
var _room := 0.0
var _wet := 0.0
var _air := 20000.0


func _ready() -> void:
	show_zone(null)
	set_effects(not SpatialAudioPlayer3D.global_effects_disabled)
	set_prompt("")


func show_zone(zone: Area3D) -> void:
	if zone == null:
		_card.visible = false
		set_focus(null)
		return
	_card.visible = true
	_title.text = zone.title
	_desc.text = zone.description
	_tips.text = "\n".join(zone.tips)
	_tips.visible = not zone.tips.is_empty()
	_accent_bar.color = zone.accent
	_graph.visible = zone.curve_keys
	_curve_key.visible = zone.curve_keys
	_curve.visible = zone.curve_keys
	_graph.accent = zone.accent
	var fill := _level_bar.get_theme_stylebox("fill") as StyleBoxFlat
	if fill != null:
		fill.bg_color = zone.accent
	set_focus(zone.get_focus())


func set_focus(player: SpatialAudioPlayer3D) -> void:
	if _focus != null and is_instance_valid(_focus):
		if _focus.occlusion_changed.is_connected(_on_occlusion_changed):
			_focus.occlusion_changed.disconnect(_on_occlusion_changed)
			_focus.reverb_updated.disconnect(_on_reverb_updated)
			_focus.air_absorption_updated.disconnect(_on_air_absorption_updated)
	_focus = player
	_graph.player = player
	_readout.visible = player != null
	if player == null:
		return
	# Seed with the current values, then follow the player's signals.
	_walls = int(player.get("_last_wall_count"))
	_cutoff = float(player.get("_target_lowpass_cutoff"))
	_room = float(player.get("_target_reverb_room_size"))
	_wet = float(player.get("_target_reverb_wetness"))
	_air = float(player.get("_target_air_absorption_cutoff"))
	player.occlusion_changed.connect(_on_occlusion_changed)
	player.reverb_updated.connect(_on_reverb_updated)
	player.air_absorption_updated.connect(_on_air_absorption_updated)


func set_effects(on: bool) -> void:
	_badge.add_theme_stylebox_override("panel", badge_on_style if on else badge_off_style)
	_badge_label.text = "EFFECTS ON   F1" if on else "EFFECTS OFF   F1"


func set_prompt(text: String) -> void:
	_prompt.visible = text != ""
	_prompt_label.text = "E   " + text


func _process(_delta: float) -> void:
	if _focus == null or not is_instance_valid(_focus) or not _readout.visible:
		return
	# The distance the player hears, which follows the route around corners.
	var dist := _focus.get_listener_distance()
	_source.text = _focus.get_parent().name if _focus.name == "Audio" else _focus.name
	_distance.text = "%.1f m" % dist if dist >= 0.0 else "-"
	var playing := _focus.playing
	_level.text = ("%.1f dB" % _focus.volume_db) if playing else "silent"
	_level_bar.value = clampf(db_to_linear(_focus.volume_db), 0.0, 1.0) if playing else 0.0
	_walls_label.text = "none" if _walls == 0 else str(_walls)
	# Walls plus the darkening a routed sound gets from bending around corners.
	var cutoff := minf(_cutoff, float(_focus.get("_external_lowpass_hz")))
	_lowpass.text = "open" if cutoff >= 19900.0 else "%d Hz" % int(cutoff)
	_reverb.text = "off" if not _focus.room_size_reverb else "size %.2f   wet %.2f" % [_room, _wet]
	_air_label.text = "off" if not _focus.enable_air_absorption else "%d Hz" % int(_air)
	_curve.text = CURVE_NAMES[_focus.attenuation_function]
	if SpatialAudioPlayer3D.global_effects_disabled:
		_lowpass.text += "  (bypassed)"
		_reverb.text = "bypassed"
	_graph.distance = dist
	_graph.queue_redraw()


func _on_occlusion_changed(wall_count, cutoff_hz) -> void:
	_walls = wall_count
	_cutoff = cutoff_hz


func _on_reverb_updated(room_size, wetness, _damping) -> void:
	_room = room_size
	_wet = wetness


func _on_air_absorption_updated(cutoff_hz) -> void:
	_air = cutoff_hz
