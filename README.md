# PowerMonster

PowerMonster applies a sustained, user-started load to the CPU, GPU, or both
on macOS and iOS. Both apps use the same stress engines and compute kernels,
with platform-specific UI, lifecycle handling, and workload sizing.

## Repository layout

```text
PowerMonster.xcodeproj/       One project containing both app targets
Shared/StressCore/           CPU/GPU engines, kernels, and run configuration
macOS/
  PowerMonster/              macOS UI, controller, app entry point, and assets
  README.md                  macOS setup and behavior
iOS/
  PowerMonster/              iOS UI, controller, app entry point, and assets
  README.md                  iOS setup and behavior
```

`Shared/StressCore/` is a shared source library compiled directly into each app;
it is not a separate framework or Swift package. Both targets reference the same
Swift, C/NEON, Metal, and bridging-header files. Metal shaders are compiled for
each destination SDK into that app's default Metal library. Changes to the
shared code should be verified on both platforms.

The apps keep separate icon catalogs because macOS and iOS require different
asset formats. Both use the same PowerMonster artwork; the iOS icon is opaque.
The UI, observable controllers, signing, and lifecycle behavior stay separate.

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

macOS stops on window close or app termination. iOS also stops when it leaves
the foreground or receives a memory warning and restores the screen idle timer.
The apps do not override OS scheduling, clock speeds, power limits, or thermal
protection. Combined mode keeps both engines busy but cannot guarantee their
isolated peak performance simultaneously.

Stress testing intentionally creates heat and may reduce responsiveness. Keep
the device ventilated and stop the run if needed.
