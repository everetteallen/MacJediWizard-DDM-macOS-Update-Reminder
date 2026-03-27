//
//  main.swift
//  DDMmacOSUpdateReminder
//
//  A Swift binary that provides configurable end-user notifications
//  for Apple's Declarative Device Management enforced macOS updates.
//
//  Copyright (c) 2025 MacJediWizard. MIT License.
//

import Foundation
import AVFoundation

// MARK: - Version Info
let appVersion = "1.7.0"
let appName = "DDMmacOSUpdateReminder"
let schemaVersion = "1.7.0"  // Expected configuration schema version

// MARK: - Main Entry Point

func main() {
    // Parse command-line arguments
    let arguments = CommandLine.arguments
    var preferenceDomain: String?
    var runSetup = false
    var testMode = false
    var debugMode = false
    var syncCheckMode = false
    var generateDiagnostics = false
    var validateConfig = false
    var verboseOutput = false
    var jsonOutput = false
    var csvOutput = false
    var troubleshootMode = false
    var fleetSummaryMode = false

    var i = 1
    while i < arguments.count {
        let arg = arguments[i]

        switch arg {
        case "--version", "-v":
            print("\(appName) version \(appVersion)")
            exit(0)

        case "--help", "-h":
            printUsage()
            exit(0)

        case "--domain":
            if i + 1 < arguments.count {
                i += 1
                preferenceDomain = arguments[i]
            } else {
                Logger.shared.error("--domain requires a preference domain argument")
                exit(1)
            }

        case "--setup":
            runSetup = true

        case "--test":
            testMode = true

        case "--debug":
            debugMode = true

        case "--sync-check":
            syncCheckMode = true

        case "--generate-diagnostics":
            generateDiagnostics = true

        case "--validate-config":
            validateConfig = true

        case "--verbose":
            verboseOutput = true

        case "--json":
            jsonOutput = true

        case "--troubleshoot":
            troubleshootMode = true

        case "--fleet-summary":
            fleetSummaryMode = true

        case "--csv":
            csvOutput = true

        default:
            Logger.shared.error("Unknown argument: \(arg)")
            printUsage()
            exit(1)
        }

        i += 1
    }

    // Validate required arguments
    guard let domain = preferenceDomain else {
        Logger.shared.error("Missing required --domain argument")
        printUsage()
        exit(1)
    }

    // Security: Validate preference domain format (reverse domain notation)
    // Allows alphanumeric, hyphens, and dots (e.g., com.your-org.app)
    let domainPattern = "^[a-zA-Z0-9-]+(\\.[a-zA-Z0-9-]+)+$"
    guard domain.range(of: domainPattern, options: .regularExpression) != nil else {
        Logger.shared.error("Invalid preference domain format. Must be reverse domain notation (e.g., com.example.app)")
        exit(1)
    }

    // Handle diagnostic generation (doesn't require full initialization)
    if generateDiagnostics {
        do {
            let generator = DiagnosticGenerator(preferenceDomain: domain)
            _ = try generator.generate()
            exit(0)
        } catch {
            print("Error generating diagnostics: \(error.localizedDescription)")
            exit(1)
        }
    }

    // Handle config validation (doesn't require root)
    if validateConfig {
        let validator = ConfigurationValidator(preferenceDomain: domain)
        let (summary, results) = validator.validate(verbose: verboseOutput, jsonOutput: jsonOutput)
        validator.printResults(summary: summary, results: results)
        exit(summary.exitCode)
    }

    // Handle troubleshooting wizard (interactive mode)
    if troubleshootMode {
        // Try to load configuration for the wizard (optional)
        let config = try? Configuration.load(from: domain)
        let wizard = TroubleshootingWizard(domain: domain, configuration: config)
        wizard.run()
        exit(0)
    }

    // Handle fleet summary (doesn't require full initialization)
    if fleetSummaryMode {
        let config = try? Configuration.load(from: domain)
        let generator = FleetSummaryGenerator(preferenceDomain: domain, configuration: config)
        let summary = generator.generateLocalSummary()

        if jsonOutput {
            print(generator.generateJSONOutput(summary))
        } else if csvOutput {
            print(generator.generateCSVOutput(summary))
        } else {
            generator.printConsoleSummary(summary)
        }
        exit(0)
    }

    // Initialize logger with the preference domain as subsystem
    Logger.shared.configure(subsystem: domain)

    Logger.shared.info("Starting \(appName) v\(appVersion)")
    Logger.shared.info("Preference domain: \(domain)")

    // Run the application
    let app = DDMUpdateReminderApp(
        preferenceDomain: domain,
        setupMode: runSetup,
        testMode: testMode,
        debugMode: debugMode,
        syncCheckMode: syncCheckMode
    )

    let exitCode = app.run()
    exit(exitCode)
}

