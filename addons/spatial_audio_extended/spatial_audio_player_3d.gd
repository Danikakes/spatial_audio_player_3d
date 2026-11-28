@tool
@icon("images/spatial_audio_player_3d.svg")
extends AudioStreamPlayer3D
class_name SpatialAudioPlayer3D
## `SpatialAudioPlayer3D` is an advanced, drop-in replacement for Godot's [AudioStreamPlayer3D] that provides physically-inspired, real-time spatial audio effects for immersive 3D games.
##
## Features:
## - Customizable distance attenuation with multiple falloff curves, inner/falloff radii, and user-defined curves.
## - Real-time room size and reverb estimation using omni-directional raycasts, with support for surface absorption and reflections.
## - Wall occlusion simulation with multi-wall detection, lowpass filtering, and volume reduction, including material-based transmission and absorption.
## - Air absorption (distance-based high-frequency rolloff) with linear or logarithmic scaling.
## - Sound speed delay for realistic propagation of one-shot sounds.
## - Debug overlay and runtime visualization tools for rays, radii, and playback state.
## - Rich signal set for zone transitions, occlusion, reverb, air absorption, playback, and diagnostics.
## - All key parameters are exposed as exports for easy tuning in the Godot editor.
##
## Usage:
## - Add this node in place of [AudioStreamPlayer3D] for any 3D sound that needs advanced spatialization.
## - Configure attenuation, reverb, occlusion, and debug options via the Inspector.
## - Connect to signals for gameplay, analytics, or UI feedback on spatial audio events.
##
## [b]Key inherited parameters to be aware of:[/b][br]
## - [param volume_db]: Managed internally — editing it directly has no effect.[br]
## - [param max_db]: Controls the maximum loudness of the stream.[br]
## - [param unit_size]: The radius at which the sound plays at full volume.[br]
## - [param max_distance]: The furthest distance at which the sound is audible. Should be equal to or greater than [param max_raycast_distance].[br]

## Signals
## Attenuation / zone transitions
## Emitted when a listener enters the inner (full-volume) radius.
signal inner_radius_entered(listener)
## Emitted when a listener leaves the inner (full-volume) radius.
signal inner_radius_exited(listener)
## Emitted when a listener enters the falloff zone (between inner and outer).
signal falloff_zone_entered(listener)
## Emitted when a listener exits the falloff zone.
signal falloff_zone_exited(listener)
## Emitted when a listener becomes audible (enters outer boundary).
signal attenuation_zone_entered(listener)
## Emitted when a listener becomes inaudible (leaves outer boundary).
signal attenuation_zone_exited(listener)

## Occlusion signals
## Emitted when occlusion parameters change. Args: `wall_count (int)`, `cutoff_hz (float)`.
signal occlusion_changed(wall_count, cutoff_hz)
## Emitted when the audio becomes occluded by one or more walls. Args: `listener`, `wall_count (int)`.
signal audio_occluded(listener, wall_count)
## Emitted when occlusion clears and the audio becomes unoccluded. Args: `listener`.
signal audio_unoccluded(listener)

## Reverb / air absorption updates
## Emitted when reverb targets change. Args: `room_size (float)`, `wetness (float)`, `damping (float)`.
signal reverb_updated(room_size, wetness, damping)
## Emitted when room size or wetness changes (higher-level reverb zone change).
signal reverb_zone_changed(room_size, wetness)
## Emitted when air-absorption lowpass cutoff changes. Args: `cutoff_hz (float)`.
signal air_absorption_updated(cutoff_hz)
## Emitted when the air-absorption zone changes (min/max thresholds crossed).
signal air_absorption_zone_changed(cutoff_hz)

## Misc playback / debug signals
## Emitted periodically when listener distance changes significantly. Args: `distance (float)`.
signal listener_distance_changed(distance)
## Emitted when playback actually starts (immediate or deferred).
signal spatial_audio_playback_started()
## Emitted when playback is stopped.
signal spatial_audio_playback_stopped()
## Emitted when the debug overlay visibility is toggled. Args: `visible (bool)`.
signal debug_overlay_toggled(visible)
## Emits a compact diagnostics dictionary when the debug overlay is shown.
## Example keys: `distance`, `volume_db_target`, `lowpass_cutoff`, `reverb_room_size`, `wall_count`.
signal spatial_audio_debug(info)

## Emitted when an occlusion ray collides with a surface. Args: `hit_position (Vector3)`, `from_position (Vector3)`, `collider (Node)`, `listener (Node)`
signal occlusion_ray_collided(hit_position, from_position, collider, listener)
## Emitted when a reverb/reflection ray collides with a surface. Args: `hit_position (Vector3)`, `from_position (Vector3)`, `collider (Node)`
signal reverb_ray_collided(hit_position, from_position, collider)


## How the omni-directional room-sensing rays are distributed around
## the emitter.
enum RayDistribution {
	CLASSIC,          ## 10 predefined rays (cardinal + diagonal + up/down).
	FIBONACCI_SPHERE, ## Evenly distributed rays using a Fibonacci sphere.
	SHAPE_SCATTER, ## Rays scattered outward from a given collision shape.
}

## The falloff curve used to calculate volume attenuation between the
## inner radius and the outer boundary (inner_radius + falloff_distance).
enum AttenuationFunction {
	LINEAR,        ## Volume decreases at a constant rate with distance.
	LOGARITHMIC,   ## Greater volume changes at close distances, lesser at far.
	INVERSE,       ## Like Logarithmic but more exaggerated; only audible very close.
	LOG_REVERSE,   ## Lesser volume changes close, dramatic changes far away.
	NATURAL_SOUND, ## Middle-ground between Logarithmic and Inverse; closest to reality.
	USER_DEFINED,  ## Use a custom attenuation curve provided by the user.
}

## Per-wall high-frequency transmission loss (dB) from the last occlusion update.
var _last_wall_losses_db: Array[float] = []
## Per-ray average absorption per band (x = low, y = mid, z = high). x < 0 = no material hit.
var _ray_band_absorptions: Array[Vector3] = []
## Last cutoff sent with occlusion_changed.
var _last_emitted_occlusion_cutoff := -1.0
#region EXPORTS

## How the room-sensing rays are arranged around the emitter.
## [b]Classic[/b] uses 10 fixed directions; [b]Fibonacci Sphere[/b] distributes
## rays evenly over a sphere for more uniform coverage.
@export var ray_distribution : RayDistribution = RayDistribution.CLASSIC :
	set(value):
		ray_distribution = value
		notify_property_list_changed()
		if _setup_complete:
			_rebuild_raycasts()

## Number of omni-directional rays when using [b]Fibonacci Sphere[/b] distribution.
## More rays = better room-size estimation at higher CPU cost.
## Ignored in [b]Classic[/b] mode (always 10 rays).
@export_range(4, 128, 1) var fibonacci_ray_count : int = 8 :
	set(value):
		fibonacci_ray_count = value
		if _setup_complete and ray_distribution == RayDistribution.FIBONACCI_SPHERE:
			_rebuild_raycasts()

## The collision-shape (or any Node3D) used as the scattering origin. Rays
## will be positioned around this node and fired outward. If
## empty, rays will be scattered around this node's global origin.
@export var scatter_shape : Node3D = null :
	set(value):
		scatter_shape = value
		if _setup_complete and ray_distribution == RayDistribution.SHAPE_SCATTER:
			_rebuild_raycasts()


## Number of rays when using the collision-shape random distribution.
@export_range(1, 256, 1) var shape_ray_count : int = 32 :
	set(value):
		shape_ray_count = value
		if _setup_complete and ray_distribution == RayDistribution.SHAPE_SCATTER:
			_rebuild_raycasts()


## How strongly the ray direction deviates from the center-to-surface
## direction. 0 = rays point exactly away from the shape center; 50 =
## entirely random directions. Internally mapped to [0.0, 1.0].
@export_range(0, 50, 1, "prefer_slider") var shape_scatter_randomness : int = 0 :
	set(value):
		shape_scatter_randomness = value
		if _setup_complete and ray_distribution == RayDistribution.SHAPE_SCATTER:
			_rebuild_raycasts()

## Number of times each Fibonacci ray can reflect (bounce) off surfaces.
## More reflections improve room-size estimation in complex geometry
## (L-shaped rooms, corridors, etc.) at higher CPU cost.
## Ignored in [b]Classic[/b] mode.
@export_range(0, 8, 1) var fibonacci_ray_reflections : int = 0

## The maximum distance raycasts will travel when sensing geometry.
## Keep this close to [param max_distance] to avoid audible mismatches.
@export_range(.01, 4096, 0.01, "suffix:m") var max_raycast_distance : float = 50.0 :
	set(value):
		max_raycast_distance = value
		if _setup_complete:
			_rebuild_raycasts()


@export_group("Room Size Reverb")
## When enabled, reverb room size and wetness are calculated from surrounding
## geometry and applied automatically via omni-directional raycasts.
@export var room_size_reverb := true :
	set(value):
		room_size_reverb = value
		notify_property_list_changed()

## The maximum reverb wetness that can be applied. Acts as a global ceiling on
## the wet signal regardless of how enclosed the space is.
@export_range(0, 1, .01) var max_reverb_wetness : float = 0.5

## When enabled, the absorption properties of [AcousticMaterial]s on
## surfaces hit by room-sensing rays are used to modulate reverb wetness
## and damping.  Highly absorptive surfaces (carpet, curtains) reduce
## reverb wetness and increase damping; reflective surfaces (concrete,
## glass) preserve reverb energy.
## [br][br]
## Surfaces without an [AcousticBody] / [AcousticMaterial] are ignored —
## only surfaces with explicit materials contribute to the absorption
## average.
@export var surface_absorption := true :
	set(value):
		surface_absorption = value
		notify_property_list_changed()

## How strongly surface absorption influences reverb wetness.
## [code]0.0[/code] = absorption has no effect on wetness.
## [code]1.0[/code] = full physical effect.
@export_range(0.0, 2.0, 0.01) var absorption_wetness_influence : float = 1.0

## How strongly surface absorption influences reverb damping.
## [code]0.0[/code] = absorption has no effect on damping.
## [code]1.0[/code] = full physical effect.
@export_range(0.0, 2.0, 0.01) var absorption_damping_influence : float = 1.0

## How strongly low-frequency absorption thins out the bass of the reverb.
## Rooms whose surfaces soak up bass (thick carpet, panelling) get a lighter,
## less boomy reverb tail.
## [code]0.0[/code] = absorption has no effect on the reverb's bass.
## [code]1.0[/code] = full physical effect.
@export_range(0.0, 2.0, 0.01) var absorption_bass_influence : float = 1.0

## When enabled, rays pointing downward (below the floor angle threshold)
## are excluded from room-size and openness calculations. This prevents
## the floor — which is almost always present — from shrinking the
## perceived room size.
@export var ignore_floor := false :
	set(value):
		ignore_floor = value
		notify_property_list_changed()

## The angle in degrees from straight down within which a ray is considered
## a "floor ray" and will be ignored when [param ignore_floor] is enabled.
## [code]30[/code] = only nearly-vertical rays, [code]60[/code] = wider cone.
@export_range(5.0, 90.0, 1.0, "suffix:deg") var floor_angle_threshold : float = 30.0

## Physics layers the room-sensing raycasts collide with.
## Should match the layers your level geometry occupies.
@export_flags_3d_physics var reverb_collision_mask := 1 :
	set(value):
		reverb_collision_mask = value
		if _setup_complete:
			_rebuild_raycasts()


@export_group("Occlusion")
## When enabled, a lowpass filter simulates sound being muffled by walls
## between the emitter and the listener using a single target raycast.
@export var audio_occlusion := true :
	set(value):
		audio_occlusion = value
		notify_property_list_changed()

## How strongly the lowpass filter is applied when the listener is occluded.
## [code]1.0[/code] = full effect (cutoff reaches [param occluded_lowpass_cutoff]).
## [code]0.0[/code] = no filtering at all regardless of occlusion.
@export_range(0.0, 5.0, 0.01) var occlusion_strength : float = 1.0

## Maximum number of walls (collisions) to detect between the emitter and the
## listener.  Each additional wall multiplicatively reduces the lowpass
## cutoff, making the sound progressively more muffled.
@export_range(1, 16, 1) var max_occlusion_hits : int = 4

## Fraction of sound that passes through surfaces without an [AcousticBody].
## [code]0.0[/code] = fully blocks, [code]1.0[/code] = fully transparent.
## Mirrors the [i]transmission_high[/i] band of [AcousticMaterial].
@export_range(0.0, 1.0, 0.001) var fallback_transmission : float = 0.030

## How strongly walls reduce volume (in addition to lowpass filtering).
## [code]0.0[/code] = no volume reduction at all, only filtering.
## [code]1.0[/code] = full physically-derived dB loss per wall.
## Values around [code]0.3[/code]–[code]0.5[/code] sound natural for most games.
@export_range(0.0, 1.0, 0.01) var occlusion_volume_strength : float = 0.35

## Maximum combined volume reduction (in dB) that wall occlusion can apply.
## Prevents the sound from going completely silent behind many walls.
@export_range(0.0, 60.0, 0.5, "suffix:dB") var max_occlusion_volume_reduction : float = 18.0

## Physics layers the occlusion raycast collides with.
## Can differ from reverb if e.g. thin walls should occlude but not
## affect perceived room size.
@export_flags_3d_physics var occlusion_collision_mask := 1

## When enabled, the listener’s [CharacterBody3D] (if any) is automatically
## excluded from occlusion raycasts. This prevents the player’s own
## collision shapes from being detected as walls.
## [br][br]
## Detection walks up the scene tree from the active [Camera3D] looking
## for the first [CharacterBody3D] ancestor, then excludes it and all of
## its collision shape children.
@export var ignore_listener_body := true

@export_group("Attenuation")

