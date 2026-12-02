# Tunki Cross

A voxel-art endless arcade hopper built in Swift using **SceneKit**, low-poly **USDZ** meshes with solid-color materials (zero external image textures), procedural infinite terrain generation, and cross-platform input support (touch gestures, keyboard, and game controllers).

## Features
- **Textureless Voxel Aesthetic**: Solid-color PBR materials with procedural voxel fallbacks out of the box. Drop Meshy AI `.usdz` exports (`tunki_male.usdz`, `combi_bus.usdz`, `mototaxi_blue.usdz`, `condor.usdz`, `log_2.usdz`, `log_3.usdz`, `cloud_tree.usdz`, `boulder.usdz`, `inti_coin.usdz`) into `Resources/Models/` to override automatically.
- **Procedural Infinite Biomes**: Cycles between Cloud Forest, Andean Highway & River Valley, and Inca Terraces with guaranteed solvability rules.
- **Unified Input Support**: Tap/Swipe touch & trackpad gestures, `WASD` / Arrow keys, and `GCController` gamepads (D-Pad, analog stick with Schmitt trigger, and face buttons).
- **Andean Condor Hazard**: Idling too long (`> 7.0s`) or backtracking too far behind max progress summons a voxel Andean Condor that swoops down and snatches the Tunki.

## Building for a device
Swift Playgrounds app packages have no Game Center capability, so pass the entitlements file to the
build or Game Center will not sign in:

```sh
xcodebuild -scheme TunkiCross -destination "generic/platform=iOS" -allowProvisioningUpdates \
  CODE_SIGN_ENTITLEMENTS="$PWD/TunkiCross.entitlements" build
```
