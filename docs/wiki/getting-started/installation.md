# Installation

## Requirements

- Godot 4.3 or newer.
- Any renderer: Forward+, Mobile or Compatibility.

## From itch.io

1. Download Spatial Audio Extended from [itch.io](https://danikakes.itch.io/godot-spatial-audio-player-3d). It's free, and you can add a tip if you like.
2. Unzip it and copy the `addons/spatial_audio_extended/` folder into your project's `addons/` folder.
3. Open **Project > Project Settings > Plugins** and enable **Spatial Audio Extended**.

## From the Godot Asset Library

1. In Godot, open the **AssetLib** tab at the top of the editor.
2. Search for **Spatial Audio Extended**, then click **Download** and **Install**.
3. Open **Project > Project Settings > Plugins** and enable **Spatial Audio Extended**.

## From GitHub

1. Download the repository from [GitHub](https://github.com/Danikakes/spatial_audio_player_3d) (**Code > Download ZIP**).
2. Copy the `addons/spatial_audio_extended/` folder into your project's `addons/` folder.
3. Open **Project > Project Settings > Plugins** and enable **Spatial Audio Extended**.

Your project should end up like this:

```
your_project/
└── addons/
    └── spatial_audio_extended/
        ├── plugin.cfg
        ├── plugin.gd
        ├── spatial_audio_player_3d.gd
        ├── spatial_reflection_navigation_agent_3d.gd
        ├── acoustic_body.gd
        ├── acoustic_material.gd
        ├── presets/materials/    (12 material presets)
        ├── images/               (editor icons)
        ├── debug/                (debug panel scenes)
        ├── editor/               (toolbar button scene)
        └── demo/                 (optional Sound Lab demo)
```

The `demo/` folder holds the Sound Lab demo, its scripts and its sounds. Delete it once you're done with it.

## Check it worked

After you enable the plugin:

- **SpatialAudioPlayer3D** and **SpatialReflectionNavigationAgent3D** appear in the **Create New Node** dialog.
- **AcousticBody** appears in the same dialog, under **Node**.
- **AcousticMaterial** appears when you create a new resource.
- Select a `StaticBody3D` or a CSG shape and an **AcousticBody** button shows up in the 3D editor toolbar.

!!! tip "Nodes not showing up?"
    Reload the project with **Project > Reload Current Project**. Godot sometimes needs this to pick up new
    class names.

!!! tip "Updating"
    Close Godot, replace the `addons/spatial_audio_extended/` folder, then open the project again.

Next: [Your first steps](first-steps.md).