## When enabled, volume is attenuated based on inner / outer radius and the
## chosen attenuation function.
## [br][br]
## [b]Note:[/b] This overrides Godot's built-in distance attenuation model at
## runtime so there is no double-falloff.
@export var enable_volume_attenuation := true :
	set(value):
		enable_volume_attenuation = value
		notify_property_list_changed()
		if _setup_complete and not Engine.is_editor_hint():
			attenuation_model = AudioStreamPlayer3D.ATTENUATION_DISABLED if value else _original_attenuation_model

## The radius around the emitter inside which the sound plays at full volume
## (completely unattenuated).
@export_range(0.0, 4096.0, 0.01, "suffix:m") var inner_radius : float = 2.0

## The distance beyond the inner radius over which the sound fades from full
## volume to silence.  The outer boundary equals
## [code]inner_radius + falloff_distance[/code].
@export_range(0.01, 4096.0, 0.01, "suffix:m") var falloff_distance : float = 20.0


## The curve that controls how quickly volume drops between the inner radius
## and the outer boundary. Select "User Defined" to use a custom curve.
@export var attenuation_function : AttenuationFunction = AttenuationFunction.LINEAR :
	set(value):
		attenuation_function = value
		notify_property_list_changed()

## Custom attenuation curve used when AttenuationFunction.USER_DEFINED is selected.
## X axis: normalized distance (0 = inner, 1 = outer). Y axis: volume (1 = full, 0 = silent).
@export var user_attenuation_curve : Curve = null

## Panning strength multiplier applied when the listener is at the centre of
## the inner radius. The value interpolates back to default ([code]1.0[/code])
## at the inner radius edge.
## [br][code]0.0[/code] = fully centred (no panning / non-directional).
## [br][code]1.0[/code] = default (no modification).
## [br][code]2.0[/code] = exaggerated panning (full left/right).
@export_range(0.0, 2.0, 0.01) var inner_radius_panning_strength : float = 1.0

@export_group("Air Absorption")

## When enabled, a distance-based lowpass filter simulates how air absorbs
## high-frequency sound energy over distance. This is independent of wall
## occlusion and stacks with it.
@export var enable_air_absorption := false :
	set(value):
		enable_air_absorption = value
		notify_property_list_changed()

## Distance from the emitter at which air absorption filtering begins.
## Below this distance no filtering is applied.
@export_range(0.0, 4096.0, 0.01, "suffix:m") var air_absorption_min_distance : float = 2.0

## Distance from the emitter at which air absorption filtering reaches its
## maximum effect. The filter interpolates between min and max cutoff
## frequencies over this range.
@export_range(0.01, 4096.0, 0.01, "suffix:m") var air_absorption_max_distance : float = 100.0

## Lowpass cutoff frequency at the minimum distance (closest to the source).
## Higher values mean less filtering when nearby — recommended to keep
## close to 20 000 Hz.
@export_custom(PROPERTY_HINT_NONE, "suffix:Hz") var air_absorption_cutoff_freq_min : int = 20000

## Lowpass cutoff frequency at the maximum distance (furthest from the source).
## Lower values produce heavier muffling at long range.
@export_custom(PROPERTY_HINT_NONE, "suffix:Hz") var air_absorption_cutoff_freq_max : int = 4000

## When enabled, the filter cutoff interpolation uses a logarithmic frequency
## scale instead of linear. This produces a perceptually smoother sweep
## that better matches how we perceive pitch.
@export var air_absorption_log_frequency_scaling := true

@export_group("Sound Speed Delay")

## When enabled, playback is delayed based on the distance between the
## emitter and the listener divided by [param speed_of_sound], simulating
## the finite travel time of sound through air.
## [br][br]
## Only affects the initial [method play] call — once playback has started
## it runs at normal speed. Best suited for one-shot sounds (gunshots,
## explosions, impacts).
@export var enable_sound_delay := false :
	set(value):
		enable_sound_delay = value
		notify_property_list_changed()

## The speed at which sound travels, in metres per second.
## Earth sea-level is ~343 m/s. Lower values exaggerate the delay.
@export_range(10.0, 2000.0, 1.0, "suffix:m/s") var speed_of_sound : float = 343.0

@export_group("Advanced")

## The volume this emitter fades up from when it first becomes active, before
## the initial geometry scan completes.
@export_range(-80, 80, 0.1, "suffix:dB") var minimum_volume_db : float = -80

## When true and the node's `autoplay` is enabled, the player will start at
## `minimum_volume_db` on ready and lerp up once the first geometry scan
## completes. Toggle this to disable the automatic silent startup for autoplay.
@export var autoplay_fade_in := true :
	set(value):
		autoplay_fade_in = value
		notify_property_list_changed()

## Speed used specifically for fading the volume in when `autoplay_fade_in`
## is active. Separate from `lerp_speed` so effect parameters can remain
## snappier while the audible fade is tuned independently.
@export_range(0.1, 40.0, 0.1) var autoplay_fade_in_speed : float = 6.0

## How quickly effect values (lowpass, reverb wet, room size) interpolate
## toward their targets each frame. Higher = snappier, lower = smoother.
@export_range(1.0, 20.0, 0.1) var lerp_speed : float = 15.0

## Overrides the default listener target (the active [Camera3D]).
@export var custom_listener_target : Node3D

## Lowpass cutoff when the listener is fully occluded by a wall.
## Lower values produce a heavier, more muffled sound.
@export_custom(PROPERTY_HINT_NONE, "suffix:Hz") var occluded_lowpass_cutoff_minimum : int = 600

## Lowpass cutoff when the listener has clear line of sight to the emitter.
@export_custom(PROPERTY_HINT_NONE, "suffix:Hz") var open_lowpass_cutoff : int = 20000

## How often geometry is re-sampled and audio effects are recalculated, in
## seconds. Increase for static or slow-moving emitters to save CPU.
@export_range(.01, 1, .01, "suffix:s") var update_frequency : float = 0.2

## When enabled, the player stops scanning the room while it isn't playing,
## which saves CPU in scenes with many idle sounds. It scans straight away
## when playback starts, so the first frame is already correct.
## [br][br]
## Zone and distance signals are not emitted while it isn't scanning.
@export var update_only_while_playing := false

## Name prefix for the dynamically created audio bus. Will be a child of the selected bus in the [AudioStreamPlayer3D] settings.
@export var audio_bus_prefix := "SpatialBus"

@export_group("Debug")

## Draws coloured lines for every raycast at runtime (in-game).
## Blue = omni room-sensing rays, green = target ray (clear line of sight),
## red = target ray (occluded).
## [br][br][b]Note:[/b] Rays are always shown in the editor when the node is selected.
@export var debug_draw_rays := false

## Draws wireframe spheres for the inner radius (cyan) and outer boundary
## (orange) at runtime (in-game) when volume attenuation is enabled.
## [br][br][b]Note:[/b] Radius shapes are always shown in the editor when the node is selected.
@export var debug_draw_radius := false

## Draws a small wireframe sphere at the emitter origin that indicates
## playback state: [color=green]green[/color] = playing,
## [color=red]red[/color] = stopped.
## [br][br][b]Note:[/b] Always shown in the editor when the node is selected.
@export var debug_draw_playing_state := false

## Shows an on-screen panel for this sound while you're in its range. The short
## view lists distance, level, walls, lowpass, reverb and route. Press
## [member debug_toggle_details_key] or the panel's More button for the
## details and the ray list.
@export var display_debug_info := false :
	set(value):
		display_debug_info = value
		if not value:
			_hide_debug_panel()
		notify_property_list_changed()

## While the debug overlay is visible, press this key to toggle all
## spatial-audio effects on/off so you can A/B compare the difference.
@export var debug_toggle_effects_key : Key = KEY_F1

## While the debug overlay is visible, press this key to toggle debug
## shape drawing (rays, spheres) on/off at runtime.
@export var debug_toggle_shapes_key : Key = KEY_F2

## While the debug panel is visible, press this key to show or hide its
## details. The short view is shown by default.
@export var debug_toggle_details_key : Key = KEY_F3

## Colour of the debug panel's accent bar, level bar and the line to the sound.
@export var debug_accent_color := Color(0.3, 0.8, 1.0) :
	set(value):
		debug_accent_color = value
		if _debug_panel != null and is_instance_valid(_debug_panel):
			_apply_debug_theme()
#endregion

#region INTERNAL STATE

var _raycasts : Array[RayCast3D] = []
var _distances : Array[float] = []
var _ray_names : Array[String] = []

## Normalised world-space direction for each omni ray (used for floor check).
var _ray_directions : Array[Vector3] = []

## Stores reflection segments for debug drawing.
## Each entry is an Array of Vector3 points (world-space) tracing the
## ray path: [origin, hit1, hit2, ...].  Empty for non-reflected rays.
var _reflection_paths : Array[Array] = []

## Per-ray flag: true when the last segment in _reflection_paths escaped
## (no hit) and should be drawn red / excluded from distance.
var _reflection_escaped : Array[bool] = []

## Average absorption coefficient of the surface(s) each omni ray hit.
## For reflected rays this is the cumulative weighted absorption along
## the entire path.  Escaped rays store -1.0 (ignored in averaging).
var _ray_absorptions : Array[float] = []

## Per-ray flag: true when the ray hit any total-absorption (soundproof) material.
var _ray_total_absorption : Array[bool] = []
## Per-ray transition speed for total-absorption materials.
var _ray_total_absorption_transition_speeds : Array[float] = []

## Material name of the surface each omni ray first hit (for debug display).
var _ray_material_names : Array[String] = []

var _target_raycast : RayCast3D = null

const _TOTAL_ABSORPTION_REVERB_WETNESS_CAP := 0.05
const _TOTAL_ABSORPTION_REVERB_DAMPING_FLOOR := 0.90
const _TOTAL_ABSORPTION_LOWPASS_HZ := 20.0
const _TOTAL_ABSORPTION_MUTE_DB := -120.0
const _TOTAL_ABSORPTION_TRANSITION_THRESHOLD_DB := -100.0
const _DEFAULT_TOTAL_ABSORPTION_TRANSITION_SPEED := 2.5
## A wall loss (in dB) that takes the sound all the way to occluded_lowpass_cutoff_minimum.
const _FULL_MUFFLE_LOSS_DB := 50.0

## Classic omni ray definitions: direction + rotation_degrees.
const _CLASSIC_RAYS := {
	"Left":          [Vector3( 1, 0, 0), Vector3.ZERO],
	"Right":         [Vector3(-1, 0, 0), Vector3.ZERO],
	"Forward":       [Vector3( 0, 0, 1), Vector3.ZERO],
	"ForwardLeft":   [Vector3( 0, 0, 1), Vector3(0,  45, 0)],
	"ForwardRight":  [Vector3( 0, 0, 1), Vector3(0, -45, 0)],
	"Backward":      [Vector3( 0, 0,-1), Vector3(0,  45, 0)],
	"BackwardLeft":  [Vector3( 0, 0,-1), Vector3(0, -45, 0)],
	"BackwardRight": [Vector3( 0, 0,-1), Vector3.ZERO],
	"Up":            [Vector3( 0, 1, 0), Vector3.ZERO],
	"Down":          [Vector3( 0,-1, 0), Vector3.ZERO],
}

var _last_update_time := 0.0
var _setup_complete := false
var _initial_scan_done := false
var _autoplay_fade_active := false

## Internal state for signal emission
var _was_inside_inner := false
var _was_in_falloff := false
var _was_audible := false
var _last_listener_distance := -1.0

var _last_reverb_room_size := -1.0
var _last_reverb_wetness := -1.0
var _last_reverb_damping := -1.0
var _last_air_absorption_cutoff := -1.0

var _bus_name : String
var _bus_idx : int = -1
## The bus this player's own bus sends to (what the user set in [member bus]).
var _output_bus : StringName = &"Master"
var _original_attenuation_model : int = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
## Whether the last physics frame ran spatial updates (see update_only_while_playing).
var _was_updating := false
## The bound callable connected to the pending delay timer, so it can be cancelled.
var _pending_delay_callable : Callable
var _reverb_effect : AudioEffectReverb
var _lowpass_filter : AudioEffectLowPassFilter

# Target parameters (lerped toward each frame)
var _target_lowpass_cutoff : float = 20000.0
var _target_reverb_room_size : float = 0.0
var _target_reverb_wetness : float = 0.0
var _target_reverb_damping : float = 0.0
var _target_reverb_hipass : float = 0.0
var _target_volume_db : float = 0.0

## Ratio of omni rays that escaped to infinity (0 = enclosed, 1 = fully open).
var _openness : float = 0.0

## Stored base panning strength so we can restore it.
var _base_panning_strength : float = 1.0
var _target_panning_strength : float = 1.0

## Air absorption lowpass target (combined with occlusion in _lerp_parameters).
var _target_air_absorption_cutoff : float = 20000.0

## Active delay timer for sound-speed playback deferral (if any).
var _pending_delay_timer : SceneTreeTimer = null

## Timestamp (msec) when play() was initiated (for debug indicator).
var _play_initiated_time : int = -1
## Duration (msec) the debug indicator should stay green after play() is called.
var _play_initiated_duration : int = 0

## Number of walls detected in the last occlusion update (for debug display).
var _last_wall_count : int = 0

## Material names of walls hit in the last occlusion update (for debug display).
var _last_wall_materials : Array[String] = []

var _debug_immediate : ImmediateMesh = null
var _debug_instance : MeshInstance3D = null

var _base_volume_db : float = 0.0
## External volume offset (dB) injected by routing/reflection systems.
var _external_volume_db_offset : float = 0.0
## Volume the walls took off at the last full update, kept for the
## every-frame distance updates in between.
var _occlusion_volume_db : float = 0.0
## Routed distance set by a routing system. Below 0 when not set.
var _external_distance : float = -1.0
## Extra lowpass set by a routing system. 20000 when not set.
var _external_lowpass_hz : float = 20000.0
## External occlusion hold-until time (msec). While active, occlusion is forced open.
var _external_occlusion_hold_until_msec : int = 0
## Hard-mute the emitter while a total-absorption wall blocks the direct path.
var _hard_muted_by_total_absorption : bool = false
var _active_total_absorption_transition_speed : float = _DEFAULT_TOTAL_ABSORPTION_TRANSITION_SPEED

