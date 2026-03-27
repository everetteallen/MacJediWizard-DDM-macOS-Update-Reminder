//
//  TroubleshootingWizard.swift
//  DDMmacOSUpdateReminder
//
//  Interactive CLI troubleshooting wizard for common issues
//
//  Copyright (c) 2025 MacJediWizard. MIT License.
//

import Foundation

// MARK: - Wizard State

enum WizardStep: String {
    case welcome = "welcome"
    case selectCategory = "select_category"
    case dialogNotShowing = "dialog_not_showing"
    case configNotLoading = "config_not_loading"
    case daemonNotRunning = "daemon_not_running"
    case updateNotDetected = "update_not_detected"
    case swiftDialogIssues = "swiftdialog_issues"
    case deferralIssues = "deferral_issues"
    case meetingDetection = "meeting_detection"
    case runDiagnostics = "run_diagnostics"
    case showResults = "show_results"
    case complete = "complete"
}

// MARK: - Diagnostic Result

struct DiagnosticResult {
    let category: String
    let check: String
    let passed: Bool
    let message: String
    let fix: String?

    var statusIcon: String {
        passed ? "\u{2705}" : "\u{274C}"
    }
}

// MARK: - Troubleshooting Wizard

final class TroubleshootingWizard {
    private let domain: String
    private let configuration: Configuration?
    private var results: [DiagnosticResult] = []
    private var currentStep: WizardStep = .welcome
    private let fileManager = FileManager.default

    init(domain: String, configuration: Configuration?) {
        self.domain = domain
        self.configuration = configuration
    }

    // MARK: - Main Entry Point

    func run() {
        printHeader()

        while currentStep != .complete {
            switch currentStep {
            case .welcome:
                showWelcome()
            case .selectCategory:
                selectCategory()
            case .dialogNotShowing:
                troubleshootDialogNotShowing()
            case .configNotLoading:
                troubleshootConfigNotLoading()
            case .daemonNotRunning:
                troubleshootDaemonNotRunning()
            case .updateNotDetected:
                troubleshootUpdateNotDetected()
            case .swiftDialogIssues:
                troubleshootSwiftDialog()
            case .deferralIssues:
                troubleshootDeferrals()
            case .meetingDetection:
                troubleshootMeetingDetection()
            case .runDiagnostics:
                runFullDiagnostics()
            case .showResults:
                showResults()
            case .complete:
                break
            }
        }

        printFooter()
    }

    // MARK: - UI Helpers

    private func printHeader() {
        print("")
        print("╔══════════════════════════════════════════════════════════════╗")
        print("║       DDM macOS Update Reminder - Troubleshooting Wizard     ║")
        print("╚══════════════════════════════════════════════════════════════╝")
        print("")
    }

    private func printFooter() {
        print("")
        print("═══════════════════════════════════════════════════════════════")
        print("Troubleshooting wizard complete.")
        if !results.isEmpty {
            let passed = results.filter { $0.passed }.count
            let failed = results.filter { !$0.passed }.count
            print("Results: \(passed) passed, \(failed) issues found")
        }
        print("For additional help, run: DDMmacOSUpdateReminder --generate-diagnostics")
        print("═══════════════════════════════════════════════════════════════")
        print("")
    }

    private func printSection(_ title: String) {
        print("")
        print("─── \(title) ───")
        print("")
    }

    private func prompt(_ message: String, options: [String]) -> Int {
        print(message)
        for (index, option) in options.enumerated() {
            print("  [\(index + 1)] \(option)")
        }
        print("")
        print("Enter choice (1-\(options.count), or 'q' to quit): ", terminator: "")

        guard let input = readLine()?.trimmingCharacters(in: .whitespaces) else {
            return 0
        }

        if input.lowercased() == "q" {
            currentStep = .complete
            return -1
        }

        return Int(input) ?? 0
    }

    private func pressEnterToContinue() {
        print("")
        print("Press Enter to continue...", terminator: "")
        _ = readLine()
    }

