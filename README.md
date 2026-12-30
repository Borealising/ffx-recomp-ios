# FFX Recomp for iPad

**0.0.5 · Development preview** · [Build and install](ios/README.md) · [Test guide](ios/TESTING.md) · [Report a result](https://github.com/Borealising/ffx-recomp-ios/issues/new?template=ios-test.yml) · [Roadmap](ios/ROADMAP.md)

Build a private copy on an Apple silicon Mac with Xcode, an Apple Account and your own European or Japanese International PS2 ISO. Play on iPadOS 17 or later with touch controls, a gamepad or a keyboard. The main story and physical iPhones still need testing.

**Start with Auto** for internal resolution. The picture menu also offers fixed scales, six upscalers including MetalFX Spatial, HD text and wider camera views.

## What to try in 0.0.5

- Compare the standard renderer with **Hardware renderer (Experimental)**. Choose a fixed 1× to 4× resolution and **Original** text before tapping **Play**. The switch lasts one session. Speed and blending vary by scene.
- Try 3× and 4× in the opening battle. This build speeds up zoom effects and fine detail. **4× still falls below full speed** on the M2 iPad Pro.
- Test quick saves, cold launches and card recovery with disposable progress. [Back up Saves before updating](ios/README.md#update-a-previous-ipad-build). Keep the app installed.

This GitHub fork is source only. The [upstream license](LICENSE) permits personal, noncommercial builds. Sharing a modified build requires written permission. Keep disc images, translated code, apps and saves private. Final Fantasy X belongs to Square Enix. This project is unaffiliated with Square Enix and Sony.

## Credits

- [Squall1904’s FFX Recomp](https://github.com/Squall1904/ffx-recomp/tree/f51f1276ef30a46b243b06ae59a7433a48999aab), including the [input timing fix](https://github.com/Squall1904/ffx-recomp/commit/248e4feac46218e59939d82d1c10a260c11ec2f3). Thanks to VCKing, TigaxPT and Dragonfury3000.
- Samir Nuri and exoteric33’s [ps2-native-recomp](https://github.com/exoteric33/ps2-native-recomp/tree/492a971523735cd3b32094dafdc0ffa4c874458d), [Piktrip’s renderer work](THIRD-PARTY-NOTICES.md#hardware-renderer), [wgpu-native](https://github.com/gfx-rs/wgpu-native), [Apple MetalFX](https://developer.apple.com/documentation/metalfx) and the [font and library authors](THIRD-PARTY-NOTICES.md).
- References for checks, research and controls include [FFX decompilation](https://github.com/khasinski/final-fantasy-x-decomp/blob/feb2b4989b9ccd04b8f8478f1a3b35affce04255/docs/TARGETS.md#battle-effect-overlays), [OpenFayth](https://github.com/mugigi/OpenFayth), [Project Spira](https://github.com/Darmasus/Project-Spira), [FFX International PC+](https://github.com/omenhachi/ffx-international-pc-plus), [ffx-rust](https://github.com/finalpantasy/ffx-rust), [FFX PSP port](https://github.com/coolsimon282-maker/ffx-psp-port), [PCSX2](https://github.com/PCSX2/pcsx2) and [Peanuts Native](https://github.com/igawa6/peanuts-native).