var _debug_panel : PanelContainer = null
var _debug_accent_bar : ColorRect = null
var _debug_title : Label = null
var _debug_details_btn : Button = null
var _debug_status : Label = null
var _debug_summary_grid : VBoxContainer = null
var _debug_level_bar : ProgressBar = null
var _debug_details_box : VBoxContainer = null
var _debug_sound_grid : VBoxContainer = null
var _debug_walls_grid : VBoxContainer = null
var _debug_room_grid : VBoxContainer = null
var _debug_route_head : Label = null
var _debug_route_grid : VBoxContainer = null
var _debug_rays_label : RichTextLabel = null
var _debug_rays_scroll : ScrollContainer = null
var _debug_rays_toggle : Button = null
var _debug_rays_expanded := false
var _debug_hint : Label = null
var _debug_connector_line : Line2D = null
## Ray index -> whether its bounces are listed in the debug panel.
var _debug_ray_reflections_expanded := {}
## Whether the debug panels show their details. Shared by every player.
static var _debug_details_shown := false
var _debug_refresh_left := 0.0
const _DBG_REFRESH := 0.1
var _external_navigation_debug_active: bool = false
var _external_navigation_debug: Dictionary = {}

static var global_effects_disabled : bool = false

## Shared debug overlay (debug/debug_overlay.tscn), added once and used by every player.
static var _debug_shared_layer : CanvasLayer = null
static var _debug_shared_vbox : VBoxContainer = null
static var _debug_shared_lines : Node2D = null

## Explicitly using EditorInterface throws errors in exported builds. Use it implicitly.
static var _editor_interface

var _effects_enabled_value : bool = true
@export var effects_enabled : bool = true :
	set(value):
		_effects_enabled_value = value
		SpatialAudioPlayer3D.global_effects_disabled = not value
	get():
		return _effects_enabled_value

static func set_global_effects_disabled(disabled: bool) -> void:
	SpatialAudioPlayer3D.global_effects_disabled = disabled


func set_external_volume_db_offset(offset_db: float) -> void:
	## Allows external systems (e.g. reflection routing) to apply extra
	## loudness loss without fighting this class's internal attenuation.
	_external_volume_db_offset = offset_db


func get_external_volume_db_offset() -> float:
	return _external_volume_db_offset


func clear_external_volume_db_offset() -> void:
	_external_volume_db_offset = 0.0


func _apply_external_volume_offset(volume_db_value: float) -> float:
	return maxf(volume_db_value + _external_volume_db_offset, minimum_volume_db)


## Overrides the distance used for volume, air absorption, panning and range
## checks. A routing system calls this with the length of the route the sound
## travels, so a sound around a corner fades by its real travel distance.
func set_external_distance(distance: float) -> void:
	_external_distance = maxf(distance, 0.0)


## Goes back to measuring the straight-line distance to the listener.
func clear_external_distance() -> void:
	_external_distance = -1.0


func has_external_distance() -> bool:
	return _external_distance >= 0.0


## Distance this player uses for its effects: the routed distance when one is
## set, otherwise the straight line to the listener. -1 when there's no listener.
func get_listener_distance() -> float:
	var listener := _get_listener()
	if listener == null:
		return -1.0
	return _listener_distance(listener)


func _listener_distance(listener: Node3D) -> float:
	if _external_distance >= 0.0:
		return _external_distance
	return listener.global_position.distance_to(global_position)


## Adds a lowpass on top of the player's own filters, for example the
## darkening a routing system applies when sound bends around corners. Pass a
## value of 0 or below, or 20000 and above, to remove it.
func set_external_lowpass(cutoff_hz: float) -> void:
	_external_lowpass_hz = cutoff_hz if cutoff_hz > 0.0 and cutoff_hz < 20000.0 else 20000.0


func _combined_cutoff() -> float:
	var c := minf(_target_lowpass_cutoff, _target_air_absorption_cutoff)
	if not global_effects_disabled:
		c = minf(c, _external_lowpass_hz)
	return c


## Runs the full update (occlusion, reverb and distance) on the next physics
## frame instead of waiting for [member update_frequency]. Call it when
## something changes suddenly, such as a door shutting or a routing system
## moving the player to a new spot.
func request_full_update() -> void:
	_last_update_time = update_frequency + 1.0


func set_external_occlusion_hold(seconds: float) -> void:
	## Temporarily forces occlusion open. Intended for proxy-transition smoothing.
	var duration_ms := int(maxf(seconds, 0.0) * 1000.0)
	if duration_ms <= 0:
		return
	var until := Time.get_ticks_msec() + duration_ms
	_external_occlusion_hold_until_msec = maxi(_external_occlusion_hold_until_msec, until)


func clear_external_occlusion_hold() -> void:
	_external_occlusion_hold_until_msec = 0


func is_external_occlusion_held() -> bool:
	return Time.get_ticks_msec() < _external_occlusion_hold_until_msec


func set_external_navigation_debug_data(active: bool, info: Dictionary = {}) -> void:
	## Injects navigation/proxy diagnostics from an external routing agent.
	_external_navigation_debug_active = active
	_external_navigation_debug = info.duplicate(true) if active else {}


func clear_external_navigation_debug_data() -> void:
	_external_navigation_debug_active = false
	_external_navigation_debug.clear()
#endregion

#region SOUND SPEED DELAY

## Deisgned as an override for [method AudioStreamPlayer3D.play] to delay playback
## based on the listener's distance and [param speed_of_sound].
func play_with_delay(from_position: float = 0.0) -> void:
	# Track initiation time for the debug playing-state sphere.
	var stream_len := 0.0
	if stream != null:
		stream_len = stream.get_length()

	if Engine.is_editor_hint() or not enable_sound_delay:
		_play_initiated_time = Time.get_ticks_msec()
		_play_initiated_duration = int(stream_len * 1000.0)
		super.play(from_position)
		emit_signal("spatial_audio_playback_started")
		return

	# A new call always replaces a delayed play that hasn't started yet.
	_cancel_pending_delay()

	var listener := _get_listener()
	var delay := 0.0
	if listener != null:
		delay = _listener_distance(listener) / speed_of_sound

	# Mark initiated now — duration is the stream length from the call.
	_play_initiated_time = Time.get_ticks_msec()
	_play_initiated_duration = int(stream_len * 1000.0)

	# Skip negligible delays (<10 ms) and play straight away.
	if delay < 0.01:
		super.play(from_position)
		emit_signal("spatial_audio_playback_started")
		return

	_pending_delay_timer = get_tree().create_timer(delay)
	_pending_delay_callable = _deferred_play.bind(from_position)
	_pending_delay_timer.timeout.connect(_pending_delay_callable)


## Returns true while a [method play_with_delay] call is waiting for its sound
## to arrive.
func is_delay_pending() -> bool:
	return _pending_delay_timer != null and _pending_delay_timer.time_left > 0.0


## Returns the name of the audio bus this player created for its effects.
## Empty in the editor and before the node is ready.
func get_spatial_bus_name() -> String:
	return _bus_name if _bus_idx >= 0 else ""


func _cancel_pending_delay() -> void:
	if _pending_delay_timer != null and _pending_delay_callable.is_valid():
		if _pending_delay_timer.timeout.is_connected(_pending_delay_callable):
			_pending_delay_timer.timeout.disconnect(_pending_delay_callable)
	_pending_delay_timer = null
	_pending_delay_callable = Callable()


func _deferred_play(from_position: float) -> void:
	_pending_delay_timer = null
	_pending_delay_callable = Callable()
	if is_inside_tree():
		super.play(from_position)
		emit_signal("spatial_audio_playback_started")


func stop() -> void:
	# Override to emit a stopped signal, and cancel a delayed play so a sound
	# stopped during its delay doesn't start afterwards.
	_cancel_pending_delay()
	super.stop()
	emit_signal("spatial_audio_playback_stopped")
#endregion

#region LIFECYCLE


func _validate_property(property: Dictionary) -> void:
	if property.name in ["fibonacci_ray_count", "fibonacci_ray_reflections"] and ray_distribution != RayDistribution.FIBONACCI_SPHERE:
		property.usage &= ~PROPERTY_USAGE_EDITOR

	# Hide Room Size Reverb children when disabled
	if not room_size_reverb and property.name in ["max_reverb_wetness", "surface_absorption", "absorption_wetness_influence", "absorption_damping_influence", "absorption_bass_influence", "ignore_floor", "floor_angle_threshold", "reverb_collision_mask"]:
		property.usage &= ~PROPERTY_USAGE_EDITOR

	# Hide surface absorption children when disabled
	if not surface_absorption and property.name in ["absorption_wetness_influence", "absorption_damping_influence", "absorption_bass_influence"]:
		property.usage &= ~PROPERTY_USAGE_EDITOR

	# Hide floor angle threshold when ignore_floor is off
	if not ignore_floor and property.name == "floor_angle_threshold":
		property.usage &= ~PROPERTY_USAGE_EDITOR

	# Hide Occlusion children when disabled
	if not audio_occlusion and property.name in ["occlusion_strength", "max_occlusion_hits", "fallback_transmission", "occlusion_volume_strength", "max_occlusion_volume_reduction", "occlusion_collision_mask", "ignore_listener_body"]:
		property.usage &= ~PROPERTY_USAGE_EDITOR

	# Hide Attenuation children when disabled
	if not enable_volume_attenuation and property.name in ["inner_radius", "falloff_distance", "attenuation_function", "inner_radius_panning_strength", "user_attenuation_curve"]:
		property.usage &= ~PROPERTY_USAGE_EDITOR

	# Hide collision-shape distribution fields when that distribution isn't selected
	if property.name in ["shape_ray_count", "scatter_shape", "shape_scatter_randomness"] and ray_distribution != RayDistribution.SHAPE_SCATTER:
		property.usage &= ~PROPERTY_USAGE_EDITOR

	# If a scatter shape hasn't been selected, hide shape-specific children
	if scatter_shape == null and property.name in ["shape_ray_count", "shape_scatter_randomness"]:
		property.usage &= ~PROPERTY_USAGE_EDITOR

	# Hide user curve unless user-defined attenuation is selected
	if property.name == "user_attenuation_curve" and attenuation_function != AttenuationFunction.USER_DEFINED:
		property.usage &= ~PROPERTY_USAGE_EDITOR

	# Hide Air Absorption children when disabled
	if not enable_air_absorption and property.name in ["air_absorption_min_distance", "air_absorption_max_distance", "air_absorption_cutoff_freq_min", "air_absorption_cutoff_freq_max", "air_absorption_log_frequency_scaling"]:
		property.usage &= ~PROPERTY_USAGE_EDITOR

	# Hide Sound Speed Delay children when disabled
	if not enable_sound_delay and property.name == "speed_of_sound":
		property.usage &= ~PROPERTY_USAGE_EDITOR

	# Hide autoplay fade speed when autoplay fade-in is disabled
	if not autoplay_fade_in and property.name == "autoplay_fade_in_speed":
		property.usage &= ~PROPERTY_USAGE_EDITOR

	# Hide debug keybinds when debug overlay display is disabled
	if not display_debug_info and property.name in ["debug_toggle_effects_key", "debug_toggle_shapes_key"]:
		property.usage &= ~PROPERTY_USAGE_EDITOR


func _ready() -> void:
	if not Engine.is_editor_hint():
		_base_volume_db = volume_db
		_target_volume_db = volume_db
		_base_panning_strength = panning_strength
		_target_panning_strength = panning_strength
		# Start at inaudible volume — the first spatial update will compute
		# correct targets, snap them, and let the volume lerp up naturally.
		# Only start at `minimum_volume_db` when autoplay is enabled and the
		# `autoplay_fade_in` option is turned on. This prevents loud unfiltered
		# playback when spawning with autoplay.
		if autoplay and autoplay_fade_in:
			volume_db = minimum_volume_db
			_autoplay_fade_active = true

		# Disable Godot's built-in distance attenuation when we handle it.
		_original_attenuation_model = attenuation_model
		if enable_volume_attenuation:
			attenuation_model = AudioStreamPlayer3D.ATTENUATION_DISABLED

		# Create a dedicated audio bus with reverb + lowpass.
		_output_bus = bus
		_create_bus()

		# Spread the first scan over one update period so many players
		# loaded together don't all cast their rays in the same frame.
		_last_update_time = randf() * update_frequency

	# Build raycasts based on the chosen distribution.
	_rebuild_raycasts()

	if Engine.is_editor_hint() or debug_draw_rays or debug_draw_radius or debug_draw_playing_state:
		_setup_debug_mesh()

	effects_enabled = not SpatialAudioPlayer3D.global_effects_disabled
	_setup_complete = true

	# Initialise last-known values for signals
	_last_listener_distance = -1.0
	_was_inside_inner = false
	_was_in_falloff = false
	_was_audible = false
	_last_reverb_room_size = _target_reverb_room_size
	_last_reverb_wetness = _target_reverb_wetness
	_last_reverb_damping = _target_reverb_damping
	_last_air_absorption_cutoff = _target_air_absorption_cutoff

	# Set EditorInterface safely
	if Engine.is_editor_hint() and Engine.has_singleton("EditorInterface"):
		_editor_interface = Engine.get_singleton("EditorInterface")


