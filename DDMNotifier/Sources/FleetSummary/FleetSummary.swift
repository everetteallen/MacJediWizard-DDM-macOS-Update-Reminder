//
//  FleetSummary.swift
//  DDMmacOSUpdateReminder
//
//  Fleet health summary command for instant compliance visibility
//
//  Copyright (c) 2025 MacJediWizard. MIT License.
//

import Foundation

// MARK: - Fleet Summary Data Structures

struct AttentionItem: Codable {
    let severity: String  // "critical", "high", "medium", "low"
    let count: Int
    let description: String
}

struct FleetSummary: Codable {
    var generated: Date
    var dataSource: String  // "local", "jamf_api"
    var totalManaged: Int
    var upToDate: Int
    var pendingUpdate: Int
    var complianceRate: Double

    var byDaysRemaining: [String: Int]  // "14+", "7-14", "3-7", "1-2", "pastDue"

    var deferralsAvailable: Int
    var deferralsExhausted: Int
    var totalDeferralsUsed: Int
    var maxDeferralsAtThreshold: Int

    var healthyCount: Int
    var configMissingCount: Int
    var dialogErrorCount: Int
    var otherErrorCount: Int
    var errorCounts: [Int: Int]  // errorCode: count

    var enforcementTargets: [String: Int]  // version: count

    var attentionRequired: [AttentionItem]

    // Device details (for local mode)
    var deviceName: String?
    var serialNumber: String?
    var currentMacOSVersion: String?
    var lastRunDate: Date?
    var lastUserAction: String?
    var daysRemaining: Int?
}

// MARK: - Fleet Summary Generator

final class FleetSummaryGenerator {
    private let preferenceDomain: String
    private let configuration: Configuration?

    init(preferenceDomain: String, configuration: Configuration?) {
        self.preferenceDomain = preferenceDomain
        self.configuration = configuration
    }

    // MARK: - Generate Local Summary

    func generateLocalSummary() -> FleetSummary {
        var summary = createEmptySummary()
        summary.dataSource = "local"
        summary.totalManaged = 1

        // Get device info
        summary.deviceName = getComputerName()
        summary.serialNumber = getSerialNumber()
        summary.currentMacOSVersion = getMacOSVersion()

        // Load health state
        if let health = loadHealthState() {
            summary.lastRunDate = health.lastRunDate
            summary.lastUserAction = health.lastUserAction

            // Determine compliance status
            let isCompliant = health.lastRunStatus == "Success" &&
                             (health.lastUserAction == "Up to date" ||
                              health.lastUserAction == "No enforcement" ||
                              health.targetVersion == nil)

            if isCompliant {
                summary.upToDate = 1
                summary.healthyCount = 1
            } else {
                summary.pendingUpdate = 1

                // Calculate days remaining
                if let deadline = health.currentEnforcementDeadline {
                    let days = Calendar.current.dateComponents([.day], from: Date(), to: deadline).day ?? 0
                    summary.daysRemaining = days

                    // Categorize by days remaining
                    let bucket = categorizeDaysRemaining(days)
                    summary.byDaysRemaining[bucket] = 1

                    // Add attention items
                    if days <= 0 {
                        summary.attentionRequired.append(AttentionItem(
                            severity: "critical",
                            count: 1,
                            description: "Device past enforcement deadline"
                        ))
                    } else if days <= 2 {
                        summary.attentionRequired.append(AttentionItem(
                            severity: "high",
                            count: 1,
                            description: "Device with 1-2 days remaining"
                        ))
                    }
                }

                // Check deferrals
                if health.deferralsRemaining > 0 {
                    summary.deferralsAvailable = 1
                } else if health.deferralsRemaining == 0 {
                    summary.deferralsExhausted = 1
                    summary.attentionRequired.append(AttentionItem(
                        severity: "high",
                        count: 1,
                        description: "Device with deferrals exhausted"
                    ))
                }

                summary.totalDeferralsUsed = health.maxDeferralsAtThreshold - health.deferralsRemaining
                summary.maxDeferralsAtThreshold = health.maxDeferralsAtThreshold

                // Track enforcement target
                if let target = health.targetVersion {
                    summary.enforcementTargets[target] = 1
                }
            }

            // Track health status
            switch health.lastRunStatus {
            case "Success":
                summary.healthyCount = 1
            case "ConfigMissing":
                summary.configMissingCount = 1
                summary.attentionRequired.append(AttentionItem(
                    severity: "medium",
                    count: 1,
                    description: "Device missing configuration"
                ))
            case "DialogError":
                summary.dialogErrorCount = 1
                summary.attentionRequired.append(AttentionItem(
                    severity: "medium",
                    count: 1,
                    description: "Device with dialog errors"
                ))
            default:
                if health.lastErrorCode != 0 {
                    summary.otherErrorCount = 1
                    summary.errorCounts[health.lastErrorCode] = 1
                }
            }

        } else {
            // No health state found
            summary.configMissingCount = 1
            summary.attentionRequired.append(AttentionItem(
                severity: "medium",
                count: 1,
                description: "No health state found (may not have run yet)"
            ))
        }

        // Calculate compliance rate
        if summary.totalManaged > 0 {
            summary.complianceRate = Double(summary.upToDate) / Double(summary.totalManaged) * 100
        }

        return summary
    }

