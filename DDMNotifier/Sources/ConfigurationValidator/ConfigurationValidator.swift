//
//  ConfigurationValidator.swift
//  DDMmacOSUpdateReminder
//
//  Validates configuration profiles before deployment
//
//  Copyright (c) 2025 MacJediWizard. MIT License.
//

import Foundation

// MARK: - Validation Result

struct ValidationResult {
    enum Severity: String {
        case info = "INFO"
        case warning = "WARNING"
        case error = "ERROR"
    }

    let check: String
    let passed: Bool
    let severity: Severity
    let message: String
    let details: [String]

    init(_ severity: Severity, _ check: String, _ passed: Bool, _ message: String, _ details: [String] = []) {
        self.severity = severity
        self.check = check
        self.passed = passed
        self.message = message
        self.details = details
    }
}

// MARK: - Validation Summary

struct ValidationSummary {
    let passed: Int
    let warnings: Int
    let errors: Int
    let ready: Bool

    var exitCode: Int32 {
        if errors > 0 { return 2 }
        if warnings > 0 { return 1 }
        return 0
    }
}

// MARK: - Configuration Validator

final class ConfigurationValidator {
    private let preferenceDomain: String
    private var results: [ValidationResult] = []
    private var verbose: Bool = false
    private var jsonOutput: Bool = false

    init(preferenceDomain: String) {
        self.preferenceDomain = preferenceDomain
    }

    // MARK: - Validate

    func validate(verbose: Bool = false, jsonOutput: Bool = false) -> (summary: ValidationSummary, results: [ValidationResult]) {
        self.verbose = verbose
        self.jsonOutput = jsonOutput
        results = []

        // Run all validation checks
        validateProfileExists()
        validateRequiredKeys()
        validateSchemaVersion()
        validateBehaviorSettings()
        validateDeferralSettings()
        validateScheduleSettings()
        validateBrandingSettings()
        validateSupportSettings()
        validateDialogContent()
        validateDependencies()

        // Calculate summary
        let passed = results.filter { $0.passed }.count
        let warnings = results.filter { !$0.passed && $0.severity == .warning }.count
        let errors = results.filter { !$0.passed && $0.severity == .error }.count
        let ready = errors == 0

        let summary = ValidationSummary(passed: passed, warnings: warnings, errors: errors, ready: ready)

        return (summary, results)
    }

    // MARK: - Print Results

    func printResults(summary: ValidationSummary, results: [ValidationResult]) {
        if jsonOutput {
            printJSONResults(summary: summary, results: results)
            return
        }

        print("DDM macOS Update Reminder - Configuration Validation")
        print("=====================================================")
        print("")

        // Group results by category
        var currentCategory = ""

        for result in results {
            let category = extractCategory(from: result.check)
            if category != currentCategory {
                currentCategory = category
                print("\(category.uppercased())")
                print(String(repeating: "-", count: min(category.count + 10, 50)))
            }

            let icon = result.passed ? "✓" : (result.severity == .error ? "✗" : "⚠")
            print("\(icon) \(result.check): \(result.message)")

            if verbose {
                for detail in result.details {
                    print("  └─ \(detail)")
                }
            }
        }

        // Summary
        print("")
        print("SUMMARY")
        print("-------")
        print("Checks passed: \(summary.passed)")
        print("Warnings: \(summary.warnings)")
        print("Errors: \(summary.errors)")
        print("")

        if summary.errors > 0 {
            print("✗ NOT READY FOR DEPLOYMENT")
            print("")
            print("ERRORS:")
            for result in results where !result.passed && result.severity == .error {
                print("  • \(result.check): \(result.message)")
            }
        } else if summary.warnings > 0 {
            print("⚠ READY FOR DEPLOYMENT (with warnings)")
            print("")
            print("WARNINGS:")
            for result in results where !result.passed && result.severity == .warning {
                print("  • \(result.check): \(result.message)")
            }
        } else {
            print("✓ READY FOR DEPLOYMENT")
        }
    }