// MARK: - Usage

func printUsage() {
    print("""
    Usage: \(appName) --domain <preference.domain> [options]

    Required:
      --domain <domain>    Preference domain for managed preferences
                          (e.g., com.yourorg.ddmmacosupdatereminder)

    Options:
      --setup              Create/update LaunchDaemons and exit
      --sync-check         Check if LaunchDaemon schedule needs updating
      --test               Run in test mode (show dialog regardless of DDM state)
      --debug              Skip root check (for Xcode testing only)
      --version, -v        Print version and exit
      --help, -h           Print this help message

    Diagnostics & Validation:
      --generate-diagnostics  Generate diagnostic bundle for troubleshooting
      --validate-config       Validate configuration profile
      --troubleshoot          Interactive troubleshooting wizard
      --verbose               Show detailed validation output
      --json                  Output results as JSON

    Reporting:
      --fleet-summary      Generate fleet health summary report
      --csv                Output fleet summary as CSV (use with --fleet-summary)

    Examples:
      \(appName) --domain com.yourorg.ddmmacosupdatereminder
      \(appName) --domain com.yourorg.ddmmacosupdatereminder --setup
      \(appName) --domain com.yourorg.ddmmacosupdatereminder --sync-check
      \(appName) --domain com.yourorg.ddmmacosupdatereminder --test
      \(appName) --domain com.yourorg.ddmmacosupdatereminder --validate-config
      \(appName) --domain com.yourorg.ddmmacosupdatereminder --generate-diagnostics
      \(appName) --domain com.yourorg.ddmmacosupdatereminder --troubleshoot
      \(appName) --domain com.yourorg.ddmmacosupdatereminder --fleet-summary
      \(appName) --domain com.yourorg.ddmmacosupdatereminder --fleet-summary --json
      \(appName) --domain com.yourorg.ddmmacosupdatereminder --fleet-summary --csv
    """)
}

// MARK: - Application Class

final class DDMUpdateReminderApp {
    let preferenceDomain: String
    let setupMode: Bool
    let testMode: Bool
    let debugMode: Bool
    let syncCheckMode: Bool

    private var configuration: Configuration?
    private var healthReporter: HealthReporter?

    init(preferenceDomain: String, setupMode: Bool, testMode: Bool, debugMode: Bool, syncCheckMode: Bool) {
        self.preferenceDomain = preferenceDomain
        self.setupMode = setupMode
        self.testMode = testMode
        self.debugMode = debugMode
        self.syncCheckMode = syncCheckMode
    }

    func run() -> Int32 {
        // Preflight checks
        guard performPreflightChecks() else {
            return 1
        }

        // Load configuration
        let configLoaded = loadConfiguration()

        // Initialize health reporter (after config attempt, so we can report config errors)
        // Skip in debug mode - can't write to /Library without root
        if let config = configuration, !debugMode {
            healthReporter = HealthReporter(
                preferenceDomain: preferenceDomain,
                configuration: config
            )
        } else if debugMode {
            Logger.shared.preflight("Debug mode: skipping health reporter initialization")
        }

        guard configLoaded else {
            return 1
        }

        // Setup mode - create/update LaunchDaemons and exit
        if setupMode {
            return performSetup()
        }

        // Sync check mode - check if schedule needs updating and exit
        if syncCheckMode {
            return performSyncCheck()
        }

        // Normal operation
        return performReminder()
    }

    // MARK: - Preflight Checks

    private func performPreflightChecks() -> Bool {
        Logger.shared.preflight("Running preflight checks")

        // Check running as root (skip in debug mode)
        if debugMode {
            Logger.shared.preflight("Debug mode: skipping root check")
        } else {
            guard getuid() == 0 else {
                Logger.shared.error("Must be run as root")
                return false
            }
            Logger.shared.preflight("Running as root: OK")
        }

        // Check for logged-in user
        let loggedInUser = getLoggedInUser()
        guard !loggedInUser.isEmpty && loggedInUser != "loginwindow" else {
            Logger.shared.error("No logged-in user found")
            return false
        }
        Logger.shared.preflight("Logged-in user: \(loggedInUser)")

        Logger.shared.preflight("Preflight checks complete")
        return true
    }