func _rebuild_raycasts() -> void:
	# Remove existing raycast children.
	for r in _raycasts:
		if r != null and r.is_inside_tree():
			remove_child(r)
			r.queue_free()

	_raycasts.clear()
	_distances.clear()
	_ray_names.clear()
	_ray_directions.clear()
	_reflection_paths.clear()
	_reflection_escaped.clear()
	_ray_absorptions.clear()
	_ray_total_absorption.clear()
	_ray_total_absorption_transition_speeds.clear()
	_ray_material_names.clear()
	_ray_band_absorptions.clear()
	_target_raycast = null

	if ray_distribution == RayDistribution.CLASSIC:
		for key in _CLASSIC_RAYS:
			var r := RayCast3D.new()
			r.name = key
			r.target_position = _CLASSIC_RAYS[key][0] * max_raycast_distance
			r.rotation_degrees = _CLASSIC_RAYS[key][1]
			r.collision_mask = reverb_collision_mask
			r.debug_shape_thickness = 0
			# Compute the world-space direction accounting for rotation.
			var rot_deg : Vector3 = _CLASSIC_RAYS[key][1]
			var rot_rad := Vector3(deg_to_rad(rot_deg.x), deg_to_rad(rot_deg.y), deg_to_rad(rot_deg.z))
			var basis := Basis.from_euler(rot_rad)
			var dir := (basis * (_CLASSIC_RAYS[key][0] as Vector3)).normalized()
			_raycasts.append(r)
			_distances.append(0.0)
			_ray_names.append(key)
			_ray_directions.append(dir)
			_reflection_paths.append([])
			_reflection_escaped.append(false)
			_ray_absorptions.append(0.0)
			_ray_total_absorption.append(false)
			_ray_total_absorption_transition_speeds.append(_DEFAULT_TOTAL_ABSORPTION_TRANSITION_SPEED)
			_ray_material_names.append("")
			_ray_band_absorptions.append(Vector3(-1, -1, -1))
			add_child(r, false, Node.INTERNAL_MODE_FRONT)
	elif ray_distribution == RayDistribution.FIBONACCI_SPHERE:
		var fib_dirs := _generate_fibonacci_sphere(fibonacci_ray_count)
		for i in fib_dirs.size():
			var r := RayCast3D.new()
			var ray_name := "Fib_%02d" % i
			r.name = ray_name
			r.target_position = fib_dirs[i] * max_raycast_distance
			r.collision_mask = reverb_collision_mask
			r.debug_shape_thickness = 0
			_raycasts.append(r)
			_distances.append(0.0)
			_ray_names.append(ray_name)
			_ray_directions.append(fib_dirs[i].normalized())
			_reflection_paths.append([])
			_reflection_escaped.append(false)
			_ray_absorptions.append(0.0)
			_ray_total_absorption.append(false)
			_ray_total_absorption_transition_speeds.append(_DEFAULT_TOTAL_ABSORPTION_TRANSITION_SPEED)
			_ray_material_names.append("")
			_ray_band_absorptions.append(Vector3(-1, -1, -1))
			add_child(r, false, Node.INTERNAL_MODE_FRONT)
	elif ray_distribution == RayDistribution.SHAPE_SCATTER:
		var center_world := global_transform.origin
		var shape_origin := center_world
		var radius := 0.5
		if scatter_shape != null and scatter_shape.is_inside_tree():
			shape_origin = scatter_shape.global_transform.origin
			# Approximate radius from node scale; user can adjust scatter by scale.
			var s := scatter_shape.scale
			radius = max(max(abs(s.x), abs(s.y)), abs(s.z)) * 0.5
		# Create rays positioned around the shape and fire outward.
		for i in range(shape_ray_count):
			# Spawn point around the shape (random point within radius).
			var spawn_dir := _random_unit_vector()
			var origin_world := shape_origin + spawn_dir * radius * randf()
			# Direction from shape center toward the spawn point.
			var center_dir := (origin_world - shape_origin).normalized()
			# Purely random direction for full randomness.
			var random_dir := _random_unit_vector()
			# Blend between center-directed and random. 0 => center only, 1 => random only.
			var t := clampf(float(shape_scatter_randomness) / 50.0, 0.0, 1.0)
			var dir := (center_dir * (1.0 - t) + random_dir * t).normalized()
			var r := RayCast3D.new()
			var ray_name := "Shape_%02d" % i
			r.name = ray_name
			_raycasts.append(r)
			_distances.append(0.0)
			_ray_names.append(ray_name)
			_ray_directions.append(dir)
			_reflection_paths.append([])
			_reflection_escaped.append(false)
			_ray_absorptions.append(0.0)
			_ray_total_absorption.append(false)
			_ray_total_absorption_transition_speeds.append(_DEFAULT_TOTAL_ABSORPTION_TRANSITION_SPEED)
			_ray_material_names.append("")
			_ray_band_absorptions.append(Vector3(-1, -1, -1))
			add_child(r, false, Node.INTERNAL_MODE_FRONT)
			# Place the ray at the computed world origin and set its target.
			r.global_transform = Transform3D(Basis(), origin_world)
			r.target_position = dir * max_raycast_distance
			r.collision_mask = reverb_collision_mask
			r.debug_shape_thickness = 0
			# Note: ray direction stored in _ray_directions for later use.

	# Target ray — always added last for wall-occlusion.
	var target_r := RayCast3D.new()
	target_r.name = "Target"
	target_r.target_position = Vector3(0, 0, 1) * max_raycast_distance
	target_r.collision_mask = occlusion_collision_mask
	target_r.debug_shape_thickness = 0
	_target_raycast = target_r
	_raycasts.append(target_r)
	_distances.append(0.0)
	_ray_names.append("Target")
	_ray_directions.append(Vector3.FORWARD) # placeholder, not used for reverb
	_reflection_paths.append([])
	_reflection_escaped.append(false)
	_ray_absorptions.append(0.0)
	_ray_total_absorption.append(false)
	_ray_total_absorption_transition_speeds.append(_DEFAULT_TOTAL_ABSORPTION_TRANSITION_SPEED)
	_ray_material_names.append("")
	_ray_band_absorptions.append(Vector3(-1, -1, -1))
	add_child(target_r, false, Node.INTERNAL_MODE_FRONT)


func _unhandled_input(event: InputEvent) -> void:
	if not display_debug_info or Engine.is_editor_hint():
		return
	# Only respond when this instance's debug panel is visible.
	if _debug_panel == null or not _debug_panel.visible:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		if (event as InputEventKey).keycode == debug_toggle_effects_key:
			effects_enabled = not effects_enabled
			get_viewport().set_input_as_handled()
		elif (event as InputEventKey).keycode == debug_toggle_shapes_key:
			# One switch for both, so they never end up out of step.
			var on := not (debug_draw_rays or debug_draw_radius)
			debug_draw_rays = on
			debug_draw_radius = on
			get_viewport().set_input_as_handled()
		elif (event as InputEventKey).keycode == debug_toggle_details_key:
			_toggle_debug_details()
			get_viewport().set_input_as_handled()


## Creates this player's bus (reverb + lowpass) and routes playback through it.
## Reuses the existing effect instances so their state survives re-entering
## the tree.
func _create_bus() -> void:
	_bus_name = audio_bus_prefix + "#" + str(get_instance_id())
	AudioServer.add_bus()
	_bus_idx = AudioServer.get_bus_count() - 1
	AudioServer.set_bus_name(_bus_idx, _bus_name)
	AudioServer.set_bus_send(_bus_idx, _output_bus)
	if _reverb_effect == null:
		_reverb_effect = AudioEffectReverb.new()
	if _lowpass_filter == null:
		_lowpass_filter = AudioEffectLowPassFilter.new()
	AudioServer.add_bus_effect(_bus_idx, _reverb_effect, 0)
	AudioServer.add_bus_effect(_bus_idx, _lowpass_filter, 1)
	bus = _bus_name


func _remove_bus() -> void:
	var idx := AudioServer.get_bus_index(_bus_name)
	if idx >= 0:
		AudioServer.remove_bus(idx)
	_bus_idx = -1
	if bus == StringName(_bus_name):
		bus = _output_bus


## If [member bus] was changed after the player started, treat the new value
## as the output and keep playback routed through this player's own bus.
func _sync_output_bus() -> void:
	if _bus_idx < 0 or bus == StringName(_bus_name):
		return
	_output_bus = bus
	var idx := AudioServer.get_bus_index(_bus_name)
	if idx >= 0:
		AudioServer.set_bus_send(idx, _output_bus)
	bus = _bus_name


func _enter_tree() -> void:
	# _ready() only runs once, so rebuild the bus when the node comes back
	# into the tree (reparenting, pooling).
	if _setup_complete and not Engine.is_editor_hint() and _bus_idx < 0:
		_create_bus()


func _exit_tree() -> void:
	# Remove per-instance debug nodes from the shared container.
	if is_instance_valid(_debug_panel):
		if _debug_panel.get_parent() != null:
			_debug_panel.get_parent().remove_child(_debug_panel)
		_debug_panel.queue_free()
	_debug_panel = null
	if is_instance_valid(_debug_connector_line):
		if _debug_connector_line.get_parent() != null:
			_debug_connector_line.get_parent().remove_child(_debug_connector_line)
		_debug_connector_line.queue_free()
	_debug_connector_line = null
	if not Engine.is_editor_hint() and _bus_idx >= 0:
		_remove_bus()
#endregion

#region PHYSICS PROCESS


func _physics_process(delta: float) -> void:
	if not _setup_complete:
		return

	if not Engine.is_editor_hint():
		_sync_output_bus()

	# Optionally skip scanning while the player is idle.
	var updating := (
		not update_only_while_playing
		or Engine.is_editor_hint()
		or playing
		or is_delay_pending()
	)
	var just_started := updating and not _was_updating and _initial_scan_done
	_was_updating = updating
	if just_started:
		_last_update_time = update_frequency + 1.0  # scan this frame

	_last_update_time += delta

	# Full spatial audio update at the configured frequency.
	if updating and _last_update_time > update_frequency:
		# Update all omni raycasts in one batch.
		if room_size_reverb:
			for i in range(_distances.size() - 1):  # skip Target (last)
				_update_omni_distance(_raycasts[i], i)

		var listener := _get_listener()
		if listener != null:
			_on_spatial_audio_update(listener)

		# On the first completed scan, snap all effects to their targets so
		# there is no audible unfiltered bleed. Subsequent frames lerp.
		if not _initial_scan_done and not Engine.is_editor_hint():
			_initial_scan_done = true
			# If we're performing an autoplay fade-in, skip snapping the audible
			# volume so it can lerp up with its dedicated speed. Other params
			# still snap to avoid audible artifacting.
			_snap_parameters(not _autoplay_fade_active)
		elif just_started and not Engine.is_editor_hint():
			# Coming back from idle: start from the fresh values, not stale ones.
			_snap_parameters(false)

		_last_update_time = 0.0
	elif updating and _initial_scan_done and not Engine.is_editor_hint():
		# Distance effects cost no rays, so they follow the listener every
		# frame. Only occlusion and reverb wait for the next full update.
		var listener := _get_listener()
		if listener != null:
			_update_volume_attenuation(listener)
			if _hard_muted_by_total_absorption:
				_target_volume_db = _TOTAL_ABSORPTION_MUTE_DB
			elif _occlusion_volume_db > 0.0:
				_target_volume_db = maxf(_target_volume_db - _occlusion_volume_db, minimum_volume_db)
			_update_panning_strength(listener)
			_update_air_absorption(listener)

	# Smooth parameter lerping (runtime only — no effects in editor).
	if not Engine.is_editor_hint():
		_lerp_parameters(delta)

	# Debug visualisation.
	var _editor_selected := _is_editor_selected()
	if debug_draw_rays or debug_draw_radius or debug_draw_playing_state or _editor_selected:
		_draw_debug_shapes(_editor_selected)
	elif _debug_immediate != null:
		_debug_immediate.clear_surfaces()

	# The panel follows display_debug_info every frame, playing or not, so it
	# never sticks on screen after a sound stops.
	_update_debug_panel(delta)
	# Update the connector line every frame for smooth tracking.
	_update_debug_connector_line()
#endregion

#region HELPERS

func _is_editor_selected() -> bool:
	if not Engine.is_editor_hint():
		return false
	var selection = _editor_interface.get_selection()
	return self in selection.get_selected_nodes()


func _get_listener() -> Node3D:
	if custom_listener_target != null:
		return custom_listener_target
	if Engine.is_editor_hint():
		# Use the editor's 3D viewport camera so the target ray and debug
		# visualisation point at the developer's viewpoint.
		var vp = _editor_interface.get_editor_viewport_3d()
		if vp != null:
			return vp.get_camera_3d()
		return null
	return get_viewport().get_camera_3d()


## Walks up the scene tree from [param node] to find the first
## [CharacterBody3D] ancestor. Returns [code]null[/code] if none is found.
static func _find_character_body(node: Node) -> CharacterBody3D:
	var current := node
	while current != null:
		if current is CharacterBody3D:
			return current
		current = current.get_parent()
	return null


static func _generate_fibonacci_sphere(count: int) -> Array[Vector3]:
	## Returns [code]count[/code] unit-length directions evenly distributed
	## over a sphere using a Fibonacci / golden-angle spiral.
	var directions : Array[Vector3] = []
	var golden_ratio := (1.0 + sqrt(5.0)) / 2.0
	for i in count:
		# Polar angle — uniform in cos(θ) so points aren't bunched at poles.
		var theta := acos(1.0 - 2.0 * (float(i) + 0.5) / float(count))
		# Azimuthal angle — golden-angle increments for even spread.
		var phi := TAU * float(i) / golden_ratio
		directions.append(Vector3(
			sin(theta) * cos(phi),
			cos(theta),
			sin(theta) * sin(phi)
		))
	return directions
 
static func _random_unit_vector() -> Vector3:
	# Uniformly sample a direction on the unit sphere.
	var z := randf_range(-1.0, 1.0)
	var theta := randf_range(0.0, TAU)
	var r := sqrt(max(0.0, 1.0 - z * z))
	return Vector3(r * cos(theta), r * sin(theta), z)
#endregion

#region PARAMETER LERPING

