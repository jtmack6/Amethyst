# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Overview

Amethyst is a tiling window manager for macOS (10.15+), written in Swift. It uses the macOS Accessibility APIs (via the `Silica` framework) to observe and reposition windows of other applications.

## Build, Test, Lint

Tooling is installed via Homebrew: `brew bundle` (installs `fastlane`, `xcbeautify`, `swiftlint`).

A `Makefile` at the repo root wraps the commands below — run `make help` for the list. Common targets: `make build` (fast Debug compile, no signing), `make test`, `make test-one TEST=<Class>/<method>`, `make lint`, `make release`. The raw commands are documented here for reference and for when you need to vary the invocation.

- **Build a local app**: `fastlane` — produces `./build/Amethyst.app`. You may need to provision signing under "Signing & Capabilities" in Xcode first.
- **Build + run all tests** (matches CI): `set -o pipefail && xcodebuild -workspace Amethyst.xcworkspace -scheme Amethyst clean test | xcbeautify`
- **Run a single test** (use the `AmethystTests` bundle; class/method come from the test files): `xcodebuild test -workspace Amethyst.xcworkspace -scheme Amethyst -only-testing:AmethystTests/<TestClass>/<testMethod> | xcbeautify`
- **Lint**: `swiftlint` (config in `.swiftlint.yml`; line-length warning at 200, several rules disabled). CI is also gated by Hound.

Always build/test through `Amethyst.xcworkspace` (not the bare `.xcodeproj`) — the workspace wires up the Swift Package dependencies.

### Build gotchas

- **Don't run bare `fastlane`** — with no TTY it drops into the interactive lane picker and crashes (`Could not retrieve response as fastlane runs in non-interactive mode`). Pass the lane explicitly: `fastlane mac`. Use `fastlane mac` only when you actually want the signed `.app` archive in `./build/`.
- **`swiftlint` and `xcbeautify` must be installed** (`brew bundle`, or `brew install swiftlint xcbeautify`). The Xcode target has a `Lint` run-script build phase that calls `swiftlint` directly with no guard — if it's missing on PATH the **whole build fails** with `swiftlint: command not found`, even though the Swift compile itself succeeded.
- **Fastest compile loop** (no archive, no signing): `set -o pipefail && xcodebuild -workspace Amethyst.xcworkspace -scheme Amethyst -configuration Debug build CODE_SIGNING_ALLOWED=NO | xcbeautify`

### Known non-blocking warnings

The build is warning-clean except for these pre-existing, non-blocking items (don't treat them as regressions you introduced):
- 11 SwiftLint warnings: inclusive-language `blacklist` terms in `UserConfiguration.swift` / `FloatingPreferencesViewController.swift`; two `// TODO: fix mff` in `ScreenManager.swift` (~271/284); `LayoutType.swift:169` cyclomatic complexity 18 > 15; a few `.enumerated()`→`.indices` in layout tests.
- `BinarySpacePartitioningLayout.swift:259` — `windowNode` bound but unused.
- macOS 10.14 API deprecations in `AppDelegate.swift` and the preferences controllers (`statusItem.image`/`highlightMode`, `graphicsContext`, `keyedUnarchiveFromDataTransformerName`).
- `FrameAssignmentOperation` (`ReflowOperation.swift:109`) "must restate inherited `@unchecked Sendable` conformance" — relevant if touching concurrency.
- Silica umbrella-header warnings (`CGS*.h` not included) come from the dependency, not this repo.

## Architecture

The central design decision is that all window-management logic is written against **generic protocols**, not concrete macOS types. This is what makes the logic unit-testable without a live windowing system.

- `Model/Window.swift` — `WindowType` protocol; production type is `AXWindow` (wraps Silica's `SIWindow`). Tests use `TestWindow`.
- `Model/Application.swift` — `ApplicationType` protocol; `AnyApplication` is the type-erased wrapper.
- `Model/Screen.swift` — `ScreenType` protocol; production type `AMScreen`. Tests use `TestScreen`.

Nearly every major type (`WindowManager<Application>`, `Layout<Window>`, `LayoutType<Window>`) is generic over these protocols. Production code instantiates them with the `AX*`/`AM*` concrete types; `AmethystTests/Model/` supplies `TestWindow`/`TestScreen` mocks so layouts and managers can be exercised deterministically.

### Layers

- **`Managers/`** — the orchestration layer. `WindowManager` is the hub: it tracks applications (`[pid_t: AnyApplication]`), observes their windows, queues events, and triggers reflows. It delegates to `WindowTransitionCoordinator` and `FocusTransitionCoordinator` for moving/focusing windows, and uses `ScreenManager`/`Screens` and `Windows` for state. `AppManager` owns app-level lifecycle.
- **`Layout/`** — `Layout<Window>` is the abstract base class. Each concrete layout in `Layout/Layouts/` (Tall, Wide, BSP, ThreeColumn, Custom, etc.) overrides `layoutName`, `layoutKey`, and `frameAssignments(_:on:)`, which takes a `WindowSet` + screen and returns `FrameAssignmentOperation`s. `ReflowOperation` applies those assignments. Layouts are `Codable` so window/layout state can be snapshotted and restored across relaunches.
- **`Managers/LayoutType.swift`** — enum registry mapping layout keys ↔ concrete layout classes; `.custom(key:)` covers JavaScript-defined layouts loaded from `~/Library/Application Support/Amethyst/Layouts/<key>.js`.
- **`Events/`** + **`Managers/HotKeyManager.swift`** / **`HotKeyRegistrar.swift`** — global hotkey registration (via `MASShortcut`/`KeyboardShortcuts`) and command dispatch.
- **`Preferences/UserConfiguration.swift`** — bridges the GUI preferences (`*PreferencesViewController` + `.xib`) and the optional YAML config file. **A present YAML config file overrides GUI settings.** Sample: `.amethyst.sample.yml`.
- **`Model/`** also holds `ApplicationObservation` (AX-notification observers), `Change` (window change events), `MouseState`, `Space`, `CGInfo`.

### Entry point

`main.swift` uses `swift-argument-parser`: the default subcommand launches the app via `NSApplicationMain`; a `Debug` subcommand and `--debug-info` flag exist for diagnostics. `AppDelegate.swift` wires everything together at startup.

### Reactive style

State propagation uses **RxSwift** (`DisposeBag`, observables) throughout the managers. Window-position math comes from `Silica`/`Cartography`; JSON config parsing uses `SwiftyJSON`/`Yams`; logging via `SwiftyBeaver` (`LogManager`); auto-updates via `Sparkle`; tests via `Quick`/`Nimble`.

## Performance notes (reflow hot path)

The performance-critical path is the **reflow cycle**. Every window/app/space event funnels into `WindowManager`, which recomputes a layout's `frameAssignments(_:on:)` and applies the results via `ReflowOperation` / `FrameAssignmentOperation`. Each frame write crosses the macOS Accessibility API (`Silica`/`AX*`), which is **synchronous and slow** — AX call volume is usually the dominant cost.

When working on performance:
- **Profile before changing anything** — build for Profiling and run Instruments (Time Profiler) against the live app to find real hotspots.
- **Coalesce/throttle reflows** — `WindowManager` already tracks `lastReflowTime` and an `eventQueue`; audit how often reflows fire vs. how often they actually need to.
- **Cut redundant AX writes** — skipping no-op frame assignments (window already at the target frame) is often the biggest win. The recent commit "Take value snapshots instead of dynamic values" (86310fb) is work in this area.

## Contributing conventions

- Branch off `development` and open PRs against `development`, not `master`.
- Match the surrounding code style; SwiftLint + Hound enforce the baseline.
