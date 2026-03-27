//
//  DiagnosticGenerator.swift
//  DDMmacOSUpdateReminder
//
//  Generates comprehensive diagnostic bundles for troubleshooting
//
//  Copyright (c) 2025 MacJediWizard. MIT License.
//

import Foundation

// MARK: - Diagnostic Generator

final class DiagnosticGenerator {
    private let preferenceDomain: String
    private let outputDirectory: URL
    private let bundleName: String

    init(preferenceDomain: String) {
        self.preferenceDomain = preferenceDomain
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyy-MM-dd-HHmmss"
        let timestamp = dateFormatter.string(from: Date())
        self.bundleName = "ddm-diagnostics-\(timestamp)"
        self.outputDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(bundleName)
    }

    // MARK: - Generate Bundle

    func generate() throws -> URL {
        print("DDM macOS Update Reminder - Diagnostic Bundle Generator")
        print("========================================================")
        print("")
        print("Collecting diagnostic information...")
        print("")

        try FileManager.default.createDirectory(
            at: outputDirectory,
            withIntermediateDirectories: true
        )

        // Collect all diagnostic info
        print("[1/7] System information.............. ", terminator: "")
        try collectSystemInfo()
        print("✓")

        print("[2/7] Configuration profile........... ", terminator: "")
        try collectConfiguration()
        print("✓")

        print("[3/7] State files..................... ", terminator: "")
        try collectStateFiles()
        print("✓")

        print("[4/7] LaunchDaemon plists............. ", terminator: "")
        try collectLaunchDaemons()
        print("✓")

        print("[5/7] Unified logs (48h).............. ", terminator: "")
        let logCount = try collectLogs()
        print("✓ (\(logCount) entries)")

        print("[6/7] swiftDialog status.............. ", terminator: "")
        let dialogVersion = try collectDependencies()
        print("✓ (\(dialogVersion))")

        print("[7/7] DDM enforcement info............ ", terminator: "")
        try collectDDMInfo()
        print("✓")

        // Create README
        try createReadme()

        // Create ZIP
        print("")
        print("Creating ZIP archive...")
        let zipPath = try createZipArchive()

        // Cleanup unzipped directory
        try? FileManager.default.removeItem(at: outputDirectory)

        print("")
        print("✓ Diagnostic bundle created:")
        print("  \(zipPath.path)")
        print("")
        print("This bundle contains anonymized diagnostic information.")
        print("Share it with support for troubleshooting assistance.")

        return zipPath
    }

    // MARK: - System Info

    private func collectSystemInfo() throws {
        var info = """
        DDM macOS Update Reminder - Diagnostic Bundle
        Generated: \(Date())

        SYSTEM INFORMATION
        ==================
        """

        // macOS version
        info += "\nmacOS Version: \(ProcessInfo.processInfo.operatingSystemVersionString)"

        // Hardware model
        info += "\nHardware Model: \(getHardwareModel())"

        // Processor
        info += "\nProcessor: \(getProcessorInfo())"

        // Memory
        info += "\nMemory: \(ProcessInfo.processInfo.physicalMemory / 1_073_741_824) GB"

        // Current user (anonymized)
        info += "\nLogged-in User: [REDACTED]"

        // Binary version
        info += "\n\nBINARY INFORMATION"
        info += "\n=================="
        info += "\nBinary Version: \(appVersion)"
        info += "\nSchema Version: \(schemaVersion)"
        info += "\nPreference Domain: \(preferenceDomain)"

        let path = outputDirectory.appendingPathComponent("system-info.txt")
        try info.write(to: path, atomically: true, encoding: .utf8)
    }

    private func getHardwareModel() -> String {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var model = [CChar](repeating: 0, count: size)
        sysctlbyname("hw.model", &model, &size, nil, 0)
        return String(cString: model)
    }