    // MARK: - Output Formatters

    func printConsoleSummary(_ summary: FleetSummary) {
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyy-MM-dd HH:mm:ss"

        print("""

        DDM macOS Update Reminder - Fleet Health Summary
        ================================================
        Generated: \(dateFormatter.string(from: summary.generated))
        Data Source: \(summary.dataSource.capitalized) (\(summary.totalManaged) device\(summary.totalManaged == 1 ? "" : "s"))

        """)

        // Device Info (local mode)
        if let deviceName = summary.deviceName {
            print("DEVICE INFORMATION")
            print("------------------")
            print("  Computer Name:     \(deviceName)")
            if let serial = summary.serialNumber {
                print("  Serial Number:     \(serial)")
            }
            if let version = summary.currentMacOSVersion {
                print("  macOS Version:     \(version)")
            }
            if let lastRun = summary.lastRunDate {
                print("  Last Run:          \(dateFormatter.string(from: lastRun))")
            }
            if let lastAction = summary.lastUserAction {
                print("  Last User Action:  \(lastAction)")
            }
            print("")
        }

        // Compliance Overview
        print("COMPLIANCE OVERVIEW")
        print("-------------------")
        print("  Total Managed:     \(summary.totalManaged)")
        print("  Up to Date:        \(summary.upToDate) (\(String(format: "%.1f", summary.complianceRate))%)")
        print("  Pending Update:    \(summary.pendingUpdate) (\(String(format: "%.1f", 100 - summary.complianceRate))%)")
        print("")

        // Days Remaining Breakdown (only if pending updates)
        if summary.pendingUpdate > 0 {
            print("PENDING BY DAYS REMAINING")
            print("-------------------------")
            let buckets = ["14+", "7-14", "3-7", "1-2", "pastDue"]
            let bucketLabels = ["14+ days:", "7-14 days:", "3-7 days:", "1-2 days:", "Past due:"]

            for (bucket, label) in zip(buckets, bucketLabels) {
                let count = summary.byDaysRemaining[bucket] ?? 0
                if count > 0 || bucket == "pastDue" {
                    let percentage = summary.pendingUpdate > 0 ? Double(count) / Double(summary.pendingUpdate) * 100 : 0
                    let bar = generateProgressBar(percentage: percentage, width: 30)
                    print("  \(label.padding(toLength: 12, withPad: " ", startingAt: 0)) \(String(count).padding(toLength: 3, withPad: " ", startingAt: 0)) (\(String(format: "%5.1f", percentage))%) \(bar)")
                }
            }
            print("")

            // Deferral Status
            print("DEFERRAL STATUS")
            print("---------------")
            print("  Deferrals Available:   \(summary.deferralsAvailable)")
            print("  Deferrals Exhausted:   \(summary.deferralsExhausted)")
            if summary.maxDeferralsAtThreshold > 0 {
                let avgUsed = Double(summary.totalDeferralsUsed) / Double(max(1, summary.pendingUpdate))
                print("  Deferrals Used:        \(summary.totalDeferralsUsed) / \(summary.maxDeferralsAtThreshold)")
                print("  Average Used:          \(String(format: "%.1f", avgUsed))")
            }
            print("")

            // Enforcement Targets
            if !summary.enforcementTargets.isEmpty {
                print("ENFORCEMENT TARGETS")
                print("-------------------")
                for (version, count) in summary.enforcementTargets.sorted(by: { $0.value > $1.value }) {
                    let percentage = Double(count) / Double(summary.pendingUpdate) * 100
                    print("  macOS \(version):  \(count) device\(count == 1 ? "" : "s") (\(String(format: "%.1f", percentage))%)")
                }
                print("")
            }
        }

        // Health Status
        print("HEALTH STATUS")
        print("-------------")
        print("  Healthy:           \(summary.healthyCount)")
        print("  Config Missing:    \(summary.configMissingCount)")
        print("  Dialog Errors:     \(summary.dialogErrorCount)")
        print("  Other Errors:      \(summary.otherErrorCount)")
        print("")

        // Error Breakdown (if any)
        if !summary.errorCounts.isEmpty {
            print("ERROR BREAKDOWN")
            print("---------------")
            for (code, count) in summary.errorCounts.sorted(by: { $0.key < $1.key }) {
                let errorCode = ErrorCode(rawValue: code)
                let category = errorCode?.category ?? "Unknown"
                print("  Code \(code) (\(category)):  \(count) device\(count == 1 ? "" : "s")")
            }
            print("")
        }

        // Attention Required
        if !summary.attentionRequired.isEmpty {
            print("ATTENTION REQUIRED")
            print("------------------")
            for item in summary.attentionRequired.sorted(by: { severityOrder($0.severity) < severityOrder($1.severity) }) {
                let icon = severityIcon(item.severity)
                print("  \(icon) \(item.description)")
            }
            print("")
        }

        // Recommendations
        printRecommendations(summary)
    }