    private func addResult(_ category: String, _ check: String, _ passed: Bool, _ message: String, _ fix: String? = nil) {
        results.append(DiagnosticResult(
            category: category,
            check: check,
            passed: passed,
            message: message,
            fix: fix
        ))
    }

    // MARK: - Welcome

    private func showWelcome() {
        print("This wizard will help you diagnose and fix common issues with")
        print("the DDM macOS Update Reminder tool.")
        print("")
        print("Domain: \(domain)")

        if configuration != nil {
            print("Configuration: \u{2705} Loaded")
        } else {
            print("Configuration: \u{274C} Not loaded (some checks may be limited)")
        }

        pressEnterToContinue()
        currentStep = .selectCategory
    }

    // MARK: - Category Selection

    private func selectCategory() {
        printSection("Select Issue Category")

        let options = [
            "Dialog not showing when expected",
            "Configuration profile not loading",
            "LaunchDaemon not running on schedule",
            "DDM enforcement not detected",
            "swiftDialog installation issues",
            "Deferral count not working correctly",
            "Meeting/Focus detection issues",
            "Run full diagnostic suite",
            "Exit wizard"
        ]

        let choice = prompt("What issue are you experiencing?", options: options)

        switch choice {
        case 1: currentStep = .dialogNotShowing
        case 2: currentStep = .configNotLoading
        case 3: currentStep = .daemonNotRunning
        case 4: currentStep = .updateNotDetected
        case 5: currentStep = .swiftDialogIssues
        case 6: currentStep = .deferralIssues
        case 7: currentStep = .meetingDetection
        case 8: currentStep = .runDiagnostics
        case 9, -1: currentStep = .complete
        default:
            print("\u{26A0} Invalid choice. Please try again.")
        }
    }

    // MARK: - Dialog Not Showing

    private func troubleshootDialogNotShowing() {
        printSection("Troubleshooting: Dialog Not Showing")
        print("Running checks for dialog display issues...\n")

        // Check 1: swiftDialog installed
        let dialogPath = "/usr/local/bin/dialog"
        let dialogInstalled = fileManager.fileExists(atPath: dialogPath)
        addResult("Dialog", "swiftDialog installed", dialogInstalled,
                  dialogInstalled ? "swiftDialog found at \(dialogPath)" : "swiftDialog not found",
                  dialogInstalled ? nil : "Run: brew install dialog OR download from GitHub")

        // Check 2: swiftDialog executable
        if dialogInstalled {
            let executable = fileManager.isExecutableFile(atPath: dialogPath)
            addResult("Dialog", "swiftDialog executable", executable,
                      executable ? "swiftDialog is executable" : "swiftDialog is not executable",
                      executable ? nil : "Run: sudo chmod +x /usr/local/bin/dialog")
        }

        // Check 3: DDM enforcement exists
        let ddmPath = "/var/db/softwareupdate/SoftwareUpdateDDMEnforcement.plist"
        let ddmExists = fileManager.fileExists(atPath: ddmPath)
        addResult("Dialog", "DDM enforcement active", ddmExists,
                  ddmExists ? "DDM enforcement plist found" : "No DDM enforcement detected",
                  ddmExists ? nil : "Deploy DDM enforcement via MDM or enable TestMode")

        // Check 4: Test mode check
        let testMode = configuration?.advancedSettings.testMode ?? false
        if !ddmExists && !testMode {
            addResult("Dialog", "TestMode enabled", false,
                      "No DDM enforcement and TestMode is disabled",
                      "Enable TestMode in configuration profile for testing without DDM")
        }

        // Check 5: Days before deadline
        if let config = configuration {
            let daysConfig = config.behaviorSettings.daysBeforeDeadlineDisplayReminder
            addResult("Dialog", "Reminder window", true,
                      "Dialog shows \(daysConfig) days before deadline",
                      nil)
        }

        // Check 6: Meeting detection blocking
        if let config = configuration {
            if config.behaviorSettings.detectCameraInUse || config.behaviorSettings.respectFocusMode {
                print("Note: Meeting/Focus detection is enabled. Dialog may be delayed if:")
                print("  - Camera is in use (video call)")
                print("  - Focus Mode is active")
                print("")
            }
        }

        // Check 7: Console user
        let consoleUser = getConsoleUser()
        let hasConsoleUser = consoleUser != nil && consoleUser != "root" && consoleUser != "_mbsetupuser"
        addResult("Dialog", "Console user logged in", hasConsoleUser,
                  hasConsoleUser ? "Console user: \(consoleUser ?? "unknown")" : "No console user logged in",
                  hasConsoleUser ? nil : "A user must be logged in for dialog to display")

        currentStep = .showResults
    }

