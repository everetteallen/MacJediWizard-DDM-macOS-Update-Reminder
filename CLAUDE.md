# MacJediWizard DDM macOS Update Reminder

## Project Overview
Swift binary for macOS update reminders via Jamf Pro + DDM (Declarative Device Management).
Replaces shell scripts with a compiled Swift binary for reliability and security.

## Build & Test
```bash
swift build                    # build debug
swift build -c release         # build release
swift test                     # run tests (requires Xcode SDK on path)
xcodebuild test -scheme DDMNotifierTests   # preferred test runner
```

## Project Structure
- `DDMNotifier/Sources/` — main source modules (one folder per class)
- `DDMNotifier/Sources/DDMParser/` — core version parsing + BSI logic
- `DDMNotifier/Sources/DialogController/` — swiftDialog integration
- `DDMNotifier/Sources/ReminderOrchestrator/` — orchestrates the full reminder flow
- `DDMNotifier/Sources/ProcessRunner/` — shared subprocess utility
- `Tests/DDMNotifierTests/` — XCTest unit tests

## Key Architecture Notes
- `DDMParser.isVersionCompliant(installed:target:)` handles BSI versions like `26.3.1 (a)`
- `ProcessRunner.run()` is the single shared subprocess utility — use it, don't add new Process() blocks
- All service classes are `final class`; stateless ones should be `struct`
- swiftDialog path is configurable via `AdvancedSettings.swiftDialogPath` (default `/usr/local/bin/dialog`)

## Active Branch
- `feature/bsi-fix-and-improvements` — v1.7.0 with BSI fix + 15 improvements

## Current Status
- `swift build` ✅ clean (24/24 units, 0 errors)
- `swift test` ⚠️ XCTest not found via CLI — use `xcodebuild test` or ⌘U in Xcode

## Deployment
Built binary is deployed via Jamf Pro as a LaunchDaemon. See README for package structure.