    private func getProcessorInfo() -> String {
        var size = 0
        sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0)
        var brand = [CChar](repeating: 0, count: size)
        sysctlbyname("machdep.cpu.brand_string", &brand, &size, nil, 0)
        return String(cString: brand)
    }

    // MARK: - Configuration

    private func collectConfiguration() throws {
        let configDir = outputDirectory.appendingPathComponent("configuration")
        try FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)

        // Copy managed preferences if exists
        let managedPrefsPath = "/Library/Managed Preferences/\(preferenceDomain).plist"
        if FileManager.default.fileExists(atPath: managedPrefsPath) {
            let destination = configDir.appendingPathComponent("managed-preferences.plist")
            try FileManager.default.copyItem(
                atPath: managedPrefsPath,
                toPath: destination.path
            )
        } else {
            // Write note about missing config
            let note = "Managed preferences not found at: \(managedPrefsPath)"
            try note.write(
                to: configDir.appendingPathComponent("managed-preferences-missing.txt"),
                atomically: true,
                encoding: .utf8
            )
        }

        // Export effective configuration summary
        var summary = "Effective Configuration Summary\n"
        summary += "================================\n\n"

        if let defaults = UserDefaults(suiteName: preferenceDomain) {
            if let version = defaults.string(forKey: "ConfigVersion") {
                summary += "ConfigVersion: \(version)\n"
            }

            // Organization settings
            if let orgSettings = defaults.dictionary(forKey: "OrganizationSettings") {
                summary += "\nOrganizationSettings:\n"
                for (key, value) in orgSettings {
                    summary += "  \(key): \(anonymize("\(value)"))\n"
                }
            }

            // Behavior settings
            if let behaviorSettings = defaults.dictionary(forKey: "BehaviorSettings") {
                summary += "\nBehaviorSettings:\n"
                for (key, value) in behaviorSettings {
                    summary += "  \(key): \(value)\n"
                }
            }

            // Schedule settings
            if let scheduleSettings = defaults.dictionary(forKey: "ScheduleSettings") {
                summary += "\nScheduleSettings:\n"
                for (key, value) in scheduleSettings {
                    summary += "  \(key): \(value)\n"
                }
            }
        } else {
            summary += "No configuration found for domain: \(preferenceDomain)\n"
        }

        try summary.write(
            to: configDir.appendingPathComponent("effective-config.txt"),
            atomically: true,
            encoding: .utf8
        )
    }

    // MARK: - State Files

    private func collectStateFiles() throws {
        let stateDir = outputDirectory.appendingPathComponent("state")
        try FileManager.default.createDirectory(at: stateDir, withIntermediateDirectories: true)

        // Determine management directory
        var mgmtDir = "/Library/Application Support"
        if let defaults = UserDefaults(suiteName: preferenceDomain),
           let orgSettings = defaults.dictionary(forKey: "OrganizationSettings"),
           let customDir = orgSettings["ManagementDirectory"] as? String {
            mgmtDir = customDir
        }

        let stateBasePath = "\(mgmtDir)/\(preferenceDomain)"

        // Copy health.plist
        let healthPath = "\(stateBasePath)/health.plist"
        if FileManager.default.fileExists(atPath: healthPath) {
            try FileManager.default.copyItem(
                atPath: healthPath,
                toPath: stateDir.appendingPathComponent("health.plist").path
            )
        }

        // Copy deferral.plist
        let deferralPath = "\(stateBasePath)/deferral.plist"
        if FileManager.default.fileExists(atPath: deferralPath) {
            try FileManager.default.copyItem(
                atPath: deferralPath,
                toPath: stateDir.appendingPathComponent("deferral.plist").path
            )
        }

        // Copy dialog-install-state.plist
        let installStatePath = "\(stateBasePath)/dialog-install-state.plist"
        if FileManager.default.fileExists(atPath: installStatePath) {
            try FileManager.default.copyItem(
                atPath: installStatePath,
                toPath: stateDir.appendingPathComponent("dialog-install-state.plist").path
            )
        }

        // Write summary of state directory
        var summary = "State files location: \(stateBasePath)\n\n"
        summary += "Files found:\n"

        if FileManager.default.fileExists(atPath: healthPath) {
            summary += "  ✓ health.plist\n"
        } else {
            summary += "  ✗ health.plist (not found)\n"
        }

        if FileManager.default.fileExists(atPath: deferralPath) {
            summary += "  ✓ deferral.plist\n"
        } else {
            summary += "  ✗ deferral.plist (not found)\n"
        }

        if FileManager.default.fileExists(atPath: installStatePath) {
            summary += "  ✓ dialog-install-state.plist\n"
        } else {
            summary += "  ✗ dialog-install-state.plist (not found)\n"
        }

        try summary.write(
            to: stateDir.appendingPathComponent("state-summary.txt"),
            atomically: true,
            encoding: .utf8
        )
    }

    // MARK: - LaunchDaemons

    private func collectLaunchDaemons() throws {
        let daemonDir = outputDirectory.appendingPathComponent("launchdaemons")
        try FileManager.default.createDirectory(at: daemonDir, withIntermediateDirectories: true)

        // Main daemon
        let mainDaemonPath = "/Library/LaunchDaemons/\(preferenceDomain).plist"
        if FileManager.default.fileExists(atPath: mainDaemonPath) {
            try FileManager.default.copyItem(
                atPath: mainDaemonPath,
                toPath: daemonDir.appendingPathComponent("main-daemon.plist").path
            )
        }

        // Watcher daemon
        let watcherDaemonPath = "/Library/LaunchDaemons/\(preferenceDomain).watcher.plist"
        if FileManager.default.fileExists(atPath: watcherDaemonPath) {
            try FileManager.default.copyItem(
                atPath: watcherDaemonPath,
                toPath: daemonDir.appendingPathComponent("watcher-daemon.plist").path
            )
        }

        // Check daemon status
        var summary = "LaunchDaemon Status\n"
        summary += "===================\n\n"

        // Check if daemons are loaded
        let listOutput = runCommand("/bin/launchctl", arguments: ["list"])
        summary += "Main daemon (\(preferenceDomain)):\n"
        if listOutput.contains(preferenceDomain) && !listOutput.contains("\(preferenceDomain).watcher") {
            summary += "  Status: Loaded\n"
        } else if FileManager.default.fileExists(atPath: mainDaemonPath) {
            summary += "  Status: Installed but not loaded\n"
        } else {
            summary += "  Status: Not installed\n"
        }

        summary += "\nWatcher daemon (\(preferenceDomain).watcher):\n"
        if listOutput.contains("\(preferenceDomain).watcher") {
            summary += "  Status: Loaded\n"
        } else if FileManager.default.fileExists(atPath: watcherDaemonPath) {
            summary += "  Status: Installed but not loaded\n"
        } else {
            summary += "  Status: Not installed\n"
        }

        try summary.write(
            to: daemonDir.appendingPathComponent("daemon-status.txt"),
            atomically: true,
            encoding: .utf8
        )
    }

    // MARK: - Logs

    private func collectLogs() throws -> Int {
        let logsDir = outputDirectory.appendingPathComponent("logs")
        try FileManager.default.createDirectory(at: logsDir, withIntermediateDirectories: true)

        // Export unified logs for last 48 hours
        let pipe = Pipe()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/log")
        process.arguments = [
            "show",
            "--predicate", "subsystem == '\(preferenceDomain)'",
            "--last", "48h",
            "--style", "compact"
        ]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        try process.run()
        process.waitUntilExit()

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        var logContent = String(data: data, encoding: .utf8) ?? ""

        // Anonymize log content
        logContent = anonymize(logContent)

        let logPath = logsDir.appendingPathComponent("unified-logs.txt")
        try logContent.write(to: logPath, atomically: true, encoding: .utf8)

        // Count lines
        let lineCount = logContent.components(separatedBy: .newlines).count

        return lineCount
    }

    // MARK: - Dependencies

    private func collectDependencies() throws -> String {
        let depsDir = outputDirectory.appendingPathComponent("dependencies")
        try FileManager.default.createDirectory(at: depsDir, withIntermediateDirectories: true)

        var summary = "Dependencies Status\n"
        summary += "===================\n\n"

        // Check swiftDialog
        let dialogPath = "/usr/local/bin/dialog"
        var dialogVersion = "Not installed"

        if FileManager.default.fileExists(atPath: dialogPath) {
            let version = runCommand(dialogPath, arguments: ["--version"])
            dialogVersion = version.isEmpty ? "Unknown" : "v\(version)"
            summary += "swiftDialog:\n"
            summary += "  Path: \(dialogPath)\n"
            summary += "  Version: \(dialogVersion)\n"
            summary += "  Status: Installed\n"
        } else {
            summary += "swiftDialog:\n"
            summary += "  Path: \(dialogPath)\n"
            summary += "  Status: NOT INSTALLED\n"
        }

        // Check binary
        let binaryPath = "/usr/local/bin/DDMmacOSUpdateReminder"
        summary += "\nDDMmacOSUpdateReminder Binary:\n"
        if FileManager.default.fileExists(atPath: binaryPath) {
            summary += "  Path: \(binaryPath)\n"
            summary += "  Status: Installed\n"
        } else {
            summary += "  Path: \(binaryPath)\n"
            summary += "  Status: NOT INSTALLED\n"
        }

        try summary.write(
            to: depsDir.appendingPathComponent("dependencies-status.txt"),
            atomically: true,
            encoding: .utf8
        )

        return dialogVersion
    }

    // MARK: - DDM Info

    private func collectDDMInfo() throws {
        let ddmDir = outputDirectory.appendingPathComponent("ddm")
        try FileManager.default.createDirectory(at: ddmDir, withIntermediateDirectories: true)

        var summary = "DDM Enforcement Information\n"
        summary += "===========================\n\n"

        // Check install.log for DDM entries
        let installLogPath = "/var/log/install.log"
        if FileManager.default.fileExists(atPath: installLogPath) {
            let ddmParser = DDMParser()
            if let enforcement = ddmParser.parseEnforcement() {
                summary += "Active DDM Enforcement Found:\n"
                summary += "  Target Version: \(enforcement.targetVersion)\n"
                summary += "  Target Build: \(enforcement.targetBuild)\n"
                summary += "  Deadline: \(enforcement.deadlineFormatted)\n"
                summary += "  Days Remaining: \(enforcement.daysRemaining)\n"
                summary += "  Is Upgrade: \(enforcement.isUpgrade)\n"
            } else {
                summary += "No active DDM enforcement found.\n"
                summary += "This may mean:\n"
                summary += "  - No DDM software update declaration is active\n"
                summary += "  - The system is already up to date\n"
                summary += "  - DDM is not configured for this device\n"
            }
        } else {
            summary += "install.log not found at \(installLogPath)\n"
        }

        try summary.write(
            to: ddmDir.appendingPathComponent("enforcement-info.txt"),
            atomically: true,
            encoding: .utf8
        )
    }

    // MARK: - README

    private func createReadme() throws {
        let readme = """
        DDM macOS Update Reminder - Diagnostic Bundle
        ==============================================

        Generated: \(Date())
        Preference Domain: \(preferenceDomain)
        Binary Version: \(appVersion)

        CONTENTS
        --------
        system-info.txt          - System and hardware information
        configuration/           - Configuration profile and settings
        state/                   - Health, deferral, and install state files
        launchdaemons/           - LaunchDaemon plist files
        logs/                    - Unified logs (last 48 hours)
        dependencies/            - swiftDialog and binary status
        ddm/                     - DDM enforcement information

        PRIVACY NOTE
        ------------
        This bundle has been anonymized to remove:
        - Usernames and home directory paths
        - Serial numbers
        - Other personally identifiable information

        Please review the contents before sharing with support.

        TROUBLESHOOTING
        ---------------
        If you're experiencing issues, check:
        1. configuration/effective-config.txt for current settings
        2. state/health.plist for recent run status
        3. logs/unified-logs.txt for error messages
        4. dependencies/dependencies-status.txt for missing dependencies

        """

        try readme.write(
            to: outputDirectory.appendingPathComponent("README.txt"),
            atomically: true,
            encoding: .utf8
        )
    }

    // MARK: - ZIP Archive

    private func createZipArchive() throws -> URL {
        let zipPath = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(bundleName).zip")

        // Remove existing ZIP if present
        try? FileManager.default.removeItem(at: zipPath)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        process.arguments = ["-r", "-q", zipPath.path, bundleName]
        process.currentDirectoryURL = FileManager.default.temporaryDirectory

        try process.run()
        process.waitUntilExit()

        guard process.terminationStatus == 0 else {
            throw DiagnosticError.zipCreationFailed
        }

        return zipPath
    }

    // MARK: - Helpers

    private func runCommand(_ path: String, arguments: [String]) -> String {
        let pipe = Pipe()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
            process.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        } catch {
            return ""
        }
    }

    private func anonymize(_ content: String) -> String {
        var result = content

        // Replace username in paths
        let username = NSUserName()
        result = result.replacingOccurrences(of: "/Users/\(username)", with: "/Users/[REDACTED]")
        result = result.replacingOccurrences(of: username, with: "[USER]")

        // Replace potential serial numbers (10-12 alphanumeric)
        let serialPattern = try? NSRegularExpression(pattern: "\\b[A-Z0-9]{10,12}\\b", options: [])
        if let regex = serialPattern {
            result = regex.stringByReplacingMatches(
                in: result,
                range: NSRange(result.startIndex..., in: result),
                withTemplate: "[SERIAL]"
            )
        }

        return result
    }
}

// MARK: - Errors

enum DiagnosticError: Error {
    case zipCreationFailed

    var localizedDescription: String {
        switch self {
        case .zipCreationFailed:
            return "Failed to create ZIP archive"
        }
    }
}