func _lerp_parameters(delta: float) -> void:
	var t := clampf(delta * lerp_speed, 0.0, 1.0)
	var t_total_absorption := clampf(delta * _active_total_absorption_transition_speed, 0.0, 1.0)
	var total_absorption_transitioning := (
		_hard_muted_by_total_absorption
		or _target_volume_db <= _TOTAL_ABSORPTION_TRANSITION_THRESHOLD_DB
		or volume_db <= _TOTAL_ABSORPTION_TRANSITION_THRESHOLD_DB
	)

	# Use a dedicated speed for the autoplay volume fade when active so
	# effect parameters can continue to use the general `lerp_speed`.
	var t_volume := t
	if _autoplay_fade_active:
		t_volume = clampf(delta * autoplay_fade_in_speed, 0.0, 1.0)
	elif total_absorption_transitioning:
		t_volume = t_total_absorption

	volume_db = lerpf(volume_db, _target_volume_db, t_volume)
	panning_strength = lerpf(panning_strength, _target_panning_strength, t)

	# Interpolate lowpass cutoff on a log scale for perceptual smoothness.
	# Combine occlusion lowpass and air absorption by taking the darker filter.
	if _lowpass_filter != null:
		var combined_cutoff := _combined_cutoff()
		var cur_cut := maxf(1.0, float(_lowpass_filter.cutoff_hz))
		var tgt_cut := maxf(1.0, combined_cutoff)
		var t_filter := t_total_absorption if total_absorption_transitioning else t
		_lowpass_filter.cutoff_hz = exp(lerp(log(cur_cut), log(tgt_cut), t_filter))

	if _reverb_effect != null:
		var target_wet := 0.0 if _hard_muted_by_total_absorption else _target_reverb_wetness * max_reverb_wetness
		var t_reverb := t_total_absorption if total_absorption_transitioning else t
		_reverb_effect.wet = lerp(_reverb_effect.wet, target_wet, t_reverb)
		_reverb_effect.room_size = lerp(_reverb_effect.room_size, _target_reverb_room_size, t)
		_reverb_effect.damping = lerp(_reverb_effect.damping, _target_reverb_damping, t)
		_reverb_effect.hipass = lerp(_reverb_effect.hipass, _target_reverb_hipass, t)

	# If autoplay fade was active and we've effectively reached the target
	# volume, disable the special fade so normal lerps take over.
	if _autoplay_fade_active:
		if abs(volume_db - _target_volume_db) < 0.1:
			volume_db = _target_volume_db
			_autoplay_fade_active = false


## Instantly snaps all audio parameters to their target values, bypassing
## the smooth lerp. Used on the first frame to avoid audible unfiltered bleed.
func _snap_parameters(snap_volume: bool = true) -> void:
	if snap_volume:
		volume_db = _TOTAL_ABSORPTION_MUTE_DB if _hard_muted_by_total_absorption else _target_volume_db
	# Always snap non-audible parameters to avoid artifacting.
	panning_strength = _target_panning_strength

	if _lowpass_filter != null:
		var combined_cutoff := _combined_cutoff()
		_lowpass_filter.cutoff_hz = maxf(1.0, combined_cutoff)

	if _reverb_effect != null:
		_reverb_effect.wet = 0.0 if _hard_muted_by_total_absorption else _target_reverb_wetness * max_reverb_wetness
		_reverb_effect.room_size = _target_reverb_room_size
		_reverb_effect.damping = _target_reverb_damping
		_reverb_effect.hipass = _target_reverb_hipass
#endregion

#region SPATIAL AUDIO UPDATE

func _on_spatial_audio_update(listener: Node3D) -> void:
	_update_volume_attenuation(listener)
	_update_panning_strength(listener)
	_update_air_absorption(listener)
	_update_reverb()
	_update_lowpass(listener)
#endregion

#region VOLUME ATTENUATION (inner / outer radius)

func _update_volume_attenuation(listener: Node3D) -> void:
	if not enable_volume_attenuation:
		_target_volume_db = _apply_external_volume_offset(_base_volume_db)
		return

	var dist := _listener_distance(listener)

	# Emit distance change when it moves enough (0.5 m threshold)
	if _last_listener_distance < 0.0 or abs(dist - _last_listener_distance) >= 0.5:
		_last_listener_distance = dist
		emit_signal("listener_distance_changed", dist)
	var outer_radius := inner_radius + falloff_distance
	# Zone flags for signal transitions
	var inside_inner := dist <= inner_radius
	var in_falloff := dist > inner_radius and dist <= outer_radius
	var audible := dist <= outer_radius

	# Emit transitions
	if inside_inner and not _was_inside_inner:
		emit_signal("inner_radius_entered", listener)
	if not inside_inner and _was_inside_inner:
		emit_signal("inner_radius_exited", listener)

	if in_falloff and not _was_in_falloff:
		emit_signal("falloff_zone_entered", listener)
	if not in_falloff and _was_in_falloff:
		emit_signal("falloff_zone_exited", listener)

	if audible and not _was_audible:
		emit_signal("attenuation_zone_entered", listener)
	if not audible and _was_audible:
		emit_signal("attenuation_zone_exited", listener)

	_was_inside_inner = inside_inner
	_was_in_falloff = in_falloff
	_was_audible = audible

	if inside_inner:
		_target_volume_db = _apply_external_volume_offset(_base_volume_db)
		return

	if dist >= outer_radius:
		_target_volume_db = _apply_external_volume_offset(minimum_volume_db)
		return

	# Normalised distance within the falloff zone (0 = inner edge, 1 = outer edge).
	var alpha := (dist - inner_radius) / falloff_distance
	var att := _apply_attenuation_function(alpha)
	# Interpolate in linear amplitude (not dB) for perceptually smoother falloff.
	var min_gain := pow(10.0, minimum_volume_db / 20.0)
	var base_gain := pow(10.0, _base_volume_db / 20.0)
	var gain := lerp(min_gain, base_gain, att)
	gain = max(gain, 1e-8)
	_target_volume_db = _apply_external_volume_offset(20.0 * log(gain) / log(10.0))


func _update_panning_strength(listener: Node3D) -> void:
	## Scales stereo panning when the listener is inside the inner radius.
	## 0 = centred, 1 = default, 2 = exaggerated.
	if not enable_volume_attenuation or is_equal_approx(inner_radius_panning_strength, 1.0):
		_target_panning_strength = _base_panning_strength
		return

	var dist := _listener_distance(listener)
	if dist >= inner_radius or inner_radius <= 0.0:
		_target_panning_strength = _base_panning_strength
		return

	# 0 at centre → 1 at inner_radius boundary.
	var ratio := dist / inner_radius
	# At the centre, apply the multiplier fully; at the edge, return to default.
	var centre_pan := clampf(_base_panning_strength * inner_radius_panning_strength, 0.0, 2.0)
	_target_panning_strength = lerpf(centre_pan, _base_panning_strength, ratio)


func _update_air_absorption(listener: Node3D) -> void:
	## Distance-based lowpass that models high-frequency decay through air.
	if not enable_air_absorption or global_effects_disabled:
		_target_air_absorption_cutoff = 20000.0
		return

	var dist := _listener_distance(listener)

	if dist <= air_absorption_min_distance:
		_target_air_absorption_cutoff = float(air_absorption_cutoff_freq_min)
		return

	if dist >= air_absorption_max_distance:
		_target_air_absorption_cutoff = float(air_absorption_cutoff_freq_max)
		return

	# Normalised position between min and max distance.
	var alpha := (dist - air_absorption_min_distance) / maxf(air_absorption_max_distance - air_absorption_min_distance, 0.001)

	if air_absorption_log_frequency_scaling:
		# Logarithmic interpolation for perceptually linear sweep.
		var log_min := log(maxf(float(air_absorption_cutoff_freq_min), 1.0))
		var log_max := log(maxf(float(air_absorption_cutoff_freq_max), 1.0))
		_target_air_absorption_cutoff = exp(lerpf(log_min, log_max, alpha))
	else:
		_target_air_absorption_cutoff = lerpf(float(air_absorption_cutoff_freq_min), float(air_absorption_cutoff_freq_max), alpha)

	# Emit air absorption changes when cutoff changes meaningfully
	if abs(_target_air_absorption_cutoff - _last_air_absorption_cutoff) > 1.0:
		emit_signal("air_absorption_updated", _target_air_absorption_cutoff)
		emit_signal("air_absorption_zone_changed", _target_air_absorption_cutoff)
		_last_air_absorption_cutoff = _target_air_absorption_cutoff


func _apply_attenuation_function(alpha: float) -> float:
	## Returns 1.0 (full volume) → 0.0 (silent) for alpha 0 → 1.
	match attenuation_function:
		AttenuationFunction.LINEAR:
			return 1.0 - alpha
		AttenuationFunction.LOGARITHMIC:
			# Fast drop close, slow tail — good for spot sounds.
			return 1.0 - (log(alpha * 9.0 + 1.0) / log(10.0))
		AttenuationFunction.INVERSE:
			# Very steep near the source, nearly silent far away.
			return 1.0 / (1.0 + alpha * 9.0)
		AttenuationFunction.LOG_REVERSE:
			# Stays loud across distance, drops dramatically at far end.
			return log(1.0 + (1.0 - alpha) * 9.0) / log(10.0)
		AttenuationFunction.NATURAL_SOUND:
			# Power curve — middle-ground between Logarithmic and Inverse.
			return pow(1.0 - alpha, 1.5)
		AttenuationFunction.USER_DEFINED:
			if user_attenuation_curve != null:
				return clampf(user_attenuation_curve.sample(clampf(alpha, 0.0, 1.0)), 0.0, 1.0)
			else:
				return 1.0 - alpha # fallback to linear if no curve
	return 1.0 - alpha
#endregion

#region REVERB (room-size estimation via omni raycasts)


## Absorption per band (x = low, y = mid, z = high). Soundproof materials absorb everything.
static func _material_bands(mat: AcousticMaterial) -> Vector3:
	if mat.total_absorption:
		return Vector3.ONE
	return Vector3(mat.absorption_low, mat.absorption_mid, mat.absorption_high)


static func _rng_unit_vector(rng: RandomNumberGenerator) -> Vector3:
	var v := Vector3(rng.randfn(), rng.randfn(), rng.randfn())
	return v.normalized() if v.length_squared() > 0.000001 else Vector3.UP


## Transmission share (0–1) as a loss in dB, capped at 60 dB.
static func _transmission_loss_db(transmission: float) -> float:
	return -20.0 * log(maxf(transmission, 0.001)) / log(10.0)


func _update_omni_distance(ray: RayCast3D, idx: int) -> void:
	ray.force_raycast_update()
	_reflection_paths[idx] = []
	_reflection_escaped[idx] = false
	_ray_absorptions[idx] = -1.0  # -1 = no hit / escaped
	_ray_total_absorption[idx] = false
	_ray_total_absorption_transition_speeds[idx] = _DEFAULT_TOTAL_ABSORPTION_TRANSITION_SPEED
	_ray_material_names[idx] = ""
	_ray_band_absorptions[idx] = Vector3(-1, -1, -1)

	if ray.get_collider() == null:
		_distances[idx] = max_raycast_distance
		_reflection_escaped[idx] = true
		ray.enabled = false
		return

	var first_hit := ray.get_collision_point()
	var total_dist := global_position.distance_to(first_hit)

	# Sample absorption from the first-hit surface (only if it has a material).
	var first_absorption := -1.0  # -1 = no material found
	var first_bands := Vector3(-1, -1, -1)
	var first_scattering := 0.0
	var first_mat_name := ""
	var collider := ray.get_collider() as Node
	emit_signal("reverb_ray_collided", first_hit, global_position, collider)
	var ab := AcousticBody.find_for_collider(collider)
	if ab != null and ab.acoustic_material != null:
		var mat := ab.acoustic_material
		first_scattering = mat.scattering
		_ray_total_absorption[idx] = mat.total_absorption
		if mat.total_absorption:
			_ray_total_absorption_transition_speeds[idx] = mat.total_absorption_transition_speed
		if surface_absorption:
			first_bands = _material_bands(mat)
			first_absorption = (first_bands.x + first_bands.y + first_bands.z) / 3.0
			if mat.resource_name != "":
				first_mat_name = mat.resource_name
			elif mat.resource_path != "":
				first_mat_name = mat.resource_path.get_file().get_basename()
			else:
				first_mat_name = "AcousticMaterial"
	_ray_absorptions[idx] = first_absorption
	_ray_band_absorptions[idx] = first_bands
	_ray_material_names[idx] = first_mat_name

	# Reflections only for Fibonacci mode with reflections > 0.
	if ray_distribution != RayDistribution.FIBONACCI_SPHERE or fibonacci_ray_reflections <= 0:
		_distances[idx] = total_dist
		ray.enabled = false
		return

	# Trace reflections using the physics space directly.
	var space := get_world_3d().direct_space_state
	var params := PhysicsRayQueryParameters3D.new()
	params.collision_mask = reverb_collision_mask

	var path : Array[Vector3] = [global_position, first_hit]
	var current_pos := first_hit
	var incoming_dir := (first_hit - global_position).normalized()
	var current_normal := ray.get_collision_normal()
	var remaining_dist := max_raycast_distance - total_dist

	# Accumulate absorption across all bounces (only surfaces with materials).
	var absorption_sum := maxf(first_absorption, 0.0)
	var band_sum := first_bands if first_absorption >= 0.0 else Vector3.ZERO
	var absorption_count := 1 if first_absorption >= 0.0 else 0
	var current_scattering := first_scattering
	var rng := RandomNumberGenerator.new()

	for bounce in fibonacci_ray_reflections:
		if remaining_dist <= 0.01:
			break
		# Reflect the incoming direction about the surface normal.
		var reflect_dir := incoming_dir - 2.0 * incoming_dir.dot(current_normal) * current_normal
		reflect_dir = reflect_dir.normalized()

		# Rough surfaces (high scattering) spread the bounce out instead of
		# mirroring it. Seeded per ray and bounce, so a still scene stays still.
		if current_scattering > 0.0:
			rng.seed = hash([idx, bounce])
			var diffuse_dir := (current_normal + _rng_unit_vector(rng)).normalized()
			reflect_dir = reflect_dir.lerp(diffuse_dir, clampf(current_scattering, 0.0, 1.0)).normalized()

		# Offset slightly to avoid self-intersection.
		params.from = current_pos + current_normal * 0.01
		params.to = params.from + reflect_dir * remaining_dist

		var result := space.intersect_ray(params)
		if result.is_empty():
			# Ray escaped — sound energy lost to open space.
			# Append the escaped endpoint for red debug drawing but
			# do NOT count this distance (it never hit a surface).
			var escape_end := params.from + reflect_dir * remaining_dist
			path.append(escape_end)
			_reflection_escaped[idx] = true
			break

		var hit_point : Vector3 = result["position"]
		var seg_dist := current_pos.distance_to(hit_point)
		total_dist += seg_dist
		remaining_dist -= seg_dist
		path.append(hit_point)

		# Emit signal for reverb/reflection ray collision
		var bounce_collider : Node = result["collider"]
		emit_signal("reverb_ray_collided", hit_point, current_pos, bounce_collider)

		# Sample absorption from the bounced surface (skip if no material).
		var bounce_ab := AcousticBody.find_for_collider(bounce_collider)
		current_scattering = 0.0
		if bounce_ab != null and bounce_ab.acoustic_material != null:
			var bmat := bounce_ab.acoustic_material
			current_scattering = bmat.scattering
			if bmat.total_absorption:
				_ray_total_absorption[idx] = true
				_ray_total_absorption_transition_speeds[idx] = minf(
					_ray_total_absorption_transition_speeds[idx],
					bmat.total_absorption_transition_speed
				)
			if surface_absorption:
				var bounce_bands := _material_bands(bmat)
				absorption_sum += (bounce_bands.x + bounce_bands.y + bounce_bands.z) / 3.0
				band_sum += bounce_bands
				absorption_count += 1

		incoming_dir = reflect_dir
		current_normal = result["normal"]
		current_pos = hit_point

	# Store the average absorption across all hits in this ray's path.
	if surface_absorption and absorption_count > 0:
		_ray_absorptions[idx] = absorption_sum / float(absorption_count)
		_ray_band_absorptions[idx] = band_sum / float(absorption_count)

	_distances[idx] = total_dist
	_reflection_paths[idx] = path
	ray.enabled = false