    // MARK: - Config Not Loading

    private func troubleshootConfigNotLoading() {
        printSection("Troubleshooting: Configuration Not Loading")
        print("Running configuration checks...\n")

        // Check 1: Profile deployed
        let prefsPath = "/Library/Managed Preferences/\(domain).plist"
        let profileExists = fileManager.fileExists(atPath: prefsPath)
        addResult("Config", "Profile deployed", profileExists,
                  profileExists ? "Profile found at \(prefsPath)" : "Profile not found",
                  profileExists ? nil : "Deploy configuration profile via MDM")

        // Check 2: Profile readable
        if profileExists {
            let readable = fileManager.isReadableFile(atPath: prefsPath)
            addResult("Config", "Profile readable", readable,
                      readable ? "Profile is readable" : "Profile is not readable",
                      readable ? nil : "Check file permissions on \(prefsPath)")

            // Check 3: Profile valid
            if readable {
                if let data = fileManager.contents(atPath: prefsPath) {
                    do {
                        _ = try PropertyListSerialization.propertyList(from: data, format: nil)
                        addResult("Config", "Profile valid plist", true, "Profile is valid plist format", nil)
                    } catch {
                        addResult("Config", "Profile valid plist", false,
                                  "Profile parsing failed: \(error.localizedDescription)",
                                  "Check profile XML syntax")
                    }
                }
            }
        }

        // Check 4: ConfigVersion present
        if let config = configuration {
            let version = config.configVersion
            addResult("Config", "ConfigVersion present", !version.isEmpty,
                      !version.isEmpty ? "ConfigVersion: \(version)" : "ConfigVersion missing",
                      !version.isEmpty ? nil : "Add ConfigVersion key to profile")
        } else {
            addResult("Config", "Configuration loadable", false,
                      "Configuration object could not be loaded",
                      "Check profile structure against JSON schema")
        }

        // Check 5: Domain mismatch check
        let defaults = UserDefaults(suiteName: domain)
        let hasKeys = defaults?.string(forKey: "ConfigVersion") != nil
        addResult("Config", "Domain accessible", hasKeys,
                  hasKeys ? "Domain \(domain) has configuration data" : "Domain \(domain) has no data",
                  hasKeys ? nil : "Verify preference domain matches profile")

        currentStep = .showResults
    }

    // MARK: - Daemon Not Running

