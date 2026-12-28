# FFX Recomp on iPad

**0.0.1** · [Community test guide](TESTING.md) · [0.1 roadmap](ROADMAP.md) · [License](../LICENSE)

This experimental iOS front end uses the upstream PS2 runtime and your own disc. It targets Apple silicon Macs for the build and arm64 iOS or iPadOS 17 and later for play. The main game, vector programs and disc effects are translated on the Mac before signing. The device uses Metal through wgpu-native and needs no on-device compiler or JIT permission.

The install helper targets iPad. The Xcode target also includes iPhone, which still needs hardware testing. This preview uses native 1× rendering.

## If the app is already installed

1. Open **FFX Recomp** and tap **Play**. When starting a new game, move up from Load Game if that option is highlighted.
2. Use **Circle** to confirm on International or **Cross** on European releases. On an Xbox-style controller these are B and A respectively. Touch controls hide when an extended gamepad is detected. Tap Pause to show the touch controls alongside a controller.
3. The two circles marked L and R are analog sticks. Drag past their edges for a full push. Double-tap and hold to press L3 or R3. The arrows are the directional pad. The top-center Pause button opens Quick Save, Quick Load and Resume.
4. Save at in-game save points as well. Quick Load rewinds the running game. The memory card stays separate. To back up progress, close the app and copy the **Saves** folder in **Files → On My iPad → FFX Recomp**. Keep the memory card and quick saves together.

### Refresh a free Xcode install

[Apple Personal Team provisioning profiles](https://developer.apple.com/help/account/basics/about-your-developer-account/) last seven days. Connect the unlocked iPad to the same Mac. Close the game after saving and double-click **Install on iPad.command** in this folder, or run `python3 ios/install.py` from the repository root. The command uses the original local project, bundle identifier and team. It signs and installs in place. It prints the profile expiration date. Keep the app installed and use the same team and bundle identifier so iPadOS retains its files. Deleting the app deletes its local disc and saves.

If the app has expired, use the same procedure. Keep the project and its private build directory. If Xcode still uses a valid profile, check the expiration it prints before assuming you got a new week.

## Build a private copy

Install Xcode with its iOS SDK, CMake 3.24 or later and Python 3.10 or later. Select Xcode for the command-line tools and complete its first launch. Use an Apple silicon Mac with enough disk space for several gigabytes of build files and any missing Apple components. The current iPad build uses about 230 MiB plus the original disc and saves on the device.

Use the original European PS2 DVD image (SCES-50490 to SCES-50494) or the Japanese International release (SLPS-25088). The US release, remaster and compressed container formats are unsupported. The International profile starts the first questions in English. Japanese audio replacement, the desktop launcher, two-player mode and HD texture packs are outside this port.

To check out the preview, run these commands in Terminal. Keep this folder in place for future signing.

```sh
git clone --branch 0.0.1 --single-branch https://github.com/Borealising/ffx-recomp-ios.git
cd ffx-recomp-ios
```

If you downloaded the source archive instead, extract it and open Terminal in the folder that contains `ios`. Replace the example path with your own image and run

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

Use `python3 ios/build.py --app-only` after editing only the Apple front end. Re-run the full build after runtime or translator changes. Use the same original ISO and work directory.

### Where your information stays

The app checks the disc locally. The install script asks Xcode to handle device registration and development signing with Apple. The build script downloads its graphics dependency from GitHub. No account password goes in a command or project file. The app has no reporting service.

Build logs can include your Mac username, Apple Account, team, bundle identifier and device details. Never upload the work folder, raw logs, compiled app, ISO, generated sources or saves. Use the [test guide](TESTING.md) to report results safely.
