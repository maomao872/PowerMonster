# PowerMonster for macOS

The macOS app lives in `macOS/PowerMonster/`. Its CPU and GPU engines, C/NEON
kernel, Metal shader, and configuration types come from `Shared/StressCore/`.
See the [repository overview](../README.md) for the complete layout.

## Requirements and launch

- Apple silicon Mac running macOS 15 or later
- Xcode 26 with the Metal Toolchain component

Open the root `PowerMonster.xcodeproj`, select the **PowerMonster-macOS** scheme
and **My Mac**, then Run. The scheme uses Release optimization.

Run this command from the repository root:

```sh
xcodebuild -project PowerMonster.xcodeproj -scheme PowerMonster-macOS \
  -configuration Release -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath build/macOS build
```

## Workload and duration

CPU mode runs one worker per active processor with optimized vector arithmetic.
GPU mode keeps up to three Metal compute command buffers in flight; desktop
dispatches use 1,048,576 threads and 128 iterations per thread. Combined mode
runs both engines, subject to macOS scheduling and thermal limits.

The UI accepts positive fractional durations in **minutes or hours**, up to
100 years. Seconds are supported internally for automated tests but are not
offered by the macOS unit picker.

## Engine self-test

After the build above, run:

```sh
build/macOS/Build/Products/Release/PowerMonster.app/Contents/MacOS/PowerMonster --self-test
```

The test runs two combined CPU/GPU cycles, checks stop/restart behavior,
validates a fractional duration and captured deadline, and rejects invalid
durations. It prints `POWERMONSTER_SELF_TEST_PASS` or `FAIL` and quits.

## Lifecycle

Runs start explicitly, stop at their deadline, and stop on critical thermal
pressure or Metal errors. Closing the app window or terminating the app also
stops the engines. macOS retains control over clocks, power, and thermal
protection. Serious thermal pressure is displayed while the OS throttles.