    private func troubleshootDaemonNotRunning() {
        printSection("Troubleshooting: LaunchDaemon Not Running")
        print("Running LaunchDaemon checks...\n")

        // Check 1: Plist exists
        let daemonPath = "/Library/LaunchDaemons/\(domain).plist"
        let plistExists = fileManager.fileExists(atPath: daemonPath)
        addResult("Daemon", "Plist exists", plistExists,
                  plistExists ? "LaunchDaemon plist found" : "LaunchDaemon plist not found",
                  plistExists ? nil : "Run DDMmacOSUpdateReminder manually to create daemon")

        // Check 2: Daemon loaded
        if plistExists {
            let loaded = isDaemonLoaded(domain)
            addResult("Daemon", "Daemon loaded", loaded,
                      loaded ? "LaunchDaemon is loaded" : "LaunchDaemon is not loaded",
                      loaded ? nil : "Run: sudo launchctl bootstrap system \(daemonPath)")
        }

        // Check 3: Binary exists
        let binaryPath = "/usr/local/bin/DDMmacOSUpdateReminder"
        let binaryExists = fileManager.fileExists(atPath: binaryPath)
        addResult("Daemon", "Binary exists", binaryExists,
                  binaryExists ? "Binary found at \(binaryPath)" : "Binary not found",
                  binaryExists ? nil : "Install the DDMmacOSUpdateReminder package")

        // Check 4: Binary executable
        if binaryExists {
            let executable = fileManager.isExecutableFile(atPath: binaryPath)
            addResult("Daemon", "Binary executable", executable,
                      executable ? "Binary is executable" : "Binary is not executable",
                      executable ? nil : "Run: sudo chmod +x \(binaryPath)")
        }

        // Check 5: Schedule configured
        if let config = configuration {
            let times = config.scheduleSettings.launchDaemonTimes
            let timesStr = times.map { String(format: "%02d:%02d", $0.hour, $0.minute) }.joined(separator: ", ")
            addResult("Daemon", "Schedule configured", !times.isEmpty,
                      !times.isEmpty ? "Scheduled times: \(timesStr)" : "No schedule configured",
                      nil)
        }

        // Check 6: Recent execution
        let logPath = "/var/log/DDMmacOSUpdateReminder.log"
        if fileManager.fileExists(atPath: logPath),
           let attrs = try? fileManager.attributesOfItem(atPath: logPath),
           let modDate = attrs[.modificationDate] as? Date {
            let hoursSinceRun = Date().timeIntervalSince(modDate) / 3600
            let recent = hoursSinceRun < 24
            addResult("Daemon", "Recent execution", recent,
                      recent ? "Last log update: \(Int(hoursSinceRun)) hours ago" : "No recent execution (>\(Int(hoursSinceRun)) hours)",
                      recent ? nil : "Check launchctl list and system logs")
        }

        currentStep = .showResults
    }

    // MARK: - Update Not Detected

    private func troubleshootUpdateNotDetected() {
        printSection("Troubleshooting: DDM Enforcement Not Detected")
        print("Running DDM detection checks...\n")

        // Check 1: DDM plist exists
        let ddmPath = "/var/db/softwareupdate/SoftwareUpdateDDMEnforcement.plist"
        let ddmExists = fileManager.fileExists(atPath: ddmPath)
        addResult("DDM", "Enforcement plist exists", ddmExists,
                  ddmExists ? "DDM enforcement plist found" : "DDM enforcement plist not found",
                  ddmExists ? nil : "DDM enforcement must be deployed via MDM")

        // Check 2: DDM plist readable
        if ddmExists {
            let readable = fileManager.isReadableFile(atPath: ddmPath)
            addResult("DDM", "Enforcement plist readable", readable,
                      readable ? "DDM plist is readable" : "DDM plist is not readable (run as root)",
                      readable ? nil : "Run troubleshooting wizard with sudo")

            // Check 3: Parse DDM plist
            if readable, let data = fileManager.contents(atPath: ddmPath) {
                do {
                    if let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
                        // Check TargetOSVersion
                        if let targetVersion = plist["TargetOSVersion"] as? String {
                            addResult("DDM", "Target OS version", true,
                                      "Target version: \(targetVersion)", nil)
                        } else {
                            addResult("DDM", "Target OS version", false,
                                      "TargetOSVersion not found in plist",
                                      "Check DDM profile configuration")
                        }

                        // Check TargetLocalDateTime
                        if let deadline = plist["TargetLocalDateTime"] as? Date {
                            let formatter = DateFormatter()
                            formatter.dateStyle = .medium
                            formatter.timeStyle = .short
                            addResult("DDM", "Deadline configured", true,
                                      "Deadline: \(formatter.string(from: deadline))", nil)
                        } else {
                            addResult("DDM", "Deadline configured", false,
                                      "TargetLocalDateTime not found in plist",
                                      "Check DDM profile configuration")
                        }
                    }
                } catch {
                    addResult("DDM", "Parse DDM plist", false,
                              "Failed to parse DDM plist: \(error.localizedDescription)",
                              "DDM plist may be corrupted")
                }
            }
        }