    // MARK: - Configuration

    private func loadConfiguration() -> Bool {
        Logger.shared.config("Loading configuration from: \(preferenceDomain)")

        do {
            let config = try Configuration.load(from: preferenceDomain)
            configuration = config

            // Configure logger with verbose logging setting
            Logger.shared.configure(
                subsystem: preferenceDomain,
                verboseLogging: config.advancedSettings.verboseLogging
            )

            Logger.shared.config("Configuration loaded successfully")
            Logger.shared.config("Config version: \(config.configVersion)")
            Logger.shared.config("Binary version: \(appVersion), Schema version: \(schemaVersion)")

            // Check for version mismatch (warning only, non-blocking)
            let configMajor = config.configVersion.split(separator: ".").first ?? ""
            let schemaMajor = schemaVersion.split(separator: ".").first ?? ""
            if configMajor != schemaMajor {
                Logger.shared.warning("Configuration major version mismatch: config=\(config.configVersion) schema=\(schemaVersion)")
            }

            // Log full configuration dump in verbose mode
            Logger.shared.verbose("Organization: \(config.organizationSettings.organizationName)", category: .config)
            Logger.shared.verbose("ManagementDirectory: \(config.organizationSettings.managementDirectory)", category: .config)
            Logger.shared.verbose("TestMode: \(config.advancedSettings.testMode)", category: .config)

            // Initialize audit logger
            let auditDir = config.organizationSettings.managementDirectory
            let auditEnabled = config.healthSettings.enableAuditLogging
            AuditLogger.shared.configure(
                directory: auditDir,
                domain: preferenceDomain,
                enabled: auditEnabled,
                maxSize: Int64(config.healthSettings.maxAuditLogSize)
            )

            // Initialize webhook manager
            if let defaults = UserDefaults(suiteName: preferenceDomain) {
                WebhookManager.shared.configure(from: defaults)
            }

            return true
        } catch ConfigurationError.profileNotFound {
            Logger.shared.error("Configuration profile not found for domain: \(preferenceDomain)")
            writeConfigErrorToHealth(status: "ConfigMissing", error: "Configuration profile not found")
            return false
        } catch ConfigurationError.missingRequiredKey(let key) {
            Logger.shared.error("Missing required configuration key: \(key)")
            writeConfigErrorToHealth(status: "ConfigError", error: "Missing required key: \(key)")
            return false
        } catch {
            Logger.shared.error("Failed to load configuration: \(error.localizedDescription)")
            writeConfigErrorToHealth(status: "ConfigError", error: error.localizedDescription)
            return false
        }
    }

    /// Writes configuration errors directly to health file (before healthReporter is available)
    private func writeConfigErrorToHealth(status: String, error: String) {
        // Skip in debug mode - can't write to /Library without root
        if debugMode {
            Logger.shared.preflight("Debug mode: skipping health file write")
            return
        }

        // Use default path since configuration is not available when this is called
        // Note: If ManagementDirectory is customized, this error state won't appear in the custom location
        let directory = "/Library/Application Support/\(preferenceDomain)"
        let healthPath = "\(directory)/health.plist"
        let fileManager = FileManager.default

        // Create directory if needed
        if !fileManager.fileExists(atPath: directory) {
            do {
                try fileManager.createDirectory(
                    atPath: directory,
                    withIntermediateDirectories: true,
                    attributes: [.posixPermissions: 0o700]  // Security: Restrictive permissions until ownership set
                )
                try fileManager.setAttributes([
                    .ownerAccountName: "root",
                    .groupOwnerAccountName: "wheel"
                ], ofItemAtPath: directory)
            } catch {
                Logger.shared.error("Failed to create directory for health file: \(error.localizedDescription)")
                return
            }
        }

        // Create minimal health state dictionary
        let dateFormatter = ISO8601DateFormatter()
        let healthDict: [String: Any] = [
            "LastRunDate": dateFormatter.string(from: Date()),
            "LastRunStatus": status,
            "ConfigProfileDetected": false,
            "LastUserAction": "None",
            "ErrorLog": ["\(dateFormatter.string(from: Date())) - \(error)"]
        ]

        // Write plist
        do {
            let plistData = try PropertyListSerialization.data(
                fromPropertyList: healthDict,
                format: .xml,
                options: 0
            )
            try plistData.write(to: URL(fileURLWithPath: healthPath), options: .atomic)
            try fileManager.setAttributes([
                .posixPermissions: 0o644,
                .ownerAccountName: "root",
                .groupOwnerAccountName: "wheel"
            ], ofItemAtPath: healthPath)
        } catch {
            Logger.shared.error("Failed to write config error to health file: \(error.localizedDescription)")
        }
    }

