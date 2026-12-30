# FFX Recomp on iPad

**0.0.5** · [Community test guide](TESTING.md) · [0.1 roadmap](ROADMAP.md) · [License](../LICENSE)

This experimental iOS front end uses the upstream PS2 runtime and your own disc. It targets Apple silicon Macs for the build and arm64 iOS or iPadOS 17 and later for play. The main game, vector programs and disc effects are translated on the Mac before signing. The device runs that code without JIT permission. Metal still compiles graphics shaders.

The install helper targets iPad. The Xcode target also includes iPhone, which still needs hardware testing. The menus use [Apple’s Liquid Glass controls](https://developer.apple.com/videos/play/wwdc2025/284/) when built with the iOS 26 SDK or later and run on iOS or iPadOS 26 or later. Older systems use standard UIKit controls.

## If the app is already installed

1. Select an internal resolution, then tap **Play** to start normally. If Load Game is highlighted, move up to select New Game. **Load Quick Save** appears on the start screen when this disc has quick saves.
2. Use **Circle** to confirm on International or **Cross** on European releases. On an Xbox-style controller these are B and A. The two circles marked L and R are analog sticks. Drag outside a circle for a full push. Double-tap and hold to press L3 or R3.
3. Tap the top-center **Pause** button. **Quick Save** captures the session and resumes. **Quick Load** lists the 20 most recent quick saves for this disc, newest first. Tap a date, check the confirmation, then tap **Load** to rewind. A missing thumbnail does not prevent loading.
4. Save at in-game save points too. Quick Load leaves the memory card unchanged. To back up progress, close the app and copy the entire **Saves** folder from **Files → On My iPad → FFX Recomp**. Keep the memory card and quick saves together.
5. **Pause → Controls & Display** adjusts touch opacity and offers button haptics on supported devices. Touch controls hide when a gamepad connects. Use this page to show them alongside a gamepad or hide them while a hardware keyboard is connected. Disconnecting the last external input brings them back.

If a memory card is missing, 0.0.5 looks for the newest valid local backup before creating a blank card. If the existing card is damaged or changes while the game is running, keep the entire Saves folder and check the warning before continuing. Keep a separate backup outside the app.

### Keyboard shortcuts

Connect a hardware keyboard and open **Pause → Controls & Display → Keyboard Shortcuts** for a reference. Press Escape in the game to pause or on the main pause page to resume.

| Keys | Action |
| --- | --- |
| Arrows | Directional pad |
| W A S D, I J K L | Left stick, right stick |
| Z, X, C, V | Cross, Circle, Square, Triangle |
| Q, E, 1, 3 | L1, R1, L2, R2 |
| Return, Delete | Start, Select |

## Picture settings

The Metal surface follows the current window’s pixel dimensions at the display’s native scale. In Pause, **Scene** is the internal render size, **Image** is the fitted picture and **Display** is the whole drawable, including any black bars.

### Camera view

Choose a view on the start screen or in **Pause → Camera view**. Wider views show more scenery at the sides and make characters appear smaller. The setting stays on this device across quick loads and window changes.

To fill the bars on a 4:3 iPad, select **16:10** or **16:9**, turn on **Expand vertically (Beta)** and resume. This keeps the wide horizontal view and draws more of the 3D world above and below it. The HUD uses its original 4:3 layout. Switch expansion off to return to the letterboxed wide view, or choose **4:3** for the original camera. Expansion starts off and remembers your preference for both wide views.

| Camera view | What changes | Fitted image on a 2732 × 2048 display | Highest MetalFX scale for a 512 × 416 scene |
| --- | --- | --- | --- |
| 4:3 (default) | Original framing | 2730 × 2048 | 4× |
| 16:10 | About 11% more horizontal coverage | 2732 × 1707 | 4× |
| 16:9 | About 24% more horizontal coverage | 2732 × 1536 | 3× |
| 16:10 with expansion | Same sides as 16:10, 20% more height | 2730 × 2048 | 4× |
| 16:9 with expansion | Same sides as 16:9, 33% more height | 2730 × 2048 | 4× |

These estimates come from the upstream [camera settings](../games/SCES-50490/patches/widescreen.toggles) for a scene at the same distance. Scripted cameras can differ. The same internal image holds a wider view, so the GPU still shades the same number of scene pixels. Additional visible objects can add work.

Expansion needs a verified camera layout on the loaded disc. If the check fails the app keeps the standard wide view. Movies, painted backgrounds and menus keep their intended framing. Black bands drawn into a scene can remain. The expanded image always fits a 4:3 frame, so a differently shaped window can still have margins. Watch for objects popping in, missing scenery or misplaced markers at the new edges.

### Resolution and upscaling

**Auto** is the starting choice when higher resolutions are available. It starts at 3× on an iPad that can offer 5× and at 2× on other supported devices. It can lower detail during sustained slowdowns or heat. After a minute at normal speed and temperature it tries a higher setting again, at most once per level per session. Select a number to keep a fixed resolution. The app remembers the selection.

**Internal resolution** increases the number of samples used to draw 3D scenes. These examples use a 512 × 416 scene. Dimensions can change during play. Original textures and video retain their source detail.

| Setting | Scene size | When to use it |
| --- | --- | --- |
| 1× | 512 × 416 | Original resolution, lowest graphics memory use |
| 2× | 1024 × 832 | Clearer geometry with a moderate cost |
| 3× | 1536 × 1248 | A sharper image on faster iPads |
| 4× | 2048 × 1664 | Extra detail with a higher risk of slowdown |
| 5× | 2560 × 2080 | Maximum detail for comparisons, with 400 MiB of render buffers alone |

**Upscaler** controls how the scene fills the display. On an M2 iPad Pro, start with **2× and MetalFX Spatial** for steady pacing, or try **Auto and MetalFX Spatial** for more detail. You can change either setting in Pause and see the result when you resume.

| Upscaler | Picture |
| --- | --- |
| Crisp | Blends pixel borders while keeping interiors clear. This is the original default. |
| Nearest | Hard pixel edges. Smooth edges is always off. |
| Bilinear | Smooth transitions, with softer text and fine lines. |
| Bicubic | Catmull–Rom interpolation for fine detail without extra sharpening. |
| Bicubic + Sharpen | The former **Sharpen picture** mode. May add halos around bright edges. |
| MetalFX Spatial | Uses Apple’s spatial scaler on supported devices. Smooth edges stays on to prepare the input. |

**Smooth edges** softens stair steps on diagonals. Switching out of Nearest or MetalFX restores your preference. Updating from 0.0.2 keeps your previous look. If larger buffers cannot be allocated, the game keeps the current resolution or starts at a lower setting. An interrupted enhanced startup resets to 1× on the next launch.

[MetalFX Spatial](https://developer.apple.com/videos/play/wwdc2022/10103/) enlarges a completed picture. On a 2732 × 2048 iPad the 4:3 image occupies 2730 × 2048 pixels with a one-pixel margin on each side. A 2560 × 2080 scene at 5× is already taller than this area. If either dimension would need shrinking, or if the scaler cannot allocate its textures, the app uses Bilinear with smoothing and explains why in Pause. MetalFX resumes when the dimensions allow it. The choice is disabled on unsupported devices and the simulator.

**Text style** offers **Original**, **HD** and **HD Slim** on the start screen. Select an HD style before Play to load the [upstream letter and number sheets](../games/SCES-50490/assets/letters/letters.LICENSE.txt) at 2× or higher. Once loaded, you can switch styles in Pause. At 1× or for unsupported glyphs the game draws its original text. Map names keep their original artwork. Selecting Original before launch avoids the extra memory use.

Enable **Show performance** in **Controls & Display** to compare settings. The first line shows the current scale and scene size. The second shows game speed and Metal presentations per second. 100% is normal game speed. The renderer skips duplicate pictures, so 25 or 30 Hz can be normal even at 100%. The app redraws a paused picture when the window changes size or comes back to the foreground.

**Native text (Beta)** appears when **MetalFX Spatial** and an HD text style are selected. Turn it on at 2× to 4× to draw supported letters directly into the final picture after scaling. It starts off and needs extra memory. The game still draws the scene at the selected internal resolution. The regular picture stays in use for unsupported lettering, overlapping cursors or fades, movies, and frames where MetalFX cannot enlarge the input. A count under Text style tells you how many frames have used native lettering this session.

In **Pause → Controls & Display**, the performance panel freezes the last active sample, covering up to about ten seconds. Compare the same scene with one setting changed. Long frame gaps indicate uneven presentation even if game speed averages 100%. Audio gaps count missing samples at the app’s audio source. They cannot measure delay in headphones. **Review Test Details** lets you inspect the measurements before sharing them.

### Hardware renderer (Experimental)

On the start screen, choose a fixed **1× to 4×** scale and **Original** text. Turn on **Hardware renderer (Experimental)** before tapping **Play**. The switch requires extra free memory. Auto, 5× and HD text use the standard renderer.

Both paths use Metal. The experimental path sends suitable shapes to the GPU’s triangle rasterizer. The standard compute renderer handles the remaining effects. Changing resolution during play returns to standard rendering for the rest of that session. Relaunch to try the switch again. If you see missing effects, unusual edges or slowdowns, compare the same scene with the switch off. [See the measurements](TESTING.md#005-renderer-checks).

### Update a previous iPad build

Back up **Saves** first. Use the same source folder, work directory, team and bundle identifier. If you built the final 0.0.4 preview, use `python3 ios/build.py --app-only` followed by the two install commands below. If upgrading from 0.0.3 or an early 0.0.4 preview, run one full build with the same ISO to regenerate the battle effects and camera rules. From the repository root, run

```sh
python3 ios/build.py "/path/to/your-own-disc.iso"
python3 ios/install.py --check
python3 ios/install.py
```

For subsequent app-only updates, replace the first command with `python3 ios/build.py --app-only`. The build and install helpers check that the translation completed and that the tables still match. If either requests a full build, rerun the three commands above. Keep the app installed throughout an update. A different disc needs a separate work folder.

### Refresh a free Xcode install

[Apple Personal Team provisioning profiles](https://developer.apple.com/help/account/basics/about-your-developer-account/) last seven days. Connect the unlocked iPad to the same Mac. Close the game after saving and double-click **Install on iPad.command** in this folder, or run `python3 ios/install.py` from the repository root. The command uses the original local project, bundle identifier and team. It signs and installs in place. It prints the profile expiration date. Keep the app installed and use the same team and bundle identifier so iPadOS retains its files. Deleting the app deletes its local disc and saves.

If the app has expired, use the same procedure. Keep the project and its private build directory. If Xcode still uses a valid profile, check the expiration it prints before assuming you got a new week.

## Build a private copy

Install Xcode with its iOS SDK, CMake 3.24 or later and Python 3.10 or later. Select Xcode for the command-line tools and complete its first launch. Use an Apple silicon Mac with enough disk space for several gigabytes of build files and any missing Apple components. The current iPad build uses about 230 MiB plus the original disc and saves on the device.

Use the original European PS2 DVD image (SCES-50490 to SCES-50494) or the Japanese International release (SLPS-25088). The US release, remaster and compressed container formats are unsupported. International starts the new-game prompts in English. The in-game language choice and existing saves still apply. Japanese audio replacement, the desktop launcher, two-player mode and HD texture packs are outside this port.

Start with the [0.0.5 preview branch](https://github.com/Borealising/ffx-recomp-ios/tree/ios-0.0.5). Check that `ios/VERSION` reads `0.0.5`. Open Terminal in the folder containing `ios`, substitute the path to your own image and keep this folder in place for future signing.

```sh
python3 ios/build.py "/path/to/your-own-disc.iso"
```

The first build downloads the matching wgpu-native release from the official repository and checks its SHA-256 digest. Translation and compilation can take a while. Use `--jobs 2` on a memory-constrained Mac. The default private build directory is `~/Library/Developer/FFX-Recomp-iOS`. For another disc, choose a different directory with `--work` and pass it to both scripts. Keep work directories outside source control.

- `ios-app/FFXRecomp.xcodeproj` is the small signing project.
- `FFX-Recomp-unsigned.ipa` contains translated code. It needs a development signature. Keep it private.
- `disc.json` identifies the matching image by size and SHA-256. The app verifies the image on import.
- `bundle-id.txt` and `team.txt` keep the app identity stable on this Mac.

### Install with Xcode

1. Connect and unlock the iPad. Accept Trust on the Mac and iPad when prompted. Select the device in Device Hub. Enable **Settings → Privacy & Security → Developer Mode** on the iPad, restart and confirm.
2. Add your Apple Account in **Xcode → Settings → Apple Accounts**. If you have several teams, choose the desired team in the FFXRecomp app target under **Signing & Capabilities** or supply `--team` to the install script.
3. Run the following from the source root. The first command checks readiness. The second lets Xcode manage the profile and installs the built app.

```sh
python3 ios/install.py --check
python3 ios/install.py
```

4. If iPadOS blocks the first launch, trust your own development identity under **Settings → General → VPN & Device Management**.
5. In Finder, select the iPad and use **Files → FFX Recomp** to copy the matching ISO. Alternatively, open the app and select **Choose ISO in Files**. External files are copied into the app, so allow space for that copy. A failed import leaves the previous disc and memory card intact.

### Where your information stays

The app checks the disc locally. The install script asks Xcode to handle device registration and development signing with Apple. The build script downloads its graphics dependency from GitHub. No account password goes in a command or project file. The app has no reporting service.

Build logs can include your Mac username, Apple Account, team, bundle identifier and device details. Never upload the work folder, raw logs, compiled app, ISO, generated sources or saves. Use the [test guide](TESTING.md) to report results safely.
