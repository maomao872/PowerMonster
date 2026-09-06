# PowerMonster

PowerMonster is a personal macOS utility that applies a sustained, user-started load to the CPU, GPU, or both. It uses an optimized CPU kernel and Metal compute work while keeping the UI and Stop control responsive.

The duration limit accepts a custom positive value in seconds, minutes, or hours, including fractional values. The practical ceiling is 100 years.

## Requirements

- Apple silicon Mac
- macOS 15 or later
- Xcode 26 with the Metal Toolchain component

## Run locally

1. Open `PowerMonster.xcodeproj` in Xcode.
2. Select the `PowerMonster` scheme and **My Mac**.
3. Run. The shared scheme uses the Release configuration so the stress kernels are optimized.

The command-line equivalent is:

```sh
xcodebuild -project PowerMonster.xcodeproj -scheme PowerMonster -configuration Release build
```

For an automated engine check, launch the built app executable with `--self-test`.
It runs the combined workload twice, verifies that both engine counters advance
across a stop/restart cycle, then verifies automatic completion with a fractional
custom duration. It prints a `POWERMONSTER_SELF_TEST_PASS` or `FAIL` marker and
quits.

## Safety behavior

- Runs only after an explicit Start action.
- Every run has a fixed duration.
- Stop remains available while the workers run off the main thread.
- A monotonic background monitor enforces the deadline even while the UI is busy.
- A critical macOS thermal state or Metal command-buffer error stops both engines automatically.
- Closing the app stops all work.

This utility intentionally creates heat, fan noise, throttling, and reduced responsiveness. Save important work before running it. It does not alter fan controls, clocks, voltage, or macOS thermal protection.