    // MARK: - Setup Mode

    private func performSetup() -> Int32 {
        Logger.shared.info("Running in setup mode")

        guard let config = configuration else {
            Logger.shared.error("Configuration not loaded")
            return 1
        }

        let launchDaemonManager = LaunchDaemonManager(
            preferenceDomain: preferenceDomain,
            configuration: config
        )

        do {
            try launchDaemonManager.createOrUpdateLaunchDaemon()
            try launchDaemonManager.createOrUpdateWatcherDaemon()
            Logger.shared.info("LaunchDaemons created/updated successfully")
            return 0
        } catch {
            Logger.shared.error("Failed to create LaunchDaemon: \(error.localizedDescription)")
            return 1
        }
    }

    // MARK: - Sync Check Mode

    private func performSyncCheck() -> Int32 {
        Logger.shared.info("Running sync check mode")

        guard let config = configuration else {
            Logger.shared.error("Configuration not loaded")
            return 1
        }

        let launchDaemonManager = LaunchDaemonManager(
            preferenceDomain: preferenceDomain,
            configuration: config
        )

        // Check if schedule needs updating
        if launchDaemonManager.needsScheduleSync() {
            Logger.shared.info("Schedule mismatch detected - updating LaunchDaemon")
            do {
                try launchDaemonManager.createOrUpdateLaunchDaemon()
                Logger.shared.info("LaunchDaemon schedule synced successfully")
            } catch {
                Logger.shared.error("Failed to sync LaunchDaemon: \(error.localizedDescription)")
                return 1
            }
        } else {
            Logger.shared.info("Schedule is current - no update needed")
        }

        return 0
    }

    // MARK: - Reminder Flow
    // Issue #10: Full reminder logic extracted to ReminderOrchestrator.swift.
    // This method is now a thin dispatcher — easy to read, each step testable.
    private func performReminder() -> Int32 {
        guard let config = configuration else {
            Logger.shared.error("Configuration not loaded")
            return 1
        }

        let isTestMode = testMode || config.advancedSettings.testMode

        return ReminderOrchestrator(
            preferenceDomain: preferenceDomain,
            config:           config,
            isTestMode:       isTestMode,
            isDebugMode:      debugMode,
            healthReporter:   healthReporter
        ).run()
    }

    // MARK: - Helper Functions

    private func formatTestDeadline(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "EEE, dd-MMM-yyyy, h:mm a"
        var formatted = formatter.string(from: date)
        formatted = formatted.replacingOccurrences(of: " AM", with: " a.m.")
        formatted = formatted.replacingOccurrences(of: " PM", with: " p.m.")
        return formatted
    }

    private func getLoggedInUser() -> String {
        let pipe = Pipe()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/stat")
        process.arguments = ["-f%Su", "/dev/console"]
        process.standardOutput = pipe

        do {
            try process.run()
            process.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        } catch {
            Logger.shared.verbose("Failed to get logged-in user: \(error.localizedDescription)")
            return ""
        }
    }

    // BSI FIX (v1.6.0): Delegate to DDMParser which reads both
    // -productVersion AND -productVersionExtra so that Background Security
    // Improvement suffixes like "(a)" are included in the returned string.
    // This ensures enforcement.isUpdateRequired() receives the full version
    // "26.3.1 (a)" rather than just "26.3.1", preventing the false
    // "update needed" notification on BSI-patched devices.
    private func getInstalledMacOSVersion() -> String {
        DDMParser().getInstalledMacOSVersion()
    }

    // Note: hasActiveDisplayAssertions() and waitForMeetingToEnd() moved to MeetingDetector.swift
    // MeetingDetector now handles camera detection, Focus Mode, and display assertions

    // Note: applyRandomDelay(), openSoftwareUpdate(), and getInstalledMacOSVersion()
    // have moved to ReminderOrchestrator.swift (Issue #10).
}

// Run main
main()
