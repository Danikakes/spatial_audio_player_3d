# About Spatial Audio Extended

Godot's `AudioStreamPlayer3D` handles panning and distance, but a sound in a cathedral sounds the same as one in a
cupboard, and a radio behind a wall sounds like it's in the room. Spatial Audio Extended fixes that without asking
you to set up reverb buses or zones by hand.

Swap your players for `SpatialAudioPlayer3D` and each one measures the room it's in, hears the walls between it and
the listener, and changes its reverb, filter and volume to match. Give surfaces an `AcousticMaterial` when you want
carpet to sound different from concrete.

It's free and open source under the MIT licence. If you find a better way to do something, open an
[issue](https://github.com/Danikakes/spatial_audio_player_3d/issues) or a pull request.

## Support it

The plugin is free. If it helped your game, you can add a tip when you download it on [itch.io](https://danikakes.itch.io/godot-spatial-audio-player-3d): pay
what you like, or nothing at all.

Made by Danikakes. More plugins at [danikakes.dev](https://danikakes.dev/).