func _update_reverb() -> void:
	if _reverb_effect == null:
		return

	if global_effects_disabled or not room_size_reverb:
		_target_reverb_wetness = 0.0
		_target_reverb_room_size = 0.0
		_target_reverb_damping = 0.0
		_target_reverb_hipass = 0.0
		_openness = 0.0
		return

	var omni_count := maxi(_distances.size() - 1, 1)  # exclude Target ray (last)
	var room_size := 0.0
	var floor_cos_threshold := cos(deg_to_rad(floor_angle_threshold))
	var active_count := 0  # rays actually considered (after floor exclusion)

	# Openness is computed as a continuous value per ray rather than a binary
	# escaped/not-escaped count.  A ray that travels 95 % of max_raycast_distance
	# before hitting something is almost as "open" as one that fully escapes.
	var openness_sum := 0.0

	for i in range(omni_count):
		# Skip rays pointing at the floor when floor ignore is enabled.
		if ignore_floor and i < _ray_directions.size():
			if _ray_directions[i].y <= -floor_cos_threshold:
				continue

		active_count += 1
		var d : float = _distances[i]
		var escaped : bool = i < _reflection_escaped.size() and _reflection_escaped[i]

		if escaped:
			# Fully escaped — maximum openness and room-size contribution.
			openness_sum += 1.0
		elif d > 0.0:
			# Distance-based openness: rays that travel far indicate open space.
			openness_sum += d / max_raycast_distance

	var active_f := float(maxi(active_count, 1))

	# Openness ratio: 0.0 = fully enclosed, 1.0 = fully open/outdoor.
	_openness = openness_sum / active_f

	# Room size is the average normalised distance across all active rays.
	# In open environments this naturally approaches 1.0.
	for i in range(omni_count):
		if ignore_floor and i < _ray_directions.size():
			if _ray_directions[i].y <= -floor_cos_threshold:
				continue
		var d : float = _distances[i]
		var escaped : bool = i < _reflection_escaped.size() and _reflection_escaped[i]
		if escaped:
			room_size += 1.0 / active_f
		elif d > 0.0:
			room_size += (d / max_raycast_distance) / active_f

	room_size = minf(room_size, 1.0)

	# Enclosed spaces reflect energy back → high wetness.
	# Open spaces let energy escape → low wetness.
	# Use a power curve so wetness drops off faster as openness increases.
	var wetness := pow(1.0 - _openness, 2.0)

	# In outdoor environments, what little reverb remains should decay quickly.
	# Damping 0.0 = long tail (indoor), 1.0 = short tail (outdoor).
	var damping := lerpf(0.0, 1.0, _openness)
	var hipass := 0.0
	var total_absorption_hit := false
	var total_absorption_transition_speed := _DEFAULT_TOTAL_ABSORPTION_TRANSITION_SPEED

	#  Surface absorption modulation 
	# Average the absorption sampled from each omni ray that hit a surface.
	# This drives wetness down (absorptive walls eat energy) and damping up
	# (absorptive rooms decay faster).
	if surface_absorption:
		var abs_sum := 0.0
		var band_sum := Vector3.ZERO
		var abs_count := 0
		var floor_cos_abs := cos(deg_to_rad(floor_angle_threshold))
		for i in range(omni_count):
			if ignore_floor and i < _ray_directions.size() and _ray_directions[i].y <= -floor_cos_abs:
				continue
			if i < _ray_total_absorption.size() and _ray_total_absorption[i]:
				total_absorption_hit = true
				if i < _ray_total_absorption_transition_speeds.size():
					total_absorption_transition_speed = minf(
						total_absorption_transition_speed,
						_ray_total_absorption_transition_speeds[i]
					)
			if i < _ray_absorptions.size() and _ray_absorptions[i] >= 0.0:
				abs_sum += _ray_absorptions[i]
				band_sum += _ray_band_absorptions[i]
				abs_count += 1
		if abs_count > 0:
			var avg_abs := abs_sum / float(abs_count)
			var avg_bands := band_sum / float(abs_count)
			# Wetness: reflective surfaces (low absorption) preserve reverb;
			# absorptive surfaces reduce it.
			wetness *= lerpf(1.0, 1.0 - avg_abs, absorption_wetness_influence)
			# Damping is how fast the highs die away, so it follows the high band.
			damping = clampf(damping + avg_bands.z * absorption_damping_influence, 0.0, 1.0)
			# Bass-absorbing rooms get a thinner reverb low end.
			hipass = clampf(avg_bands.x * absorption_bass_influence, 0.0, 1.0)
	else:
		var floor_cos_total := cos(deg_to_rad(floor_angle_threshold))
		for i in range(omni_count):
			if ignore_floor and i < _ray_directions.size() and _ray_directions[i].y <= -floor_cos_total:
				continue
			if i < _ray_total_absorption.size() and _ray_total_absorption[i]:
				total_absorption_hit = true
				if i < _ray_total_absorption_transition_speeds.size():
					total_absorption_transition_speed = minf(
						total_absorption_transition_speed,
						_ray_total_absorption_transition_speeds[i]
					)
				break

	if total_absorption_hit:
		_active_total_absorption_transition_speed = total_absorption_transition_speed
		wetness = minf(wetness, _TOTAL_ABSORPTION_REVERB_WETNESS_CAP)
		damping = maxf(damping, _TOTAL_ABSORPTION_REVERB_DAMPING_FLOOR)

	# Emit reverb changes when significant differences occur
	var prev_room := _last_reverb_room_size
	var prev_wet := _last_reverb_wetness
	var prev_damp := _last_reverb_damping

	_target_reverb_damping = damping
	_target_reverb_hipass = hipass
	_target_reverb_wetness = wetness
	_target_reverb_room_size = room_size

	if abs(_target_reverb_room_size - prev_room) > 0.01 or abs(_target_reverb_wetness - prev_wet) > 0.01 or abs(_target_reverb_damping - prev_damp) > 0.01:
		emit_signal("reverb_updated", _target_reverb_room_size, _target_reverb_wetness, _target_reverb_damping)
		emit_signal("reverb_zone_changed", _target_reverb_room_size, _target_reverb_wetness)

	_last_reverb_room_size = _target_reverb_room_size
	_last_reverb_wetness = _target_reverb_wetness
	_last_reverb_damping = _target_reverb_damping
#endregion

#region OCCLUSION (single target raycast)

func _update_lowpass(listener: Node3D) -> void:
	_hard_muted_by_total_absorption = false
	_occlusion_volume_db = 0.0

	if _lowpass_filter == null or not audio_occlusion:
		_target_lowpass_cutoff = float(open_lowpass_cutoff)
		return

	if is_external_occlusion_held():
		var prev_wall_count := _last_wall_count
		_target_lowpass_cutoff = float(open_lowpass_cutoff)
		_last_wall_count = 0
		_last_wall_materials.clear()
		_last_wall_losses_db.clear()
		if prev_wall_count > 0:
			_last_emitted_occlusion_cutoff = _target_lowpass_cutoff
			emit_signal("occlusion_changed", 0, _target_lowpass_cutoff)
			emit_signal("audio_unoccluded", listener)
		return

	if global_effects_disabled:
		_target_lowpass_cutoff = float(open_lowpass_cutoff)
		return

	if _target_raycast == null:
		return

	# When volume attenuation is enabled, use the outer radius as the
	# effective range for occlusion — the sound is inaudible beyond it.
	# Otherwise fall back to max_distance / max_raycast_distance.
	var effective_max_dist : float
	if enable_volume_attenuation:
		effective_max_dist = inner_radius + falloff_distance
	else:
		effective_max_dist = max_distance if max_distance > 0.0 else max_raycast_distance

	var dist_to_player := clampf(
		listener.global_position.distance_to(global_position), 0.0, effective_max_dist
	)

	# Disable the ray when the listener is out of range. A routed distance
	# counts here, but the ray itself still runs in a straight line.
	if _listener_distance(listener) >= effective_max_dist:
		_target_raycast.enabled = false
		_target_lowpass_cutoff = float(open_lowpass_cutoff)
		return

	# We still point the RayCast3D node toward the listener for the debug
	# overlay's occluded/clear colouring, but the actual multi-hit detection
	# uses PhysicsDirectSpaceState3D so we can march through multiple walls.
	_target_raycast.enabled = true
	_target_raycast.target_position = (
		(listener.global_position - global_position).normalized() * dist_to_player
	)
	_target_raycast.force_raycast_update()

	#  Multi-hit ray march 
	# Walk from emitter → listener, detecting each wall entry.
	var space := get_world_3d().direct_space_state
	var ray_dir := (listener.global_position - global_position).normalized()
	var params := PhysicsRayQueryParameters3D.new()
	params.collision_mask = occlusion_collision_mask
	params.collide_with_areas = false

	# Exclude the listener's CharacterBody3D so the player's own collision
	# shapes aren't detected as walls.
	if ignore_listener_body:
		var body := _find_character_body(listener)
		if body != null:
			params.exclude = [body.get_rid()]

	var march_pos := global_position
	var wall_count := 0
	var prev_wall_count := _last_wall_count
	var open_hz := float(open_lowpass_cutoff)
	var occl_hz := float(occluded_lowpass_cutoff_minimum)
	var wall_materials : Array[String] = []
	var wall_losses : Array[float] = []
	var total_absorption_blocked := false
	var total_absorption_transition_speed := _DEFAULT_TOTAL_ABSORPTION_TRANSITION_SPEED

	# How far toward the fully-muffled cutoff the walls push the sound (0–1+).
	var muffle := 0.0
	# Cumulative volume reduction from low-frequency blocking per wall.
	var vol_reduction_db := 0.0

	for _hit_idx in max_occlusion_hits:
		params.from = march_pos
		params.to = listener.global_position
		var result := space.intersect_ray(params)
		if result.is_empty():
			break  # clear line to listener

		var hit_point : Vector3 = result["position"]
		var dist_hit := global_position.distance_to(hit_point)

		# Make sure the hit is between emitter and listener.
		if dist_hit >= dist_to_player:
			break

		wall_count += 1

		# Look for an AcousticBody on the collider to get material data.
		# Uses find_for_collider to also resolve CSG internal StaticBody3D.
		var collider : Node = result["collider"]
		emit_signal("occlusion_ray_collided", hit_point, march_pos, collider, listener)
		var acoustic_body := AcousticBody.find_for_collider(collider)
		var mat_name := "(fallback)"

		var t_high := fallback_transmission
		var t_mid := fallback_transmission
		var t_low := fallback_transmission

		if acoustic_body != null and acoustic_body.acoustic_material != null:
			var mat := acoustic_body.acoustic_material
			t_high = mat.transmission_high
			t_mid = mat.transmission_mid
			t_low = mat.transmission_low
			if mat.total_absorption:
				total_absorption_blocked = true
				total_absorption_transition_speed = minf(
					total_absorption_transition_speed,
					mat.total_absorption_transition_speed
				)
				t_high = 0.0
				t_mid = 0.0
				t_low = 0.0
			# Use the resource name, or the file name, or a fallback.
			if mat.resource_name != "":
				mat_name = mat.resource_name
			elif mat.resource_path != "":
				mat_name = mat.resource_path.get_file().get_basename()
			else:
				mat_name = "AcousticMaterial"

		wall_materials.append(mat_name)

		# Muffling comes from how little high and mid sound gets through,
		# measured as a loss in dB so thin and thick walls stay distinct.
		# A loss of _FULL_MUFFLE_LOSS_DB reaches the fully-muffled cutoff.
		var loss_db := 0.7 * _transmission_loss_db(t_high) + 0.3 * _transmission_loss_db(t_mid)
		wall_losses.append(loss_db)
		muffle += loss_db / _FULL_MUFFLE_LOSS_DB

		# Low-frequency blocking contributes a volume reduction.
		# Raw: -20*log10(0.03) ≈ 30 dB — far too aggressive unscaled.
		vol_reduction_db += _transmission_loss_db(t_low) * occlusion_volume_strength

		# Advance past the wall.
		march_pos = hit_point + ray_dir * 0.02

	_last_wall_count = wall_count
	_last_wall_losses_db = wall_losses
	_last_wall_materials = wall_materials

	if wall_count == 0:
		_target_lowpass_cutoff = open_hz
	elif total_absorption_blocked:
		# Any soundproof wall in the path fully occludes direct sound.
		_hard_muted_by_total_absorption = true
		_active_total_absorption_transition_speed = total_absorption_transition_speed
		_target_lowpass_cutoff = _TOTAL_ABSORPTION_LOWPASS_HZ
		_target_volume_db = _TOTAL_ABSORPTION_MUTE_DB
	else:
		# Move the cutoff on a log scale: equal steps sound equally darker.
		var lp_cutoff := exp(lerpf(log(open_hz), log(occl_hz), clampf(muffle, 0.0, 1.0)))

		# Apply volume reduction from low-frequency blocking.
		# Cap at the configured maximum to avoid silence behind many walls.
		vol_reduction_db = minf(vol_reduction_db, max_occlusion_volume_reduction)
		_occlusion_volume_db = vol_reduction_db
		_target_volume_db = maxf(_target_volume_db - vol_reduction_db, minimum_volume_db)

		# Apply occlusion strength.
		# 0–1 : lerp from open toward the computed cutoff.
		# >1  : push past occluded cutoff toward a 20 Hz hard floor.
		var strength_floor := 20.0
		if occlusion_strength <= 1.0:
			_target_lowpass_cutoff = lerpf(open_hz, lp_cutoff, occlusion_strength)
		else:
			var excess := (occlusion_strength - 1.0) / 4.0
			_target_lowpass_cutoff = lerpf(lp_cutoff, strength_floor, excess)

	# Emit occlusion signals once the new values are known.
	var cutoff_changed := absf(_target_lowpass_cutoff - _last_emitted_occlusion_cutoff) > maxf(1.0, _last_emitted_occlusion_cutoff * 0.01)
	if wall_count != prev_wall_count or (wall_count > 0 and cutoff_changed):
		_last_emitted_occlusion_cutoff = _target_lowpass_cutoff
		emit_signal("occlusion_changed", wall_count, _target_lowpass_cutoff)
		if wall_count > 0 and prev_wall_count == 0:
			emit_signal("audio_occluded", listener, wall_count)
		elif wall_count == 0 and prev_wall_count > 0:
			emit_signal("audio_unoccluded", listener)
