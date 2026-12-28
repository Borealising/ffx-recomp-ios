# Testing FFX Recomp on iPad

[Build the 0.0.1 preview](README.md) using your own supported disc and signing identity. Start with a disposable save. If you already have progress, close the app and copy **Files → On My iPad → FFX Recomp → Saves** to a safe location first.

## A useful first session

1. Import the same image used for the build. Close and reopen the app. Check that Play appears again without a second import.
2. Choose New Game. Try the directional pad, stick, confirm and cancel. On International use Circle to confirm. On European editions use Cross.
3. Try walking, opening menus and finishing the opening battles. Note the last action that worked, any missing effects, stalls or loss of sound.
4. Pause, switch apps and return. If you have a controller, disconnect and reconnect it and check the touch controls.
5. At a save point, save normally and wait for the write to finish. Close the app, reopen it, load the save and continue. Test Quick Save and Quick Load separately. Quick Load rewinds the session.

Partial results are useful. If a step fails, stop there and describe how to reproduce it. The preview renders at 1×. Timing and image comparisons at 2× belong to the [0.1 milestone](ROADMAP.md).

## Share a short text report

[Open the iPad test form](https://github.com/Borealising/ffx-recomp-ios/issues/new?template=ios-test.yml). Include the release, general device type, OS version, disc edition, controls, steps and result. State whether you used hardware or the simulator. Check for an [existing issue](https://github.com/Borealising/ffx-recomp-ios/issues) first.

Keep account details, device names and identifiers, local paths, signing information, screenshots, recordings, raw logs, game files, generated code, apps and saves private. If a build fails, type the short error message after removing any identifying information. GitHub issues are public.

## Optional checks on an Apple silicon Mac

Run from the repository root. The first command checks the build and install helpers. The second also runs native input, audio, memory card and dispatch tests. Neither needs a disc or an Apple account.

```sh
python3 -m unittest discover -s ios/tests
ios/tests/check.sh
```

To verify the precompiled effect entry points for your own image, first build the Mac test target. Use the same image and work folder for both steps.

```sh
python3 ios/build.py --target mac "/path/to/your-own-disc.iso"
ios/tests/check.sh "/path/to/your-own-disc.iso"
```

For a custom build directory, set `FFX_WORK` when running the check script to match the build's `--work` argument. All generated files should stay outside the checkout.
