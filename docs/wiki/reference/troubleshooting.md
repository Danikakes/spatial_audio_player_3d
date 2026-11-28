# Troubleshooting

## I can't hear the sound at all

The player starts its own audio bus when the scene runs. Check that `max_db` isn't turned right down, that
`inner_radius + falloff_distance` reaches the listener, and that `max_distance` is at least as far.

## Changing the volume does nothing

The player sets `volume_db` itself. Set the loudest volume with `max_db`.

## The sound is muffled with nothing in the way

The ray to the listener is hitting the player's own body. Leave `ignore_listener_body` on, or take the player's
collision layer out of `occlusion_collision_mask`. Turn on `debug_draw_rays` to see what the ray hits: a red line
means it's blocked.

## Walls muffle less than they used to

Since 4.0.0, muffling follows each wall's transmission. Walls without an `AcousticBody` now land around 2.4 kHz
instead of `occluded_lowpass_cutoff_minimum`. Lower `fallback_transmission`, raise `occlusion_strength`, or give
the walls a material like rock or carpet for a heavier muffle.

## Walls don't muffle the sound

The walls need collision on a layer in `occlusion_collision_mask`. CSG shapes need **Use Collision** on. A mesh
on its own has no collision.

## My material makes no difference

The `AcousticBody` must be a direct child of the body the rays hit. A CSG shape inside a `CSGCombiner3D` won't
work: put it on the combiner. The scene tree shows a warning on the `AcousticBody` when it's set up wrong.

## The reverb is too strong in small rooms

Lower `max_reverb_wetness`, or turn on `ignore_floor` so the floor doesn't count. Absorbent materials on the walls
also shorten the reverb.

## `play()` doesn't delay the sound

The delay only applies to `play_with_delay()`, with `enable_sound_delay` on. `play()` always plays straight away.

## `spatial_audio_playback_started` never fires

It's only emitted by `play_with_delay()`. Use that instead of `play()`.

## F1 turned off effects everywhere

The effects toggle is shared by every player. Press ++f1++ again, or call
`SpatialAudioPlayer3D.set_global_effects_disabled(false)`.

## The plugin's buses pile up in the Audio panel

Each player removes its bus when it leaves the tree. If buses stay behind, a player is still in the tree
somewhere, often hidden or in a pool.

## It's slow with many sounds

Raise `update_frequency` for sounds that don't move, turn on `update_only_while_playing` for sounds that are often
stopped, use `CLASSIC` ray distribution, and lower the ray counts.
See [Tips and recipes](../guides/tips-and-recipes.md).

## Still stuck?

Ask on the [Discord server](https://discord.gg/vKyVXppN75) or open an
[issue](https://github.com/Danikakes/spatial_audio_player_3d/issues) with your Godot version and what you tried.