#endregion

#region DEBUG OVERLAY
const _DBG_TEXT := Color(0.92, 0.94, 0.97)
const _DBG_GOOD := Color(0.45, 0.9, 0.6)
const _DBG_WARN := Color(1.0, 0.8, 0.35)
const _DBG_BAD := Color(1.0, 0.45, 0.45)
const _DBG_RAYS_MAX_H := 200.0
const _DBG_OVERLAY_SCENE := preload("debug/debug_overlay.tscn")
const _DBG_PANEL_SCENE := preload("debug/debug_panel.tscn")
const _DBG_ROW_SCENE := preload("debug/debug_row.tscn")
const _DBG_CONNECTOR_SCENE := preload("debug/debug_connector.tscn")


## Adds the overlay the panels stack in, shared by every player. In the
## editor it sits in the 3D view; in game it goes above the game's own UI.
func _ensure_shared_debug_container() -> void:
	if _debug_shared_layer != null and is_instance_valid(_debug_shared_layer):
		return
	_debug_shared_layer = _DBG_OVERLAY_SCENE.instantiate()
	_debug_shared_vbox = _debug_shared_layer.get_node("%SourceList")
	_debug_shared_lines = _debug_shared_layer.get_node("%Connectors")
	if Engine.is_editor_hint():
		(_debug_shared_layer.get_node("%DebugScroll") as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
		get_viewport().add_child(_debug_shared_layer)
		return
	get_tree().root.add_child.call_deferred(_debug_shared_layer)


## Fills a list with [key, value, colour] rows, reusing its rows.
static func _dbg_fill(list: Control, rows: Array) -> void:
	while list.get_child_count() < rows.size():
		list.add_child(_DBG_ROW_SCENE.instantiate())
	for i in list.get_child_count():
		var row_node := list.get_child(i)
		var shown := i < rows.size()
		row_node.visible = shown
		if shown:
			var row: Array = rows[i]
			(row_node.get_node("Key") as Label).text = row[0]
			var v := row_node.get_node("Value") as Label
			v.text = row[1]
			v.add_theme_color_override("font_color", row[2] if row.size() > 2 else _DBG_TEXT)


func _setup_debug_overlay() -> void:
	_ensure_shared_debug_container()

	_debug_panel = _DBG_PANEL_SCENE.instantiate()
	_debug_panel.name = "DebugPanel_%s" % name
	# The overlay sorts the panels by how close their source is.
	_debug_panel.set_meta(&"source", self)
	_debug_accent_bar = _debug_panel.get_node("%AccentBar")
	_debug_title = _debug_panel.get_node("%Title")
	_debug_details_btn = _debug_panel.get_node("%DetailsButton")
	_debug_status = _debug_panel.get_node("%Status")
	_debug_summary_grid = _debug_panel.get_node("%Summary")
	_debug_level_bar = _debug_panel.get_node("%LevelBar")
	_debug_details_box = _debug_panel.get_node("%Details")
	_debug_sound_grid = _debug_panel.get_node("%SoundRows")
	_debug_walls_grid = _debug_panel.get_node("%WallsRows")
	_debug_room_grid = _debug_panel.get_node("%RoomRows")
	_debug_route_head = _debug_panel.get_node("%RouteHead")
	_debug_route_grid = _debug_panel.get_node("%RouteRows")
	_debug_rays_toggle = _debug_panel.get_node("%RaysToggle")
	_debug_rays_scroll = _debug_panel.get_node("%RaysScroll")
	_debug_rays_label = _debug_panel.get_node("%RaysList")
	_debug_hint = _debug_panel.get_node("%Hint")
	_debug_details_btn.pressed.connect(_toggle_debug_details)
	_debug_rays_toggle.pressed.connect(_on_rays_toggle_pressed)
	_debug_rays_label.meta_clicked.connect(_on_ray_meta_clicked)
	_debug_shared_vbox.add_child(_debug_panel)

	# Line from the panel to the sound, drawn outside the scroll list.
	_debug_connector_line = _DBG_CONNECTOR_SCENE.instantiate()
	_debug_connector_line.name = "Connector_%s" % name
	_debug_shared_lines.add_child(_debug_connector_line)
	_apply_debug_theme()
	_sync_debug_details()


func _apply_debug_theme() -> void:
	if _debug_panel == null:
		return
	_debug_accent_bar.color = debug_accent_color
	var fill := _debug_level_bar.get_theme_stylebox("fill") as StyleBoxFlat
	if fill != null:
		fill.bg_color = debug_accent_color
	_debug_connector_line.default_color = Color(debug_accent_color, 0.55)


## Shows or hides the details on every panel.
func _toggle_debug_details() -> void:
	_debug_details_shown = not _debug_details_shown
	_sync_debug_details()
	debug_overlay_toggled.emit(_debug_details_shown)


func _sync_debug_details() -> void:
	if _debug_details_box == null:
		return
	_debug_details_box.visible = _debug_details_shown
	_debug_details_btn.text = ("Less  %s" if _debug_details_shown else "More  %s") % OS.get_keycode_string(debug_toggle_details_key)
	_debug_hint.visible = _debug_details_shown
	_update_debug_hint()


func _update_debug_hint() -> void:
	var keys := [OS.get_keycode_string(debug_toggle_effects_key), OS.get_keycode_string(debug_toggle_shapes_key)]
	var text := "%s effects   %s shapes" % keys
	# A path agent adds its own keys.
	if _external_navigation_debug_active and _external_navigation_debug.has("keys"):
		text += "   " + str(_external_navigation_debug["keys"])
	_debug_hint.text = text


func _on_rays_toggle_pressed() -> void:
	_debug_rays_expanded = not _debug_rays_expanded
	_debug_rays_scroll.visible = _debug_rays_expanded


func _on_ray_meta_clicked(meta: Variant) -> void:
	var key := str(meta)
	if key.begins_with("ray_"):
		var idx := key.substr(4).to_int()
		_debug_ray_reflections_expanded[idx] = not _debug_ray_reflections_expanded.get(idx, false)


static func _dbg_hz(hz: float) -> String:
	return "open" if hz >= 19900.0 else "%d Hz" % int(hz)


func _print_debug(listener: Node3D) -> void:
	if not is_instance_valid(_debug_panel):
		_setup_debug_overlay()
	_debug_panel.visible = true

	var dist := _listener_distance(listener)
	var info := {
		"distance": dist,
		"volume_db_target": _target_volume_db,
		"lowpass_cutoff": _target_lowpass_cutoff,
		"reverb_room_size": _target_reverb_room_size,
		"reverb_wetness": _target_reverb_wetness,
		"reverb_damping": _target_reverb_damping,
		"wall_count": _last_wall_count,
		"navigation_proxy_active": _external_navigation_debug_active,
	}
	if _external_navigation_debug_active:
		info["navigation"] = _external_navigation_debug
	spatial_audio_debug.emit(info)

	if _debug_details_box.visible != _debug_details_shown:
		_sync_debug_details()
	elif _debug_details_shown:
		_update_debug_hint()
	var nav := _external_navigation_debug if _external_navigation_debug_active else {}
	var nav_state := str(nav.get("state", ""))
	var effects_off := global_effects_disabled or not effects_enabled

	# Header and status line.
	_debug_title.text = get_parent().name if name == "Audio" and get_parent() != null else str(name)
	var parts: PackedStringArray = []
	parts.append("Playing" if playing else "Stopped")
	parts.append("Outdoor" if _openness > 0.5 else ("Semi-open" if _openness > 0.1 else "Indoor"))
	if effects_off:
		parts.append("Effects off")
	parts.append("%d FPS" % Engine.get_frames_per_second())
	_debug_status.text = "   ".join(parts)

	# Summary.
	var rows: Array = []
	var dist_text := "%.1f m" % dist
	if has_external_distance():
		dist_text += "  routed"
	rows.append(["Distance", dist_text])
	rows.append(["Level", ("%.1f dB" % volume_db) if playing else "silent"])
	if _hard_muted_by_total_absorption:
		rows.append(["Walls", "blocked", _DBG_BAD])
	elif _last_wall_count == 0:
		rows.append(["Walls", "none", _DBG_GOOD])
	else:
		rows.append(["Walls", "%d   %s" % [_last_wall_count, ", ".join(_last_wall_materials)], _DBG_WARN])
	var cut := _combined_cutoff()
	rows.append(["Lowpass", _dbg_hz(cut) + ("  bypassed" if effects_off else ""), _DBG_TEXT if cut >= 19900.0 else _DBG_WARN])
	if room_size_reverb:
		rows.append(["Reverb", "bypassed" if effects_off else "size %.2f   wet %.2f" % [_target_reverb_room_size, _target_reverb_wetness]])
	if _external_navigation_debug_active:
		match nav_state:
			"DIRECT":
				rows.append(["Route", "direct", _DBG_GOOD])
			"ROUTED":
				var corners := int(nav.get("corners", 0))
				rows.append(["Route", "%d corner%s   %.0f° bend" % [corners, "" if corners == 1 else "s", float(nav.get("bend_degrees", 0.0))], _DBG_WARN])
			_:
				rows.append(["Route", "no route", _DBG_BAD])
	_dbg_fill(_debug_summary_grid, rows)
	_debug_level_bar.value = clampf(db_to_linear(volume_db), 0.0, 1.0) if playing else 0.0

	if not _debug_details_shown:
		return

	# Sound.
	rows = []
	rows.append(["Volume", "%.1f dB  →  %.1f dB" % [volume_db, _target_volume_db]])
	var cur_cut := _lowpass_filter.cutoff_hz if _lowpass_filter != null else 20000.0
	rows.append(["Lowpass", "%s  →  %s" % [_dbg_hz(cur_cut), _dbg_hz(_combined_cutoff())]])
	if enable_volume_attenuation:
		var outer := inner_radius + falloff_distance
		var zone := "inside" if dist <= inner_radius else ("falloff" if dist < outer else "out of range")
		rows.append(["Range", "%.1f m  to  %.1f m   %s" % [inner_radius, outer, zone]])
		rows.append(["Curve", AttenuationFunction.keys()[attenuation_function].capitalize()])
	else:
		var max_d := max_distance if max_distance > 0.0 else max_raycast_distance
		rows.append(["Range", "%.1f m" % max_d])
	if not is_equal_approx(inner_radius_panning_strength, 1.0):
		rows.append(["Panning", "%.2f  →  %.2f" % [panning_strength, _target_panning_strength]])
	if enable_air_absorption:
		rows.append(["Air", _dbg_hz(_target_air_absorption_cutoff)])
	if _external_lowpass_hz < 19900.0:
		rows.append(["Bend", _dbg_hz(_external_lowpass_hz)])
	rows.append(["Bus", "%s  (%d)" % [_bus_name, _bus_idx]])
	_dbg_fill(_debug_sound_grid, rows)

	# Walls.
	rows = []
	rows.append(["Cutoff", _dbg_hz(_target_lowpass_cutoff)])
	if _last_wall_losses_db.size() > 0:
		var losses: PackedStringArray = []
		for loss in _last_wall_losses_db:
			losses.append("%.0f dB" % loss)
		rows.append(["Loss", ", ".join(losses)])
	if _occlusion_volume_db > 0.0:
		rows.append(["Volume", "-%.1f dB" % _occlusion_volume_db])
	_dbg_fill(_debug_walls_grid, rows)

	# Room.
	rows = []
	if _reverb_effect != null:
		rows.append(["Wet", "%.2f  →  %.2f" % [_reverb_effect.wet, _target_reverb_wetness]])
		rows.append(["Size", "%.2f  →  %.2f" % [_reverb_effect.room_size, _target_reverb_room_size]])
		rows.append(["Damping", "%.2f  →  %.2f" % [_reverb_effect.damping, _target_reverb_damping]])
	var hit_sum := 0.0
	var hits := 0
	var floor_cos := cos(deg_to_rad(floor_angle_threshold))
	for i in range(_distances.size() - 1):
		if ignore_floor and i < _ray_directions.size() and _ray_directions[i].y <= -floor_cos:
			continue
		var escaped := i < _reflection_escaped.size() and _reflection_escaped[i]
		if not escaped and _distances[i] > 0.0:
			hit_sum += _distances[i]
			hits += 1
	rows.append(["Room", "about %.0f m across   %.0f%% open" % [hit_sum / maxf(hits, 1) * 2.0, _openness * 100.0]])
	if surface_absorption:
		var abs_sum := 0.0
		var band_sum := Vector3.ZERO
		var n := 0
		for i in _ray_absorptions.size():
			if _ray_absorptions[i] >= 0.0:
				abs_sum += _ray_absorptions[i]
				band_sum += _ray_band_absorptions[i]
				n += 1
		var bands := (band_sum / maxf(n, 1)).clamp(Vector3.ZERO, Vector3.ONE)
		rows.append(["Absorbs", "%.2f   low %.2f   high %.2f" % [abs_sum / maxf(n, 1), bands.x, bands.z]])
	_dbg_fill(_debug_room_grid, rows)

	# Route.
	_debug_route_head.visible = _external_navigation_debug_active
	_debug_route_grid.visible = _external_navigation_debug_active
	if _external_navigation_debug_active:
		rows = []
		rows.append(["Agent", str(nav.get("agent_name", ""))])
		rows.append(["State", nav_state.capitalize()])
		rows.append(["Length", "%.1f m   straight %.1f m" % [float(nav.get("route_length", 0.0)), float(nav.get("direct_distance", 0.0))]])
		rows.append(["Emitter", "%.1f m away" % float(nav.get("emitter_distance", 0.0))])
		var fill_text := "%d cells of %.2f m   %.0f ms" % [int(nav.get("cells", 0)), float(nav.get("cell_size", 0.0)), float(nav.get("build_ms", 0.0))]
		if bool(nav.get("building", false)):
			fill_text += "   updating"
		rows.append(["Fill", fill_text])
		_dbg_fill(_debug_route_grid, rows)

	# Rays.
	var omni := maxi(_ray_names.size() - 1, 0)
	_debug_rays_toggle.text = "%s  RAYS  %d  %s" % ["▾" if _debug_rays_expanded else "▸", omni, RayDistribution.keys()[ray_distribution].capitalize()]
	if not _debug_rays_expanded:
		return
	var r := ""
	var lines := 0
	for i in _distances.size():
		var ray_name: String = _ray_names[i] if i < _ray_names.size() else "?"
		var has_refl := i < _reflection_paths.size() and _reflection_paths[i].size() > 2
		var escaped := i < _reflection_escaped.size() and _reflection_escaped[i]
		var floored := ignore_floor and i < _ray_directions.size() and _ray_directions[i].y <= -floor_cos
		var d_str := "floor" if floored else ("open" if escaped and not has_refl else ("%.1f m" % _distances[i] if _distances[i] > 0.0 else "-"))
		var mat := ""
		if surface_absorption and i < _ray_material_names.size() and _ray_material_names[i] != "":
			mat = "  [color=#8c99ad]%s[/color]" % _ray_material_names[i]
		if has_refl:
			var open: bool = _debug_ray_reflections_expanded.get(i, false)
			var refl: int = _reflection_paths[i].size() - 2 - (1 if escaped else 0)
			r += "[url=ray_%d]%s %s[/url]  %s  [color=#8c99ad]%d bounce%s%s[/color]%s\n" % [i, "▾" if open else "▸", ray_name, d_str, refl, "" if refl == 1 else "s", ", escaped" if escaped else "", mat]
			lines += 1
			if open:
				var path: Array = _reflection_paths[i]
				for seg in range(path.size() - 1):
					var seg_d := (path[seg] as Vector3).distance_to(path[seg + 1] as Vector3)
					var esc := escaped and seg == path.size() - 2
					r += "      [color=#8c99ad]%d[/color]  %.1f m%s\n" % [seg, seg_d, "  escaped" if esc else ""]
					lines += 1
		else:
			var c := "#8c99ad" if floored else ("#ff7373" if escaped else "#ebeff7")
			r += "   %s  [color=%s]%s[/color]%s\n" % [ray_name, c, d_str, mat]
			lines += 1
	_debug_rays_label.text = r
	# Cap the list's height without waiting a frame for layout.
	var content_h := lines * 17.0
	_debug_rays_scroll.custom_minimum_size.y = minf(content_h, _DBG_RAYS_MAX_H)
	_debug_rays_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO if content_h > _DBG_RAYS_MAX_H else ScrollContainer.SCROLL_MODE_DISABLED
#endregion

#region DEBUG DRAWING

## Shows the panel while display_debug_info is on and the listener is in
## range, and refreshes it ten times a second.
func _update_debug_panel(delta: float) -> void:
	if not display_debug_info:
		_hide_debug_panel()
		return
	var listener := _get_listener()
	if listener == null:
		_hide_debug_panel()
		return
	if enable_volume_attenuation and _listener_distance(listener) > inner_radius + falloff_distance:
		_hide_debug_panel()
		return
	_debug_refresh_left -= delta
	var shown := is_instance_valid(_debug_panel) and _debug_panel.visible
	var details_stale := _debug_details_box != null and _debug_details_box.visible != _debug_details_shown
	if not shown or details_stale or _debug_refresh_left <= 0.0:
		_debug_refresh_left = _DBG_REFRESH
		_print_debug(listener)


func _hide_debug_panel() -> void:
	if is_instance_valid(_debug_panel):
		_debug_panel.visible = false
	if is_instance_valid(_debug_connector_line):
		_debug_connector_line.visible = false


func _update_debug_connector_line() -> void:
	## Draws a 2D line from the debug overlay panel to the audio source's
	## screen-projected position. Runs every frame for smooth tracking.
	if _debug_connector_line == null or _debug_panel == null:
		return
	if not _debug_panel.visible:
		_debug_connector_line.visible = false
		return
	if Engine.is_editor_hint():
		_debug_connector_line.visible = false
		return

	var camera := get_viewport().get_camera_3d()
	if camera == null or camera.is_position_behind(global_position):
		_debug_connector_line.visible = false
		return

	var screen_pos := camera.unproject_position(global_position)
	# Anchor on the panel's right edge, level with the title.
	var panel_rect := _debug_panel.get_global_rect()
	var panel_anchor := Vector2(panel_rect.end.x, panel_rect.position.y + 24.0)
	# No line for a panel scrolled out of the list.
	var scroll := _debug_panel.get_parent().get_parent() as Control
	if scroll != null:
		var view := scroll.get_global_rect()
		if panel_anchor.y < view.position.y or panel_anchor.y > view.end.y:
			_debug_connector_line.visible = false
			return
	_debug_connector_line.clear_points()
	_debug_connector_line.add_point(panel_anchor)
	_debug_connector_line.add_point(screen_pos)
	_debug_connector_line.visible = true


func _setup_debug_mesh() -> void:
	_debug_immediate = ImmediateMesh.new()
	_debug_instance = MeshInstance3D.new()
	_debug_instance.name = "AudioDebug"
	_debug_instance.mesh = _debug_immediate
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.vertex_color_use_as_albedo = true
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_debug_instance.material_override = mat
	add_child(_debug_instance)


func _draw_debug_shapes(editor_selected: bool = false) -> void:
	if _debug_immediate == null:
		_setup_debug_mesh()

	_debug_immediate.clear_surfaces()
	_debug_immediate.surface_begin(Mesh.PRIMITIVE_LINES)

	if debug_draw_rays or editor_selected:
		_draw_debug_rays()

	# Inner / outer radius wireframe spheres.
	# Always shown when selected in the editor; at runtime, gated by the
	# debug_draw_radius export and hidden when attenuation is off or effects
	# have been toggled off via the debug key.
	var show_radius := editor_selected or (debug_draw_radius and not global_effects_disabled)
	if show_radius and enable_volume_attenuation:
		if inner_radius > 0.0:
			_draw_wireframe_sphere(Vector3.ZERO, inner_radius, Color(0.0, 1.0, 1.0, 0.5))
		var outer := inner_radius + falloff_distance
		_draw_wireframe_sphere(Vector3.ZERO, outer, Color(1.0, 0.55, 0.0, 0.45))

	# Playing-state indicator sphere — scales with camera distance so it
	# stays visible at long range.
	# Yellow = sound is still traveling (delay pending),
	# Green = perceived play duration (stream length from call),
	# Red = idle / finished.
	if debug_draw_playing_state or editor_selected:
		var state_color : Color
		if _pending_delay_timer != null:
			state_color = Color.YELLOW
		elif playing:
			state_color = Color.GREEN
		else:
			state_color = Color.RED
		var cam := _get_listener()
		var indicator_radius := 0.15
		if cam != null:
			var dist := global_position.distance_to(cam.global_position)
			indicator_radius = maxf(0.15, dist * 0.02)
		_draw_wireframe_sphere(Vector3.ZERO, indicator_radius, state_color, 16)

	_debug_immediate.surface_end()


func _draw_debug_rays() -> void:
	# Omni rays (blue) + reflection bounces (purple).
	for i in range(_raycasts.size()):
		var ray : RayCast3D = _raycasts[i]
		if ray == null or ray == _target_raycast:
			continue

		# Check if this ray has stored reflection path segments.
		if i < _reflection_paths.size() and _reflection_paths[i].size() >= 2:
			var path : Array = _reflection_paths[i]
			var escaped : bool = i < _reflection_escaped.size() and _reflection_escaped[i]
			for seg in range(path.size() - 1):
				var start := to_local(path[seg])
				var end := to_local(path[seg + 1])
				var col : Color
				if escaped and seg == path.size() - 2:
					# Last segment escaped (no hit) — red.
					col = Color(1.0, 0.15, 0.15, 0.7)
				elif seg == 0:
					col = Color(0.2, 0.5, 1.0, 0.7) # blue — first segment
				else:
					col = Color(0.7, 0.3, 1.0, 0.6) # purple — bounce
				_debug_immediate.surface_set_color(col)
				_debug_immediate.surface_add_vertex(start)
				_debug_immediate.surface_set_color(col)
				_debug_immediate.surface_add_vertex(end)
		else:
			# No reflections — draw the single ray segment.
			var world_dir := (ray.global_transform.basis * ray.target_position).normalized()
			var draw_len : float
			if i < _distances.size() and _distances[i] > 0.0:
				draw_len = minf(_distances[i], max_raycast_distance)
			else:
				draw_len = max_raycast_distance
			var start := to_local(ray.global_position)
			var end   := to_local(ray.global_position + world_dir * draw_len)
			var escaped : bool = i < _reflection_escaped.size() and _reflection_escaped[i]
			var col := Color(1.0, 0.15, 0.15, 0.7) if escaped else Color(0.2, 0.5, 1.0, 0.7)
			_debug_immediate.surface_set_color(col)
			_debug_immediate.surface_add_vertex(start)
			_debug_immediate.surface_set_color(col)
			_debug_immediate.surface_add_vertex(end)

	# Target ray (green = clear, red = occluded).
	# Direction is computed live every frame from the current listener position
	# so the line always tracks the camera regardless of update_frequency.
	var listener := _get_listener()
	if _target_raycast != null and listener != null:
		var to_listener := listener.global_position - global_position
		var dist_to_listener := to_listener.length()
		var t_max : float
		if enable_volume_attenuation:
			t_max = inner_radius + falloff_distance
		else:
			t_max = max_raycast_distance
		var t_len := minf(dist_to_listener, t_max)
		var t_dir := to_listener.normalized() if dist_to_listener > 0.0 else Vector3.FORWARD
		var t_start := to_local(global_position)
		var t_end   := to_local(global_position + t_dir * t_len)
		var tc := Color.GREEN
		if _target_raycast.is_colliding():
			var dist_to_wall := global_position.distance_to(
				_target_raycast.get_collision_point()
			)
			if dist_to_wall < t_len:
				tc = Color.RED
				# Cap the line at the collision point.
				t_end = to_local(global_position + t_dir * dist_to_wall)
		_debug_immediate.surface_set_color(tc)
		_debug_immediate.surface_add_vertex(t_start)
		_debug_immediate.surface_set_color(tc)
		_debug_immediate.surface_add_vertex(t_end)




func _draw_wireframe_sphere(center: Vector3, radius: float, color: Color, segments: int = 64) -> void:
	## Draws three orthogonal circles (XZ, XY, YZ) to approximate a wireframe sphere.
	for plane in 3:
		for i in segments:
			var a0 := (float(i) / float(segments)) * TAU
			var a1 := (float(i + 1) / float(segments)) * TAU
			var p0 : Vector3
			var p1 : Vector3
			match plane:
				0: # XZ (horizontal)
					p0 = center + Vector3(cos(a0) * radius, 0.0, sin(a0) * radius)
					p1 = center + Vector3(cos(a1) * radius, 0.0, sin(a1) * radius)
				1: # XY (front)
					p0 = center + Vector3(cos(a0) * radius, sin(a0) * radius, 0.0)
					p1 = center + Vector3(cos(a1) * radius, sin(a1) * radius, 0.0)
				2: # YZ (side)
					p0 = center + Vector3(0.0, cos(a0) * radius, sin(a0) * radius)
					p1 = center + Vector3(0.0, cos(a1) * radius, sin(a1) * radius)
			_debug_immediate.surface_set_color(color)
			_debug_immediate.surface_add_vertex(p0)
			_debug_immediate.surface_set_color(color)
			_debug_immediate.surface_add_vertex(p1)
#endregion
