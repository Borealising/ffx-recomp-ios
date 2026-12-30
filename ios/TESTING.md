# Testing FFX Recomp on iPad

[Build the 0.0.5 preview](README.md) with your own supported disc and signing identity. Start with disposable progress. Before any update, close the app and copy the entire **Files → On My iPad → FFX Recomp → Saves** folder somewhere safe. Restore it only while the app is fully closed. Keep the same team, work directory and bundle identifier for an in-place update. See the [upgrade instructions](README.md#update-a-previous-ipad-build) for when to rebuild with your original disc.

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

## 0.0.5 renderer checks

1. Use the same scene and fixed scale twice with **Original** text and the same upscaler. Start once with **Hardware renderer (Experimental)** off and once with it on. Relaunch between trials.
2. Compare character edges, the sky behind hair, bright effects, menus, audio and motion during the opening battle. Check game speed and presentation rate separately. A full-speed International battle normally shows about 30 new pictures per second.
3. While the experimental path is active, change resolution in Pause. Confirm the game continues with the standard renderer. Try a quick save, a cold launch and a load. Keep tests on disposable progress.
4. Report first-run stalls separately from steady play. Stop if the device gets hot. [Track remaining checks for 0.0.6](https://github.com/Borealising/ffx-recomp-ios/issues/9).

### M2 iPad Pro measurements

These are short 0.0.5 development samples from the same isolated International battle checkpoint and controls. Each run used 4:3, 4× (2048 × 1664), Original text and MetalFX Spatial (2730 × 2048 viewport). The windows cover about 24.4 seconds of game time. All three windows reported nominal thermal state.

| Path | Elapsed | Game speed | New pictures/s | Audio gaps |
| --- | ---: | ---: | ---: | ---: |
| Early standard baseline | 40.0 s | 60.8% | 18.2 | 45 ms |
| Optimized standard | 32.0 s | 76.1% | 22.8 | 470 ms |
| Experimental hardware | 34.0 s | 71.7% | 21.5 | 70 ms |

The hardware path drew 84.4% of submitted shapes. The remaining work used compute. The longer standard run reached serious thermal pressure after this window and was stopped. These samples include first-use stalls. They do not establish sustained performance. The later Metal blend correction and 3× optimizations were checked on the Mac and still need device confirmation.

On the iPad, two diagnostic quick saves loaded across a 2× → 1× → 2× switch. One loaded again after a cold launch. A full New Game to Besaid save-point check remains open.

## Focused 0.0.4 checks

Try **Camera view** at **4:3**, **16:10** and **16:9** from the same checkpoint. Look for new detail at the sides in a 3D location. Check turn order, targeting markers, menu alignment, movies and map transitions. Change views while paused and load a quick save made in another view. The camera choice should persist. Include both the selected ratio and the **Image** dimensions from Pause when reporting a problem.

For each wide view, switch **Expand vertically (Beta)** on and off in the same stationary 3D scene. With it on, the left and right landmarks should stay visible and new scenery should appear above and below. Check round shapes for distortion, especially near the edges. The full-height image should preserve the positions of the 4:3 HUD elements. Check target markers against moving characters too. Note if any bars remain in 3D, during a movie or on a painted background.

1. Select **2×**, **MetalFX Spatial** and **HD Slim** before Play. Turn on **Native text (Beta)**. Try the International New Game prompts or a text-heavy menu. Pause to check the session count under **Text style**. Some screens keep their original rendering.
2. Compare the same words with the switch off and on. Look for doubled shadows, missing letters, letters in front of a cursor, or text left behind after a fade. Load a test save, change scales, and switch the upscaler to Bilinear and back. Check both the playing picture and the paused background.
3. In the first battles, try attacks, spells and end-of-battle transitions. If an effect fails, record the action, the target, whether control returned and whether it also happens at 1× with Original text.
4. Compare **Pause → Controls & Display** readings for the same scene. Let the game run for at least 12 seconds after a settings change. The frame-gap figure measures the renderer's timing. The screen may refresh more often. MetalFX GPU time measures the final scaling and presentation steps. The wait includes time waiting for a reused frame slot. Audio gaps measure missing source samples, so also describe what you heard.

## 0.0.4 camera checks on an M2 iPad Pro

These are short development runs on the International edition. Each used the same isolated checkpoint and input in the first battle, with **2×**, **MetalFX Spatial**, **HD Slim** and **Native text**. The original and standard wide runs were recorded before adding the separate vertical control. Each measurement covered 66 seconds after warmup. Game speed compares console time to elapsed wall time.

| Camera | Image on a 2732 × 2048 display | Game speed | Presentations per second | Peak app memory |
| --- | ---: | ---: | ---: | ---: |
| 4:3 | 2730 × 2048 | 99.97% | 29.98 | 626 MiB |
| 16:10 | 2732 × 1707 | 99.87% | 29.97 | 617 MiB |
| 16:9 | 2732 × 1536 | 99.99% | 30.00 | 616 MiB |
| 16:10 with expansion | 2730 × 2048 | 99.94% | 29.98 | 625 MiB |
| 16:9 with expansion | 2730 × 2048 | 99.94% | 29.98 | 622 MiB |

All five runs cleared the encounter at the same console frame. None recorded MetalFX failures or missing source audio. Each used native letters on 1,168 frames. The expanded runs kept the same wide horizontal lens and drew additional scenery above and below. A separate device check sampled those outer areas before drawing native text. The scene can still go dark during transitions. On Mac, a movie checkpoint kept its original 4:3 projection in all five modes.

These results cover one encounter. They leave sustained thermal performance, later scenes, other devices and other editions open for testing.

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

The native suite also checks sprite selection, clipping and overlap, Metal compositing and the performance history. The offscreen MetalFX test checks that a one-pixel stroke stays one display pixel wide at 2×, 3× and 4×, and that reused textures do not retain old lettering.

To check the loaded camera layout and the precompiled effect entry points, build the Mac test target and run the native suite with the same image.

```sh
python3 ios/build.py --target mac "/path/to/your-own-disc.iso"
ios/tests/check.sh "/path/to/your-own-disc.iso"
```

The camera check reads the loaded disc program once. It also tests that changing any one of the 12 inspected instructions would disable expansion. A layout mismatch leaves the original and standard wide views available. The test never modifies the disc.

The disc check reads the battle effect index independently of the translation scanner and verifies the [initial callback table](https://github.com/khasinski/final-fantasy-x-decomp/blob/feb2b4989b9ccd04b8f8478f1a3b35affce04255/docs/OVERLAY_ARCHITECTURE.md#one-host-two-frame-phases) against exact compiled entry points. The [published inventory](https://github.com/khasinski/final-fantasy-x-decomp/blob/feb2b4989b9ccd04b8f8478f1a3b35affce04255/docs/TARGETS.md#battle-effect-overlays) provides reference counts for International and European English. The other four supported European editions are checked against their own index. On International, 581 populated entries yield 560 distinct images. The rebuilt tables served all 7,609 nonempty callback references and 80,772 candidate function starts. Gameplay testing is still needed for callbacks that change during play and for visual correctness.

A developer diagnostic launch with `FFX_TEST=1` runs from a separate card and quick-save folder in Caches, with the mixer silenced. This folder is disposable. A normal launch from the Home Screen uses the player’s files.

- `FFX_TEST_HW=1` opts into hardware drawing for fixed 1× to 4× with Original text and sufficient memory. Verify `hwActive` in the report.
- `FFX_TEST_FROM_FRAME=<number>` requests a unique diagnostic quick save ending in that frame number. A missing or ambiguous selection stops the test before launch.
- `FFX_TEST_SCALE=0` selects Auto. Values 1 to 5 select a fixed scale if offered on the device.
- `FFX_TEST_ASPECT=0` uses 4:3. Use 1 for 16:10 or 2 for 16:9. The log separates the selection from the fitted image dimensions. Compare one camera setting per run.
- `FFX_TEST_EXPAND=1` requests a 4:3 frame with more vertical scenery in either wide view. Omit it for letterboxing. Check `lensVerified` and `expandedSamples` in the summary. A verified disc can include scenes with no adjustable 3D camera.
- `FFX_TEST_UPSCALER=5` selects MetalFX Spatial on supported hardware. Values 0 to 4 select Crisp, Nearest, Bilinear, Bicubic and Bicubic + Sharpen in that order.
- `FFX_TEST_TEXT=2` selects HD Slim. Use 1 for HD or 0 for Original.
- `FFX_TEST_NATIVE_TEXT=1` requests native lettering over MetalFX. Omit the variable to disable it. The diagnostic `textFrames` and `glyphs` counters advance only after successful presentation.
- `FFX_TEST_SWITCH=1` changes resolution twice. `FFX_TEST_QUICK=1` creates and restores two test snapshots.

To compare two runs, keep the same scene, input and time span. Capture one uninterrupted diagnostic launch per local log. Run the summary tool separately for each log.

```sh
python3 ios/tests/performance_report.py --skip 4 --seconds 30 < "/path/to/private-run.log"
```

This skips the first four seconds after the first active-play reading. The report ends at the first complete sample that spans at least 30 seconds. It includes numeric measurements and thermal categories. MetalFX and audio costs appear as `null` when no frames or audio requests were recorded. A fallback to the normal picture for overlapping letters is expected and does not count as a preparation failure. Keep the log private and review the summary before sharing.


To compare two private diagnostic logs from the same scene, checkpoint and input, use the same fixed scale and picture settings. The report matches elapsed game time, rejects incompatible windows and omits filenames. Review the numeric result before sharing. Keep both raw logs private.

```sh
python3 ios/tests/performance_report.py --skip 0 --seconds 32 --compare trial.log < baseline.log
```