    private func printJSONResults(summary: ValidationSummary, results: [ValidationResult]) {
        let json: [String: Any] = [
            "timestamp": ISO8601DateFormatter().string(from: Date()),
            "domain": preferenceDomain,
            "binaryVersion": appVersion,
            "summary": [
                "passed": summary.passed,
                "warnings": summary.warnings,
                "errors": summary.errors,
                "ready": summary.ready
            ],
            "results": results.map { result in
                [
                    "check": result.check,
                    "passed": result.passed,
                    "severity": result.severity.rawValue.lowercased(),
                    "message": result.message,
                    "details": result.details
                ]
            }
        ]

        if let jsonData = try? JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys]),
           let jsonString = String(data: jsonData, encoding: .utf8) {
            print(jsonString)
        }
    }

    private func extractCategory(from check: String) -> String {
        if check.contains("Profile") { return "Configuration Profile" }
        if check.contains("Schema") || check.contains("Config") { return "Configuration Profile" }
        if check.contains("Behavior") || check.contains("Meeting") || check.contains("Camera") || check.contains("Focus") { return "Behavior Settings" }
        if check.contains("Deferral") { return "Deferral Settings" }
        if check.contains("Schedule") || check.contains("Time") { return "Schedule Settings" }
        if check.contains("Icon") || check.contains("Banner") || check.contains("Window") { return "Branding Settings" }
        if check.contains("Support") { return "Support Settings" }
        if check.contains("Dialog") || check.contains("Template") { return "Dialog Content" }
        if check.contains("swiftDialog") || check.contains("Binary") || check.contains("Directory") { return "Dependencies" }
        return "General"
    }

    // MARK: - Validation Methods

    private func addResult(_ severity: ValidationResult.Severity, _ check: String, _ passed: Bool, _ message: String, _ details: [String] = []) {
        results.append(ValidationResult(severity, check, passed, message, details))
    }

    private func validateProfileExists() {
        let path = "/Library/Managed Preferences/\(preferenceDomain).plist"
        if FileManager.default.fileExists(atPath: path) {
            addResult(.info, "Profile exists", true, "Found at \(path)")
        } else {
            addResult(.error, "Profile exists", false, "No managed preferences at \(path)")
        }
    }

    private func validateRequiredKeys() {
        guard let defaults = UserDefaults(suiteName: preferenceDomain) else {
            addResult(.error, "ConfigVersion", false, "Cannot read preferences")
            return
        }

        // Check ConfigVersion
        if let version = defaults.string(forKey: "ConfigVersion"), !version.isEmpty {
            addResult(.info, "ConfigVersion", true, version)
        } else {
            addResult(.error, "ConfigVersion", false, "Missing required ConfigVersion key")
        }
    }

    private func validateSchemaVersion() {
        guard let defaults = UserDefaults(suiteName: preferenceDomain),
              let configVersion = defaults.string(forKey: "ConfigVersion") else {
            return
        }

        let configMajor = configVersion.split(separator: ".").first ?? ""
        let schemaMajor = schemaVersion.split(separator: ".").first ?? ""

        if configMajor == schemaMajor {
            addResult(.info, "Schema compatibility", true, "Config \(configVersion) compatible with binary \(schemaVersion)")
        } else {
            addResult(.warning, "Schema compatibility", false, "Config \(configVersion) may not be compatible with binary \(schemaVersion)")
        }
    }

    private func validateBehaviorSettings() {
        guard let defaults = UserDefaults(suiteName: preferenceDomain),
              let dict = defaults.dictionary(forKey: "BehaviorSettings") else {
            addResult(.warning, "BehaviorSettings", false, "Using defaults (no custom settings)")
            return
        }

        // Check each setting
        if let days = dict["DaysBeforeDeadlineDisplayReminder"] as? Int {
            if days >= 1 && days <= 30 {
                addResult(.info, "DaysBeforeDeadlineDisplayReminder", true, "\(days) (valid: 1-30)")
            } else {
                addResult(.warning, "DaysBeforeDeadlineDisplayReminder", false, "\(days) out of range, will be clamped")
            }
        }

        if let randomDelay = dict["RandomDelayMaxSeconds"] as? Int {
            if randomDelay == 0 {
                addResult(.warning, "RandomDelayMaxSeconds", false, "Value is 0 - all machines trigger simultaneously")
            } else {
                addResult(.info, "RandomDelayMaxSeconds", true, "\(randomDelay) seconds")
            }
        }

        // Check new camera/focus settings
        if let detectCamera = dict["DetectCameraInUse"] as? Bool {
            addResult(.info, "DetectCameraInUse", true, detectCamera ? "Enabled" : "Disabled")
        }

        if let respectFocus = dict["RespectFocusMode"] as? Bool {
            addResult(.info, "RespectFocusMode", true, respectFocus ? "Enabled" : "Disabled")
        }
    }

    private func validateDeferralSettings() {
        guard let defaults = UserDefaults(suiteName: preferenceDomain),
              let dict = defaults.dictionary(forKey: "DeferralSettings") else {
            addResult(.warning, "DeferralSettings", false, "Using defaults")
            return
        }

        // Check exhausted behavior
        if let behavior = dict["ExhaustedBehavior"] as? String {
            let valid = ["NoRemindButton", "AutoOpenUpdate"]
            if valid.contains(behavior) {
                addResult(.info, "ExhaustedBehavior", true, behavior)
            } else {
                addResult(.error, "ExhaustedBehavior", false, "'\(behavior)' invalid - must be NoRemindButton or AutoOpenUpdate")
            }
        }

        // Check deferral schedule
        if let schedule = dict["DeferralSchedule"] as? [[String: Any]] {
            if schedule.isEmpty {
                addResult(.warning, "DeferralSchedule", false, "Empty schedule - using defaults")
            } else {
                // Check for logical progression
                var previousDays = Int.max
                var isDescending = true
                for entry in schedule {
                    if let days = entry["DaysRemaining"] as? Int {
                        if days >= previousDays {
                            isDescending = false
                        }
                        previousDays = days
                    }
                }

                if isDescending {
                    addResult(.info, "DeferralSchedule", true, "\(schedule.count) entries (logical progression)")
                } else {
                    addResult(.warning, "DeferralSchedule", false, "Schedule not in descending order by days")
                }
            }
        }
    }

    private func validateScheduleSettings() {
        guard let defaults = UserDefaults(suiteName: preferenceDomain),
              let dict = defaults.dictionary(forKey: "ScheduleSettings") else {
            addResult(.warning, "ScheduleSettings", false, "Using defaults (09:00, 14:00)")
            return
        }

        if let times = dict["LaunchDaemonTimes"] as? [[String: Any]] {
            var validTimes = 0

            for time in times {
                if let hour = time["Hour"] as? Int, let minute = time["Minute"] as? Int {
                    if hour >= 0 && hour <= 23 && minute >= 0 && minute <= 59 {
                        validTimes += 1
                    }
                }
            }

            if validTimes > 0 {
                addResult(.info, "LaunchDaemonTimes", true, "\(validTimes) valid times configured")
            } else {
                addResult(.error, "LaunchDaemonTimes", false, "No valid times configured")
            }
        }
    }

    private func validateBrandingSettings() {
        guard let defaults = UserDefaults(suiteName: preferenceDomain),
              let dict = defaults.dictionary(forKey: "BrandingSettings") else {
            addResult(.info, "BrandingSettings", true, "Using defaults")
            return
        }

        // Check icon URL
        if let iconURL = dict["OverlayIconURL"] as? String, !iconURL.isEmpty {
            validateURL(iconURL, name: "OverlayIconURL")
        }

        // Check banner URL
        if let bannerURL = dict["BannerImageURL"] as? String, !bannerURL.isEmpty {
            validateURL(bannerURL, name: "BannerImageURL")
        }

        // Check window position
        if let position = dict["WindowPosition"] as? String {
            let valid = ["center", "topleft", "topright", "bottomleft", "bottomright"]
            if valid.contains(position) {
                addResult(.info, "WindowPosition", true, position)
            } else {
                addResult(.error, "WindowPosition", false, "'\(position)' invalid")
            }
        }
    }

    private func validateURL(_ urlString: String, name: String) {
        guard let url = URL(string: urlString),
              let scheme = url.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              let host = url.host, !host.isEmpty else {
            addResult(.error, name, false, "Invalid URL format: \(urlString)")
            return
        }

        // Check for dangerous characters
        let dangerousChars = CharacterSet(charactersIn: ";|&`$(){}[]<>\\'\"\n\r")
        if urlString.rangeOfCharacter(from: dangerousChars) != nil {
            addResult(.error, name, false, "URL contains dangerous characters")
            return
        }

        // Try to reach the URL
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        request.timeoutInterval = 10

        let semaphore = DispatchSemaphore(value: 0)
        var statusCode: Int?
        var contentType: String?

        URLSession.shared.dataTask(with: request) { _, response, _ in
            if let httpResponse = response as? HTTPURLResponse {
                statusCode = httpResponse.statusCode
                contentType = httpResponse.value(forHTTPHeaderField: "Content-Type")
            }
            semaphore.signal()
        }.resume()

        _ = semaphore.wait(timeout: .now() + 15)

        if let code = statusCode {
            if code == 200 {
                var details = ["Status: \(code) OK"]
                if let type = contentType {
                    details.append("Type: \(type)")
                }
                addResult(.info, name, true, urlString, details)
            } else {
                addResult(.warning, name, false, "HTTP \(code) - \(urlString)")
            }
        } else {
            addResult(.warning, name, false, "Could not reach URL (timeout or network error)")
        }
    }

    private func validateSupportSettings() {
        guard let defaults = UserDefaults(suiteName: preferenceDomain),
              let dict = defaults.dictionary(forKey: "SupportSettings") else {
            addResult(.warning, "SupportSettings", false, "Using defaults")
            return
        }

        if let teamName = dict["TeamName"] as? String, !teamName.isEmpty {
            addResult(.info, "SupportTeamName", true, teamName)
        }

        if let website = dict["Website"] as? String, !website.isEmpty {
            validateURL(website, name: "SupportWebsite")
        }
    }

    private func validateDialogContent() {
        guard let defaults = UserDefaults(suiteName: preferenceDomain),
              let dict = defaults.dictionary(forKey: "DialogContent") else {
            addResult(.info, "DialogContent", true, "Using defaults")
            return
        }

        // Check for progressive messages
        if let progressive = dict["ProgressiveMessages"] as? [String: Any] {
            if let enabled = progressive["Enabled"] as? Bool, enabled {
                addResult(.info, "ProgressiveMessages", true, "Enabled")
            }
        }

        // Check templates for valid placeholders
        if let template = dict["MessageTemplate"] as? String {
            // Count placeholders like {variableName}
            let pattern = try? NSRegularExpression(pattern: "\\{[a-zA-Z]+\\}", options: [])
            let placeholderCount = pattern?.numberOfMatches(
                in: template,
                range: NSRange(template.startIndex..., in: template)
            ) ?? 0
            addResult(.info, "MessageTemplate", true, "Valid (\(placeholderCount) placeholders)")
        }
    }

    private func validateDependencies() {
        // Check swiftDialog
        let dialogPath = "/usr/local/bin/dialog"
        if FileManager.default.fileExists(atPath: dialogPath) {
            let version = runCommand(dialogPath, arguments: ["--version"])
            let minVersion = "2.4.0"

            if isVersionSufficient(installed: version, minimum: minVersion) {
                addResult(.info, "swiftDialog", true, "v\(version) >= \(minVersion)")
            } else {
                addResult(.error, "swiftDialog", false, "v\(version) < minimum \(minVersion)")
            }
        } else {
            addResult(.warning, "swiftDialog", false, "Not installed (will be auto-installed if enabled)")
        }

        // Check binary
        let binaryPath = "/usr/local/bin/DDMmacOSUpdateReminder"
        if FileManager.default.fileExists(atPath: binaryPath) {
            addResult(.info, "Binary installed", true, binaryPath)
        } else {
            addResult(.warning, "Binary installed", false, "Binary not at \(binaryPath)")
        }

        // Check management directory
        if let defaults = UserDefaults(suiteName: preferenceDomain),
           let orgSettings = defaults.dictionary(forKey: "OrganizationSettings"),
           let mgmtDir = orgSettings["ManagementDirectory"] as? String {
            if FileManager.default.fileExists(atPath: mgmtDir) {
                addResult(.info, "ManagementDirectory", true, "\(mgmtDir) exists")
            } else {
                addResult(.warning, "ManagementDirectory", false, "\(mgmtDir) does not exist (will be created)")
            }
        }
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

    private func isVersionSufficient(installed: String, minimum: String) -> Bool {
        let installedParts = installed.split(separator: ".").compactMap { Int($0) }
        let minimumParts = minimum.split(separator: ".").compactMap { Int($0) }

        let maxLength = max(installedParts.count, minimumParts.count)
        var installed = installedParts
        var minimum = minimumParts

        while installed.count < maxLength { installed.append(0) }
        while minimum.count < maxLength { minimum.append(0) }

        for i in 0..<maxLength {
            if installed[i] > minimum[i] { return true }
            if installed[i] < minimum[i] { return false }
        }
        return true
    }
}