    func generateJSONOutput(_ summary: FleetSummary) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601

        do {
            let data = try encoder.encode(summary)
            return String(data: data, encoding: .utf8) ?? "{}"
        } catch {
            return "{\"error\": \"\(error.localizedDescription)\"}"
        }
    }

    func generateCSVOutput(_ summary: FleetSummary) -> String {
        var csv = "computer_name,serial,days_remaining,deferrals_remaining,max_deferrals,health_status,target_version,last_action,last_run_date,macos_version\n"

        let dateFormatter = ISO8601DateFormatter()

        let daysStr = summary.daysRemaining.map { String($0) } ?? "N/A"
        let deferralsStr = summary.deferralsAvailable > 0 ? String(summary.maxDeferralsAtThreshold - summary.totalDeferralsUsed) : "0"
        let maxDeferralsStr = String(summary.maxDeferralsAtThreshold)
        let healthStatus = summary.healthyCount > 0 ? "Healthy" :
                          (summary.configMissingCount > 0 ? "ConfigMissing" :
                          (summary.dialogErrorCount > 0 ? "DialogError" : "Error"))
        let targetVersion = summary.enforcementTargets.keys.first ?? "N/A"
        let lastAction = summary.lastUserAction ?? "N/A"
        let lastRunStr = summary.lastRunDate.map { dateFormatter.string(from: $0) } ?? "N/A"
        let macosVersion = summary.currentMacOSVersion ?? "N/A"

        csv += "\"\(summary.deviceName ?? "Unknown")\","
        csv += "\"\(summary.serialNumber ?? "Unknown")\","
        csv += "\(daysStr),"
        csv += "\(deferralsStr),"
        csv += "\(maxDeferralsStr),"
        csv += "\"\(healthStatus)\","
        csv += "\"\(targetVersion)\","
        csv += "\"\(lastAction)\","
        csv += "\"\(lastRunStr)\","
        csv += "\"\(macosVersion)\"\n"

        return csv
    }

    // MARK: - Private Helpers

    private func createEmptySummary() -> FleetSummary {
        return FleetSummary(
            generated: Date(),
            dataSource: "local",
            totalManaged: 0,
            upToDate: 0,
            pendingUpdate: 0,
            complianceRate: 0,
            byDaysRemaining: [:],
            deferralsAvailable: 0,
            deferralsExhausted: 0,
            totalDeferralsUsed: 0,
            maxDeferralsAtThreshold: 0,
            healthyCount: 0,
            configMissingCount: 0,
            dialogErrorCount: 0,
            otherErrorCount: 0,
            errorCounts: [:],
            enforcementTargets: [:],
            attentionRequired: []
        )
    }

    private func loadHealthState() -> HealthState? {
        let managementDir = configuration?.organizationSettings.managementDirectory ?? "/Library/Application Support"
        let healthPath = "\(managementDir)/\(preferenceDomain)/health.plist"

        guard FileManager.default.fileExists(atPath: healthPath) else {
            return nil
        }

        do {
            let data = try Data(contentsOf: URL(fileURLWithPath: healthPath))
            let decoder = PropertyListDecoder()
            return try decoder.decode(HealthState.self, from: data)
        } catch {
            return nil
        }
    }

    private func categorizeDaysRemaining(_ days: Int) -> String {
        switch days {
        case ..<0: return "pastDue"
        case 0...2: return "1-2"
        case 3...7: return "3-7"
        case 8...14: return "7-14"
        default: return "14+"
        }
    }

    private func generateProgressBar(percentage: Double, width: Int) -> String {
        let filled = Int(percentage / 100 * Double(width))
        let empty = width - filled
        return String(repeating: "█", count: filled) + String(repeating: "░", count: empty)
    }

    private func severityOrder(_ severity: String) -> Int {
        switch severity {
        case "critical": return 0
        case "high": return 1
        case "medium": return 2
        case "low": return 3
        default: return 4
        }
    }

    private func severityIcon(_ severity: String) -> String {
        switch severity {
        case "critical": return "🔴"
        case "high": return "🟠"
        case "medium": return "🟡"
        case "low": return "🔵"
        default: return "⚪"
        }
    }

    private func printRecommendations(_ summary: FleetSummary) {
        var recommendations: [String] = []

        // Check for past-due devices
        if let pastDue = summary.byDaysRemaining["pastDue"], pastDue > 0 {
            recommendations.append("Investigate \(pastDue) past-due device\(pastDue == 1 ? "" : "s") immediately")
        }

        // Check for devices with 1-2 days
        if let urgent = summary.byDaysRemaining["1-2"], urgent > 0 {
            recommendations.append("Contact \(urgent) user\(urgent == 1 ? "" : "s") with 1-2 days remaining")
        }

        // Check for exhausted deferrals
        if summary.deferralsExhausted > 0 {
            recommendations.append("Review \(summary.deferralsExhausted) device\(summary.deferralsExhausted == 1 ? "" : "s") with exhausted deferrals")
        }

        // Check for config issues
        if summary.configMissingCount > 0 {
            recommendations.append("Investigate \(summary.configMissingCount) device\(summary.configMissingCount == 1 ? "" : "s") with missing configuration")
        }

        // Check for dialog errors
        if summary.dialogErrorCount > 0 {
            recommendations.append("Check swiftDialog on \(summary.dialogErrorCount) device\(summary.dialogErrorCount == 1 ? "" : "s") with dialog errors")
        }

        if !recommendations.isEmpty {
            print("RECOMMENDATIONS")
            print("---------------")
            for (index, rec) in recommendations.enumerated() {
                print("  \(index + 1). \(rec)")
            }
            print("")
        }
    }

    // MARK: - System Information

    private func getComputerName() -> String {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/scutil")
        process.arguments = ["--get", "ComputerName"]
        process.standardOutput = pipe

        do {
            try process.run()
            process.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Unknown"
        } catch {
            return "Unknown"
        }
    }

    private func getSerialNumber() -> String {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/ioreg")
        process.arguments = ["-c", "IOPlatformExpertDevice", "-d", "2"]
        process.standardOutput = pipe

        do {
            try process.run()
            process.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            if let output = String(data: data, encoding: .utf8) {
                // Parse IOPlatformSerialNumber from output
                let lines = output.components(separatedBy: "\n")
                for line in lines {
                    if line.contains("IOPlatformSerialNumber") {
                        // Extract value between quotes
                        if let range = line.range(of: "\"IOPlatformSerialNumber\" = \"") {
                            let start = range.upperBound
                            if let end = line[start...].firstIndex(of: "\"") {
                                return String(line[start..<end])
                            }
                        }
                    }
                }
            }
            return "Unknown"
        } catch {
            return "Unknown"
        }
    }

    private func getMacOSVersion() -> String {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sw_vers")
        process.arguments = ["-productVersion"]
        process.standardOutput = pipe

        do {
            try process.run()
            process.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Unknown"
        } catch {
            return "Unknown"
        }
    }
}
