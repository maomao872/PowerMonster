# PowerMonster for iOS

PowerMonster is a native iOS stress utility. It applies a
sustained, user-started load to the CPU, GPU, or both while keeping the UI and
Stop control responsive.

The iOS controller, entry point, and assets live in `iOS/PowerMonster/`.
The interface is shared with macOS in
[Shared/UI/ContentView.swift](../Shared/UI/ContentView.swift), including
30 sec, 1 min, 5 min, and 15 min quick durations, custom duration in seconds,
minutes, or hours, four status cards, and the pinned Start/Stop control.
The engines, kernels, and run configuration are compiled from
`Shared/StressCore/` in the root Xcode project. See the
[repository overview](../README.md) for the complete layout.

The old `iOS/PowerMonster/ContentView.swift` was replaced by that shared source.
The **PowerMonster-iOS** app target and scheme are both retained in the root
project; no iOS target was deleted. Both apps compile the shared screen directly,
without an extra UI framework target. The built app remains `PowerMonster.app`.

## Controls and duration

Choose **CPU + GPU**, **CPU**, or **GPU**, then a quick duration or custom value.
Custom duration supports positive fractional seconds, minutes, or hours, up to
24 hours. Quick selection updates the custom value, unit, and timer summary.
Workload and duration controls are disabled while a run is active.

CPU/GPU work-rate cards, separate thermal and power cards, and elapsed/remaining
time match macOS. Content scrolls while Start/Stop remains visible. The iOS
decimal keyboard and foreground-only behavior remain platform-specific.

## Workloads

- **CPU:** one `.userInitiated` worker per active processor runs an optimized
  C/NEON floating-point kernel. Runtime-varying seeds, returned checksums, and
  an atomic sink prevent the compiler from discarding the work.
- **GPU:** Metal continuously keeps three bounded compute command buffers in
  flight. Each dispatch runs 524,288 independent threads through an ALU-heavy
  FP32 kernel for 160 iterations and writes its result to a rotating private buffer.
- **CPU + GPU:** runs both engines together to keep both schedulers busy.

iOS owns core placement, clock speed, package power, DVFS, and thermal
throttling. The app can keep the execution resources busy, but it cannot force
or report a particular clock rate or guarantee that combined mode sustains the
same peak clocks as either engine alone. Public iOS APIs do not expose live CPU
or GPU utilization percentages, so the UI reports workers and completed-work
rates rather than inventing percentages.

## Requirements

- iPhone or iPad running iOS 17 or later
- Xcode 26 with the Metal Toolchain component
- A personal or paid Apple Development team for installation on a device

## Run on a device

1. Open the repository's root `PowerMonster.xcodeproj` in Xcode.
2. Select the **PowerMonster-iOS** target, open **Signing & Capabilities**, and
   choose your development team. Automatic signing also needs a matching
   development provisioning profile; let Xcode resolve it for your device.
3. Select a connected iPhone or iPad.
4. Run the shared **PowerMonster-iOS** scheme. It intentionally launches the
   Release configuration so the stress kernels are optimized.

Command-line build checks (run from the repository root):

```sh
xcodebuild -project PowerMonster.xcodeproj \
  -scheme PowerMonster-iOS \
  -configuration Release \
  -destination 'generic/platform=iOS Simulator' \
  CODE_SIGNING_ALLOWED=NO build

xcodebuild -project PowerMonster.xcodeproj \
  -scheme PowerMonster-iOS \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  CODE_SIGNING_ALLOWED=NO build
```

The Simulator is useful for correctness checks, but it stresses the Mac—not an
iPhone GPU or CPU. Validate actual saturation with Instruments on a physical
device (System Trace for CPU and Metal System Trace or Game Performance for GPU).

For a short simulator engine smoke test, launch the built app with the
`--self-test` argument. It runs two bounded combined-mode cycles and prints a
`POWERMONSTER_SELF_TEST_PASS` or `FAIL` marker with both work counters.
The test is dormant during normal launch and leaves the app open after it
finishes. When editing shared UI or engines, also run the macOS build checks in
the [macOS instructions](../macOS/README.md).

## Safety and lifecycle behavior

- Work starts only after tapping **Start Maximum Load**.
- Every run has a fixed duration, capped at 24 hours.
- The deadline uses a monotonic off-main timer.
- Critical thermal pressure, Metal errors, or memory pressure stop both engines.
- Serious thermal pressure warns while the run continues, allowing iOS to
  throttle normally.
- Leaving the foreground requests a stop and never auto-resumes the run.
  Bounded CPU chunks and already committed GPU commands may finish afterward.
- The screen idle timer is disabled only during an active run and restored on
  every stop path.
- No background execution mode, private API, fan control, voltage control, or
  clock override is used.

This app intentionally creates heat, drains the battery quickly, and may make
the device temporarily sluggish. Remove insulating cases, keep the device
ventilated, and stop if the device becomes uncomfortable to handle.
