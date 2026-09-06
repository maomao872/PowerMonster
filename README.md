# PowerMonster

PowerMonster applies a sustained, user-started load to the CPU, GPU, or both
on macOS and iOS. Both apps use the same SwiftUI interface, stress engines,
and compute kernels, with platform-specific lifecycle handling and workload sizing.

## Repository layout

```text
PowerMonster.xcodeproj/       One project containing both app targets
Shared/StressCore/           CPU/GPU engines, kernels, and run configuration
Shared/UI/                   Shared SwiftUI screen and reusable UI components
macOS/
  PowerMonster/              macOS controller, app entry point, and assets
  README.md                  macOS setup and behavior
iOS/
  PowerMonster/              iOS controller, app entry point, and assets
  README.md                  iOS setup and behavior
```

`Shared/StressCore/` and `Shared/UI/` are shared sources compiled directly into
each app, not separate framework, package, or app targets. Each app compiles
six shared source files (four Swift files, one C kernel, and one Metal shader)
plus its own controller and app entry point. Both targets also use the same
C header and bridging header. Metal shaders are compiled for each destination
SDK into that app's default Metal library. Changes to shared code should be
verified on both platforms.

The former `macOS/PowerMonster/ContentView.swift` and
`iOS/PowerMonster/ContentView.swift` were replaced by
[one shared screen](Shared/UI/ContentView.swift). Those duplicate source files
and the redundant iOS file reference were removed; neither app target was
deleted. Do not recreate platform copies of the screen.

The apps keep separate icon catalogs because macOS and iOS require different
asset formats. Both use the same PowerMonster artwork; the iOS icon is opaque.
The observable controllers, signing, and lifecycle behavior stay separate.

## Shared interface

Both targets compile `Shared/UI/ContentView.swift`: the same workload picker,
30-second / 1-minute / 5-minute / 15-minute quick durations, custom duration
entry (seconds, minutes, or hours), CPU/GPU work rates, thermal and power cards,
and timer. Start/Stop remains pinned below the scrolling content. Native colors,
keyboard behavior, and safety messages adapt to the platform. The Mac window
is resizable and retains Return to start and Command-period to stop.

Workload and duration controls are disabled during a run. The selected quick
duration updates the custom value, unit, and timer summary. CPU/GPU telemetry
shows completed-work rates (chunks/s and buffers/s), not utilization percentages.
These counters are workload-specific and are not cross-device benchmark scores.

## Open and run

Use Xcode 26 with the Metal Toolchain component. Open `PowerMonster.xcodeproj`
at the repository root and choose a scheme:

| Platform | Scheme | Target | Destination |
| --- | --- | --- | --- |
| macOS 15+ | `PowerMonster-macOS` | `PowerMonster` | My Mac (Apple silicon) |
| iOS 17+ | `PowerMonster-iOS` | `PowerMonster-iOS` | iPhone, iPad, or simulator |

Both schemes launch Release builds so the stress kernels are optimized. Both
apps are named **PowerMonster**. Use the platform-specific scheme names above
in scripts. There is no separate iOS project or combined workspace to open.

There are exactly **two app targets and two shared schemes**. A target defines
the app to build; a scheme selects how to build and launch it. The macOS target
is still named `PowerMonster`, while its scheme is `PowerMonster-macOS`.
The old standalone `PowerMonster` scheme was a redundant macOS alias and was
removed earlier; the `PowerMonster` app target must remain. `Shared/UI/` and
`Shared/StressCore/` are source groups, not additional targets or schemes.

See [macOS instructions](macOS/README.md) and [iOS instructions](iOS/README.md)
for platform-specific setup, durations, and self-tests.

## Build checks

Run from the repository root:

```sh
xcodebuild -project PowerMonster.xcodeproj -scheme PowerMonster-macOS \
  -configuration Release -destination 'platform=macOS,arch=arm64' build
xcodebuild -project PowerMonster.xcodeproj -scheme PowerMonster-iOS \
  -configuration Release -destination 'generic/platform=iOS Simulator' build
xcodebuild -project PowerMonster.xcodeproj -scheme PowerMonster-iOS \
  -configuration Release -destination 'generic/platform=iOS' \
  CODE_SIGNING_ALLOWED=NO build
```

The last command checks device compilation only and produces an unsigned app.
For installation on an iPhone or iPad, select your team in the iOS target's
Signing & Capabilities settings and let Xcode obtain a matching development
provisioning profile. The simulator measures the host Mac, so use a physical
device to assess iOS CPU/GPU saturation.

## Shared behavior and platform differences

Both apps require an explicit Start action and a finite duration. An off-main,
monotonic deadline monitor stops the engines at the limit. Critical thermal
pressure or a Metal error also stops both engines. Stop prevents new work;
bounded CPU chunks and already committed GPU commands may finish afterward.

Both support seconds, minutes, and hours, including positive fractional values.
The existing platform limits remain unchanged: up to 100 years on macOS and
24 hours on iOS. Sharing the screen does not change either controller's limits.

macOS stops on window close or app termination. iOS also stops when it leaves
the foreground or receives a memory warning and restores the screen idle timer.
The apps do not override OS scheduling, clock speeds, power limits, or thermal
protection. Combined mode keeps both engines busy but cannot guarantee their
isolated peak performance simultaneously.

Stress testing intentionally creates heat and may reduce responsiveness. Keep
the device ventilated and stop the run if needed.
