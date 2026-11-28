# Spatial Audio Extended: 3D Sound That Hears Your Level

**Your 3D sounds echo in big rooms, go muffled behind walls and fade naturally with distance, without any extra code.**

Swap an `AudioStreamPlayer3D` for a `SpatialAudioPlayer3D` and it starts casting rays into your level. It measures
the room, finds the walls between the sound and the camera, and drives its own reverb and lowpass filter from what
it finds. Tag your walls with materials like concrete, carpet or glass and each surface sounds different. It runs
in Godot 4, in the editor and in game, and it's free under the MIT Licence.

[Get it on itch.io](https://danikakes.itch.io/godot-spatial-audio-player-3d){ .md-button .md-button--primary } [GitHub](https://github.com/Danikakes/spatial_audio_player_3d){ .md-button } [Godot Asset Library](https://godotengine.org/asset-library/asset?filter=Spatial%20Audio%20Extended){ .md-button } [More plugins](https://danikakes.dev/){ .md-button }

![The atrium of the Sound Lab demo, where four speakers play one song](assets/screenshots/atrium.webp){ loading=lazy }

<div class="grid cards" markdown>

- **[Installation](getting-started/installation.md)**: add Spatial Audio Extended to your project.
- **[Your first steps](getting-started/first-steps.md)**: from a plain sound to a room that echoes.
- **[Surfaces and materials](guides/surfaces.md)**: make concrete, carpet and glass sound different.
- **[Troubleshooting](reference/troubleshooting.md)**: when something doesn't sound right.

</div>

## What you get

- Drop-in replacement for `AudioStreamPlayer3D`: your existing properties and calls keep working
- Distance falloff with an inner radius and five curves (Linear, Logarithmic, Inverse, Natural Sound, Log Reverse), or your own `Curve`
- Room reverb worked out live from raycasts, so sound changes as you walk from a closet into a hall
- Wall occlusion that counts up to 16 walls and muffles each one by its material, so glass sounds brighter than rock
- Acoustic materials with absorption, scattering and transmission per frequency band, plus 12 real-world presets
- Soundproof surfaces that block sound completely, like acoustic foam
- Air absorption that rolls off high frequencies over long distances
- Sound speed delay, so a distant explosion arrives a moment after you see it
- Sound routed around corners instead of through walls, with `SpatialReflectionNavigationAgent3D`
- Live ray and radius drawing in the editor, a compact in-game debug panel with a details view, and an F1 before-and-after toggle
- Signals for zone changes, occlusion, reverb, playback and debug data
- A one-click **AcousticBody** button in the 3D editor toolbar
- The Sound Lab demo: a walkable level with a room for every feature, which you can [play in your browser](demo.md)

## Requirements

- Godot 4.3 or newer, on any renderer (Forward+, Mobile or Compatibility).
- Collision shapes on the walls and floors you want sound to react to.

## More from Danikakes

Spatial Audio Extended, UE2GD, GoDNA and the rest of my Godot plugins are all on [danikakes.dev](https://danikakes.dev/).
My Unreal tools are on [Fab](https://www.fab.com/sellers/Danikakes).

[Visit danikakes.dev](https://danikakes.dev/){ .md-button } [Danikakes on Fab](https://www.fab.com/sellers/Danikakes){ .md-button }
