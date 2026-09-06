# PowerMonster for macOS

The macOS controller, app entry point, and assets live in `macOS/PowerMonster/`.
Its CPU and GPU engines, C/NEON kernel, Metal shader, and configuration types
come from `Shared/StressCore/`. The interface is shared with iOS in
[Shared/UI/ContentView.swift](../Shared/UI/ContentView.swift).
There is no longer a separate macOS `ContentView.swift`.
See the [repository overview](../README.md) for the complete layout.

## Requirements and launch

- Apple silicon Mac running macOS 15 or later
- Xcode 26 with the Metal Toolchain component

Open the root `PowerMonster.xcodeproj`, select the **PowerMonster-macOS** scheme
and **My Mac**, then Run. The scheme uses Release optimization.

The macOS app target is still **PowerMonster**; it has not been deleted or
renamed. **PowerMonster-macOS** is its scheme, not a third target. Only the old
redundant **PowerMonster** scheme and the duplicate platform screen were removed.
The app still builds as `PowerMonster.app` from the single root Xcode project.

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

The UI offers the same **30 sec, 1 min, 5 min, and 15 min** quick selectors as
iOS. Custom duration accepts positive fractional values in **seconds, minutes,
or hours**, up to 100 years. Configuration is locked during a run.

The shared screen shows CPU/GPU completed-work rates, separate thermal and
power cards, and elapsed/remaining time. The content scrolls while Start/Stop
stays visible. Resize the window as needed; Return starts and Command-period stops.
Rates are completed CPU chunks/s and GPU command buffers/s, not utilization
percentages. The same screen supplies iOS controls and layout, while native
colors, Mac safety text, keyboard shortcuts, and lifecycle handling are retained.

## Engine self-test

After the build above, run:

```sh
build/macOS/Build/Products/Release/PowerMonster.app/Contents/MacOS/PowerMonster --self-test
```

The test runs two combined CPU/GPU cycles, checks stop/restart behavior,
validates a fractional duration and captured deadline, and rejects invalid
durations. It prints `POWERMONSTER_SELF_TEST_PASS` or `FAIL` and quits.
It is dormant during normal launch. When editing the shared screen or engines,
also run the iOS build checks in the [iOS instructions](../iOS/README.md).

## Lifecycle

Runs start explicitly, stop at their deadline, and stop on critical thermal
pressure or Metal errors. Closing the app window or terminating the app also
stops the engines. macOS retains control over clocks, power, and thermal
protection. Serious thermal pressure is displayed while the OS throttles.
