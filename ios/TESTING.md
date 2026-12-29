# Testing FFX Recomp on iPad

[Build the 0.0.3 preview](README.md) with your own supported disc and signing identity. Start with disposable progress. Before any update, close the app and copy the entire **Files → On My iPad → FFX Recomp → Saves** folder somewhere safe. Restore it only while the app is fully closed. Keep the same team, work directory and bundle identifier for an in-place update.

## First session

1. Import the same image used for the build. Close and reopen the app. Check that **Play** appears without a second import.
2. Leave **Internal resolution** on **Auto** if available. Choose New Game. Try the directional pad, both sticks, confirm and cancel. International uses Circle to confirm. European editions use Cross.
3. Walk around, talk to a character, open menus and try the opening battles. Note the last successful action and any missing effects, stalls or loss of sound.
4. Tap the top-center **Pause** button and try **Quick Save**. Wait for the save confirmation. Advance a little, save again, then use **Quick Load**. Check the order, thumbnail and date. Select the older entry and cancel. Select it again, confirm and check where you resume.
5. Close the app after the write finishes. Choose **Load Quick Save** on the launch screen and try the same entry. Quick Load rewinds gameplay and leaves the memory card alone.
6. At an in-game save point, save normally. Wait for **Memory card saved**, close and reopen the app, choose **Play** and use the game’s Load Game command. Test a return to the same save after an in-place update.

If the app warns that the card or its backup could not be written, preserve your existing files. A quick save may have succeeded without its companion card copy. Check free space and wait for a successful write before closing. A warning that the card changed in Files means an external replacement was detected. Use Quick Save to keep the current session.

## Picture and controls

- Use **Pause → Controls & Display → Show performance**. Compare the same 3D scene at 1×, 2× and Auto. Try higher fixed settings if available. Check thin lines, diagonal edges, faces, text, menus and movie framing, then change back to 1×. Check that your selected mode survives a restart.
- Try all six **Upscaler** choices from the start screen and from Pause. Confirm the checkmark and label agree. Turn on **Smooth edges**, select Nearest, then return to Bilinear. The previous switch setting should return. Try the reverse starting with smoothing off and selecting MetalFX.
- At 2×, try **MetalFX Spatial** on a supported device. Resize the window until the scene is larger than the picture area. Check the Bilinear fallback in Pause and Test Details. Restore the original window and check that MetalFX resumes.
- Compare **Original**, **HD** and **HD Slim** under **Text style**. Enable HD before Play. Check menus, numbers and shadows while switching between 1×, 2× and 3×. Unsupported text and the entire picture at 1× should keep the original glyphs.
- Watch the performance display. The scene resolution can change during a movie. The display size follows the window. 100% means normal game speed. The Hz reading counts Metal presentations. Repeated pictures can be skipped.
- Rotate the iPad while playing and while paused. Resize the window. Try larger text, Reduce Motion and Reduce Transparency. Check the resolution selector, both save menus and the Resume button. iPadOS 26 and later use UIKit Liquid Glass when built with the corresponding SDK. Earlier releases use the compatible UIKit styles.
- Change touch opacity, then connect and disconnect a gamepad or [hardware keyboard](README.md#keyboard-shortcuts). Check that a disconnected input releases its buttons. Try switching apps with a stick held. The game must stop while inactive and stay paused if you left the menu open.
- Check headphones, speaker changes and interruptions at a comfortable volume. Note skips, speed changes and whether voices stay in sync. For a [0.1 performance test](ROADMAP.md), spend 30 minutes at each of 1× and 2× in comparable scenes. Record start and end performance, heat, battery changes and any deterioration.

## 0.0.3 measurements on an M2 iPad Pro

These short runs replayed the same part of the International opening from an isolated checkpoint. MetalFX Spatial presented a 4:3 image on a 2732 × 2048 surface. Game speed is elapsed console time divided by elapsed wall time. The mixer was muted. The last column measures the app’s sampled memory footprint.

| Internal resolution | Sample length | Game speed | Peak memory |
| --- | ---: | ---: | ---: |
| 2× | 40 s | 100.0% | 640 MiB |
| 3× | 40 s | 99.9% | 853 MiB |
| 4× | 50 s | 79.1% | 986 MiB |
| Auto, stayed at 3× | 142 s | 99.9% | 826 MiB |

A second fixed 3× run slowed to 72% over the first 32 seconds. Try 2× if timing varies. Auto can step down during sustained slowdowns. HD lettering was enabled for the 2×, 3× and Auto tests. At 5× the scene was too tall for MetalFX and the menu reported the Bilinear fallback. Longer play, battles and audible sync still need separate checks.

## Share a short text report

Check [existing reports](https://github.com/Borealising/ffx-recomp-ios/issues) first. **Pause → Controls & Display → Review Test Details** previews the exact text. **Copy** puts it on this device’s clipboard for ten minutes. Nothing is sent automatically. Add your disc edition, general hardware family, orientation, steps and result in the [iPad test form](https://github.com/Borealising/ffx-recomp-ios/issues/new?template=ios-test.yml). Partial results help too.

GitHub issues are public. Keep account details, device names and identifiers, local paths, signing information, screenshots, recordings, raw logs, game files, generated code, apps and saves private. If a build fails, type the short error after removing identifying information.

## Optional checks on an Apple silicon Mac

Run from the repository root. Set `FFX_WORK` to match a custom build’s `--work` directory. Keep generated files outside the checkout.

```sh
python3 -m unittest discover -s ios/tests
ios/tests/check.sh
python3 ios/tests/metal.py
python3 ios/tests/metal.py --extended
```

The first command checks the build and install helpers. The second adds synthetic input, render policy, audio timing, memory card, quick save and dispatch tests. The Metal suite uses synthetic geometry and the Mac graphics backend. It compares the iOS and desktop presentation shaders pixel by pixel for all nine built-in filter and smoothing combinations. It also checks the two disc-specific letter manifests, a missing sheet and a real offscreen MetalFX pass with synthetic colors, resize, fallback, paused redraw and stale frame checks. The extended run tests scales through 5×, including edge coverage, live changes, allocation limits, readback failures and shader recovery. It requires enough free unified memory. None of these checks require a game disc or an Apple account.

To verify the precompiled effect entry points, build the Mac test target and run the native suite with the same image.

```sh
python3 ios/build.py --target mac "/path/to/your-own-disc.iso"
ios/tests/check.sh "/path/to/your-own-disc.iso"
```

A developer diagnostic launch with `FFX_TEST=1` runs from a separate card and quick-save folder in Caches, with the mixer silenced. This folder is disposable. A normal launch from the Home Screen uses the player’s files.

- `FFX_TEST_SCALE=0` selects Auto. Values 1 to 5 select a fixed scale if offered on the device.
- `FFX_TEST_UPSCALER=5` selects MetalFX Spatial on supported hardware. Values 0 to 4 select Crisp, Nearest, Bilinear, Bicubic and Bicubic + Sharpen in that order.
- `FFX_TEST_TEXT=2` selects HD Slim. Use 1 for HD or 0 for Original.
- `FFX_TEST_SWITCH=1` changes resolution twice. `FFX_TEST_QUICK=1` creates and restores two test snapshots.