        // Check 4: Test mode available
        let testMode = configuration?.advancedSettings.testMode ?? false
        addResult("DDM", "Test mode", testMode,
                  testMode ? "TestMode is enabled (DDM not required)" : "TestMode is disabled",
                  testMode ? nil : "Enable TestMode for testing without real DDM enforcement")

        currentStep = .showResults
    }

    // MARK: - swiftDialog Issues

    private func troubleshootSwiftDialog() {
        printSection("Troubleshooting: swiftDialog Issues")
        print("Running swiftDialog checks...\n")

        let dialogPath = "/usr/local/bin/dialog"

        // Check 1: Installed
        let installed = fileManager.fileExists(atPath: dialogPath)
        addResult("swiftDialog", "Installed", installed,
                  installed ? "swiftDialog found" : "swiftDialog not installed",
                  installed ? nil : "Download from https://github.com/swiftDialog/swiftDialog/releases")

        if installed {
            // Check 2: Version
            let version = getSwiftDialogVersion()
            let minVersion = configuration?.advancedSettings.swiftDialogMinVersion ?? "2.4.0"
            let versionOK = compareVersions(version ?? "0.0.0", minVersion) >= 0
            addResult("swiftDialog", "Version requirement", versionOK,
                      versionOK ? "Version \(version ?? "unknown") >= \(minVersion)" : "Version \(version ?? "unknown") < \(minVersion)",
                      versionOK ? nil : "Update swiftDialog to version \(minVersion) or later")

            // Check 3: Executable
            let executable = fileManager.isExecutableFile(atPath: dialogPath)
            addResult("swiftDialog", "Executable", executable,
                      executable ? "Binary is executable" : "Binary is not executable",
                      executable ? nil : "Run: sudo chmod +x /usr/local/bin/dialog")

            // Check 4: App bundle
            let appPath = "/Library/Application Support/Dialog/Dialog.app"
            let appExists = fileManager.fileExists(atPath: appPath)
            addResult("swiftDialog", "App bundle", appExists,
                      appExists ? "Dialog.app found" : "Dialog.app not found",
                      appExists ? nil : "Reinstall swiftDialog")

            // Check 5: Can launch
            if executable {
                let canLaunch = testSwiftDialogLaunch()
                addResult("swiftDialog", "Can launch", canLaunch,
                          canLaunch ? "swiftDialog can launch successfully" : "swiftDialog failed to launch",
                          canLaunch ? nil : "Check Console.app for crash logs")
            }
        }

        // Check 6: Auto-install setting
        let autoInstall = configuration?.advancedSettings.swiftDialogAutoInstall ?? true
        addResult("swiftDialog", "Auto-install enabled", autoInstall,
                  autoInstall ? "Auto-install is enabled" : "Auto-install is disabled",
                  nil)

        currentStep = .showResults
    }

    // MARK: - Deferral Issues

    private func troubleshootDeferrals() {
        printSection("Troubleshooting: Deferral Issues")
        print("Running deferral checks...\n")

        // Check 1: Deferral state file
        let managementDir = configuration?.organizationSettings.managementDirectory ?? "/Library/Application Support"
        let deferralPath = "\(managementDir)/\(domain)/deferral.plist"
        let deferralExists = fileManager.fileExists(atPath: deferralPath)
        addResult("Deferral", "State file exists", deferralExists,
                  deferralExists ? "Deferral state file found" : "No deferral state file (first run)",
                  nil)

        if deferralExists {
            // Check 2: Read deferral state
            if let data = fileManager.contents(atPath: deferralPath),
               let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {

                let deferralCount = plist["deferralCount"] as? Int ?? 0
                addResult("Deferral", "Current count", true,
                          "Current deferral count: \(deferralCount)", nil)

                if let deadline = plist["currentDeadline"] as? Date {
                    let formatter = DateFormatter()
                    formatter.dateStyle = .short
                    formatter.timeStyle = .short
                    addResult("Deferral", "Tracked deadline", true,
                              "Tracking deadline: \(formatter.string(from: deadline))", nil)
                }
            }
        }

        // Check 3: Deferral schedule
        if let config = configuration {
            let schedule = config.deferralSettings.deferralSchedule
            print("Deferral Schedule:")
            for entry in schedule.sorted(by: { $0.daysRemaining > $1.daysRemaining }) {
                print("  \(entry.daysRemaining) days remaining: \(entry.maxDeferrals) deferrals")
            }
            addResult("Deferral", "Schedule configured", !schedule.isEmpty,
                      "Deferral schedule has \(schedule.count) entries", nil)
        }

        // Check 4: Directory writable
        let dirPath = "\(managementDir)/\(domain)"
        if !fileManager.fileExists(atPath: dirPath) {
            addResult("Deferral", "Directory exists", false,
                      "Management directory doesn't exist",
                      "Will be created on first run with proper permissions")
        } else {
            let writable = fileManager.isWritableFile(atPath: dirPath)
            addResult("Deferral", "Directory writable", writable,
                      writable ? "Directory is writable" : "Directory is not writable",
                      writable ? nil : "Check permissions on \(dirPath)")
        }

        currentStep = .showResults
    }

    // MARK: - Meeting Detection

    private func troubleshootMeetingDetection() {
        printSection("Troubleshooting: Meeting/Focus Detection")
        print("Running detection checks...\n")

        // Check 1: Camera detection enabled
        let cameraEnabled = configuration?.behaviorSettings.detectCameraInUse ?? true
        addResult("Meeting", "Camera detection enabled", cameraEnabled,
                  cameraEnabled ? "Camera detection is enabled" : "Camera detection is disabled",
                  nil)

        // Check 2: Focus mode enabled
        let focusEnabled = configuration?.behaviorSettings.respectFocusMode ?? true
        addResult("Meeting", "Focus mode detection enabled", focusEnabled,
                  focusEnabled ? "Focus mode detection is enabled" : "Focus mode detection is disabled",
                  nil)

        // Check 3: Camera current state (would need AVFoundation, just note it)
        print("Note: Camera state detection requires AVFoundation and runs at runtime.")
        print("      The wizard cannot check current camera state.\n")

        // Check 4: Focus mode bypass hours
        let bypassHours = configuration?.behaviorSettings.bypassFocusWithinHours ?? 24
        addResult("Meeting", "Focus bypass configured", true,
                  "Focus mode bypassed within \(bypassHours) hours of deadline", nil)

        // Check 5: Meeting delay configuration
        let meetingDelay = configuration?.behaviorSettings.meetingDelayMinutes ?? 75
        let checkInterval = configuration?.behaviorSettings.meetingCheckIntervalSeconds ?? 300
        addResult("Meeting", "Delay settings", true,
                  "Max delay: \(meetingDelay) min, check interval: \(checkInterval) sec", nil)

        // Check 6: Assertion bypass hours
        let assertionBypass = configuration?.behaviorSettings.ignoreAssertionsWithinHours ?? 24
        addResult("Meeting", "Assertion bypass", true,
                  "Display assertions ignored within \(assertionBypass) hours of deadline", nil)

        currentStep = .showResults
    }

    // MARK: - Full Diagnostics

    private func runFullDiagnostics() {
        printSection("Running Full Diagnostic Suite")
        print("This will check all components...\n")

        // Run all troubleshooting without showing results between
        let originalStep = currentStep

        // Temporarily capture results without showing
        troubleshootConfigNotLoading()
        currentStep = originalStep  // Reset

        troubleshootDaemonNotRunning()
        currentStep = originalStep

        troubleshootUpdateNotDetected()
        currentStep = originalStep

        troubleshootSwiftDialog()
        currentStep = originalStep

        troubleshootDeferrals()
        currentStep = originalStep

        troubleshootMeetingDetection()
        currentStep = originalStep

        troubleshootDialogNotShowing()
        // This will set currentStep to showResults
    }

    // MARK: - Show Results

    private func showResults() {
        printSection("Diagnostic Results")

        let categories = Set(results.map { $0.category })

        for category in categories.sorted() {
            print("\n[\(category)]")
            let categoryResults = results.filter { $0.category == category }

            for result in categoryResults {
                print("  \(result.statusIcon) \(result.check)")
                print("     \(result.message)")
                if let fix = result.fix {
                    print("     Fix: \(fix)")
                }
            }
        }

        let failed = results.filter { !$0.passed }
        if failed.isEmpty {
            print("\n\u{2705} All checks passed!")
        } else {
            print("\n\u{26A0} \(failed.count) issue(s) found. Review fixes above.")
        }

        print("")
        let choice = prompt("What would you like to do?", options: [
            "Return to main menu",
            "Generate diagnostic bundle",
            "Exit wizard"
        ])

        results.removeAll()

        switch choice {
        case 1: currentStep = .selectCategory
        case 2:
            generateDiagnosticBundle()
            currentStep = .selectCategory
        case 3, -1: currentStep = .complete
        default: currentStep = .selectCategory
        }
    }

    // MARK: - Helper Methods

    private func getConsoleUser() -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/stat")
        process.arguments = ["-f", "%Su", "/dev/console"]

        let pipe = Pipe()
        process.standardOutput = pipe

        do {
            try process.run()
            process.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            return nil
        }
    }

    private func isDaemonLoaded(_ label: String) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = ["list"]

        let pipe = Pipe()
        process.standardOutput = pipe

        do {
            try process.run()
            process.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let output = String(data: data, encoding: .utf8) ?? ""
            return output.contains(label)
        } catch {
            return false
        }
    }

    private func getSwiftDialogVersion() -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/local/bin/dialog")
        process.arguments = ["--version"]

        let pipe = Pipe()
        process.standardOutput = pipe

        do {
            try process.run()
            process.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let output = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
            // Version output is typically just the version number
            return output
        } catch {
            return nil
        }
    }

    private func compareVersions(_ v1: String, _ v2: String) -> Int {
        let parts1 = v1.split(separator: ".").compactMap { Int($0) }
        let parts2 = v2.split(separator: ".").compactMap { Int($0) }

        for i in 0..<max(parts1.count, parts2.count) {
            let p1 = i < parts1.count ? parts1[i] : 0
            let p2 = i < parts2.count ? parts2[i] : 0

            if p1 < p2 { return -1 }
            if p1 > p2 { return 1 }
        }
        return 0
    }

    private func testSwiftDialogLaunch() -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/local/bin/dialog")
        process.arguments = ["--version"]

        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus == 0
        } catch {
            return false
        }
    }

    private func generateDiagnosticBundle() {
        print("\nGenerating diagnostic bundle...")

        guard configuration != nil else {
            print("\u{274C} Cannot generate bundle without configuration.")
            print("   Run: sudo DDMmacOSUpdateReminder --domain \(domain) --generate-diagnostics")
            pressEnterToContinue()
            return
        }

        let generator = DiagnosticGenerator(preferenceDomain: domain)
        do {
            let bundlePath = try generator.generate()
            print("\n\u{2705} Diagnostic bundle created:")
            print("   \(bundlePath.path)")
            print("\nShare this file with support for troubleshooting assistance.")
        } catch {
            print("\n\u{274C} Failed to generate bundle: \(error.localizedDescription)")
            print("   Try running with sudo for full diagnostics.")
        }

        pressEnterToContinue()
    }
}
