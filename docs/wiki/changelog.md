# Changelog

## 4.0.0

- Walls without an `AcousticBody` muffle less than before, around 2.4 kHz instead of 600 Hz (see [Troubleshooting](reference/troubleshooting.md#walls-muffle-less-than-they-used-to))
- Muffling follows each wall's high and mid transmission, so glass, concrete and rock sound different
- Reverb bass follows low-band absorption, with the new `absorption_bass_influence`
- Reverb damping follows high-band absorption
- Scattering spreads bounced rays on rough surfaces
- `update_only_while_playing`, to skip scans for idle sounds
- Players spread their scans over different frames
- `get_spatial_bus_name()` and `is_delay_pending()`
- `bus`, `max_raycast_distance`, `reverb_collision_mask` and `enable_volume_attenuation` can be changed while the scene runs
- Fix for the audio bus missing after a player is reparented or pooled
- Fix for a second `play_with_delay()` call not cancelling the first
- Fix for `stop()` not cancelling a delayed play
- Fix for `spatial_audio_playback_started` not firing when there's no delay
- Fix for `occlusion_ray_collided` never firing, and `reverb_ray_collided` only firing on bounces
- Fix for `occlusion_changed` reporting the previous cutoff
- `SpatialReflectionNavigationAgent3D` rebuilt. It fills the space with cells and finds the corner the sound comes around every frame, so the sound follows you with no lag. Settings cut from over 60 to 12, and the old properties are gone
- Sound around corners fades by the route length, and gets quieter and darker the more it bends
- Doors and moving walls change the route on their own
- `fill_range` keeps the fill inside the range the sound can be heard. Select the agent in the editor to see it as a ring
- New `AudioPathArea3D`, an optional area that keeps the navigation agent's fill inside box, sphere, cylinder or capsule shapes you size in the editor
- Distance falloff, panning and air absorption update every frame
- `set_external_distance()`, `get_listener_distance()`, `set_external_lowpass()` and `request_full_update()`
- Debug panel restyled, with a short view and a details view on F3 (`debug_toggle_details_key`) and `debug_accent_color`
- The debug panel shows while you're in range whether the sound is playing or not, and hides as soon as `display_debug_info` goes off
- F2 turns rays and radius spheres on and off together
- F4 and F5 draw the navigation agent's route and cells (`debug_toggle_route_key`, `debug_toggle_cells_key`)
- New Sound Lab demo, which replaces the old demo scene
- Play the Sound Lab in your browser on the [Demo](demo.md) page
- The debug panel and the **AcousticBody** button are scenes in `debug/` and `editor/`, so you can restyle them in the editor

## 3.0.1

28 February 2026

- Total absorption, for soundproof surfaces
- Acoustic Foam preset
- Fix for exported builds failing to load the plugin

## 3.0.0

24 February 2026

- `SpatialReflectionNavigationAgent3D`, for sound around corners (experimental)
- Material presets moved to `presets/materials/`
- New icon

## 2.4.0

23 February 2026

- Plugin moved into `addons/`, so it installs from the Asset Library as expected
- Better occlusion through several layers of walls
