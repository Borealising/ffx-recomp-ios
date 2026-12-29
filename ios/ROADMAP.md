# FFX Recomp on iPad · Road to 0.1

The two goals for **0.1** are a verified main-story playthrough on iPad and a clearer image with selectable 2× rendering. The [project board](https://github.com/Borealising/ffx-recomp-ios/projects) tracks the builds. The [0.1 milestone](https://github.com/Borealising/ffx-recomp-ios/milestone/1) tracks the six release checks.

## Build goals

Each row gives testers a result they can check. Future builds are targets. A reproducible progression or save issue takes priority over the order below.

| Build | Focus | What to verify |
| --- | --- | --- |
| [0.0.1](https://github.com/Borealising/ffx-recomp-ios/releases/tag/0.0.1) | First public preview | Build from a supported disc and reach the game on a physical iPad with picture, sound and input. |
| 0.0.2 | Local test build | Change internal resolution, pause, quick save and resume using the iPad menus. These changes shipped with 0.0.3. |
| [0.0.3](https://github.com/Borealising/ffx-recomp-ios/releases/tag/0.0.3) | Picture controls | Switch upscalers and text styles, test MetalFX Spatial and recover when the scene exceeds the available display area. |
| **0.0.4** | Camera and battles | Clear the opening encounter in the original, wide and vertically expanded views. Check targeting, effects, native letters and movie framing. [Compare test results](TESTING.md#004-camera-checks-on-an-m2-ipad-pro). |
| **0.0.5** | Save and resume | Reach Besaid from New Game. Use a save point, resume after a cold launch and continue to the next area. Verify quick saves, interruptions and an in-place update with a backup. |
| **0.0.6** | Controls through Luca | Complete the required Blitzball sequence. Check touch and gamepad controls, reconnection, keyboard shortcuts and camera changes in resized windows. |
| **0.0.7** | Sustained speed and sound | Run comparable 30-minute sessions at 1× and 2×. Compare frame gaps, audio sync, heat and memory. Retest Auto and MetalFX fallback under load. |
| **0.0.8** | Main-story completion | Continue the same playthrough through the ending. Check the Sphere Grid, equipment, required minigames and cutscenes. Reproduce blockers from local saves and retest fixes. |
| **0.0.9** | Release candidate | Build from a clean checkout, test fresh installs and upgrades, replay the fixes and publish a device and edition compatibility table with untested cases marked. |
| **0.1** | Playable on iPad | Verify the main story on at least one supported disc and physical iPad, offer reliable 1× and 2× rendering, and pass the six checks below. |

## Release checks

| Goal | What needs to pass |
| --- | --- |
| [Story progression](https://github.com/Borealising/ffx-recomp-ios/issues/1) | Complete the main story on a physical iPad with at least one supported edition, starting from New Game. Verify battles, menus, transitions and required minigames. |
| [Clearer rendering](https://github.com/Borealising/ffx-recomp-ios/issues/2) | Offer 1× and 2× internal resolution. Remember the setting, preserve menus and movie framing, and make returning to 1× easy. |
| [Save safety](https://github.com/Borealising/ffx-recomp-ios/issues/3) | Restore progress after a cold launch, an interruption and an in-place update. Verify the memory card and quick saves separately on hardware. |
| [Controls](https://github.com/Borealising/ffx-recomp-ios/issues/4) | Complete the same tasks with touch and a gamepad. Recover from disconnections, rotation and app switching without stuck buttons. |
| [Performance and sound](https://github.com/Borealising/ffx-recomp-ios/issues/5) | Test each scale for 30 minutes on hardware. Record frame pacing, audio sync, memory and heat over time. |
| [Installation and compatibility](https://github.com/Borealising/ffx-recomp-ios/issues/6) | Verify the instructions from a clean checkout. List tested device classes, disc editions and how far each progressed. |

See the [community test guide](TESTING.md) to help. A successful launch or simulator test only covers the step that was tested.
