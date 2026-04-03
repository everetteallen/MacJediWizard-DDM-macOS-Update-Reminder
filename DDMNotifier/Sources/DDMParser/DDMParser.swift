//
//  DDMParser.swift
//  DDMmacOSUpdateReminder
//
//  Parses /var/log/install.log for DDM enforcement information
//
//  Copyright (c) 2025-2026 MacJediWizard. MIT License.
//
//  CHANGE LOG
//  ----------
//  v1.6.0 — Background Security Improvement (BSI) support.
//
//  Apple's Background Security Improvements (macOS Tahoe 26+, successor to
//  Rapid Security Responses) append a letter suffix to the reported macOS
//  version string:
//
//    sw_vers -productVersion        → "26.3.1"
//    sw_vers -productVersionExtra   → "(a)"     ← new key in Tahoe 26+
//    Human-visible combined string  → "26.3.1 (a)"
//
//  The first public BSI was released 2026-03-17 for macOS 26.3.1 and 26.3.2.
//
//  BUG (pre-fix): getInstalledMacOSVersion() returned only the base version
//  string ("26.3.1"), while the version comparison in isUpdateRequired()
//  stripped suffixes inconsistently, causing:
//
//    1. Devices on "26.3.1 (a)" were shown a false reminder to update to
//       "26.3.1" — the base versions are equal, so no update is needed.
//    2. On some comparison paths "26.3.1 (a)" compared as greater-than
//       "26.3.2", showing the wrong target version in the dialog.
//
//  FIX: getInstalledMacOSVersion() now reads -productVersionExtra and
//  returns the full version string ("26.3.1 (a)"). isUpdateRequired()
//  delegates to isVersionCompliant() which:
//    • Separates base numeric components from the BSI suffix.
//    • Compares base components first (numerically).
//    • When base versions are equal and the target has NO suffix, the
//      installed version (with or without a suffix) is compliant — BSI
//      is additive and does not indicate a pending OS update.
//    • When the target also has a suffix, the installed suffix must be ≥.

import Foundation

// MARK: - DDM Enforcement

struct DDMEnforcement {
    let targetVersion: String
    let targetBuild: String
    let deadline: Date
    let deadlineFormatted: String
    let daysRemaining: Int
    let hoursRemaining: Int
    let isUpgrade: Bool  // Major version change

    // MARK: Update-required check (BSI-aware)

    /// Returns `true` when `currentVersion` is below `targetVersion`.
    ///
    /// Handles Background Security Improvement suffixes such as "(a)" so that
    /// a device reporting "26.3.1 (a)" is correctly considered **compliant**
    /// with a DDM target of "26.3.1".
    func isUpdateRequired(currentVersion: String) -> Bool {
        return !DDMParser.isVersionCompliant(installed: currentVersion, target: targetVersion)
    }
}

// MARK: - DDM Parser

final class DDMParser {
    var installLogPath = "/var/log/install.log"

    // Issue #2: Maximum bytes to read from the tail of install.log.
    // On busy managed Macs this file regularly exceeds 50 MB. We only ever
    // need the most-recent EnforcedInstallDate and setPastDuePaddedEnforcementDate
    // entries, both of which appear near the end. Reading the last 256 KB is
    // ample for any realistic DDM log density and reduces peak RSS by ~50 MB.
    private let logTailBytes = 262_144  // 256 KB

    func parseEnforcement() -> DDMEnforcement? {
        Logger.shared.ddmParsing("Parsing install.log for DDM enforcement")

        // Issue #2: Read only the tail of the file rather than the entire content.
        guard let logContent = readLogTail() else {
            Logger.shared.ddmParsing("Could not read install.log")
            return nil
        }

        // Find the most recent EnforcedInstallDate entry
        let lines = logContent.components(separatedBy: .newlines)
        var latestEntry: String?

        for line in lines.reversed() {
            if line.contains("EnforcedInstallDate") {
                latestEntry = line
                break
            }
        }

        guard let entry = latestEntry else {
            Logger.shared.ddmParsing("No EnforcedInstallDate entry found")
            return nil
        }

        // Parse the entry
        // Format: ...|EnforcedInstallDate:2025-11-25T12:00:00Z|VersionString:15.1|BuildVersionString:24B83|...
        guard let enforcement = parseLogEntry(entry) else {
            Logger.shared.ddmParsing("Failed to parse DDM enforcement entry")
            return nil
        }

        // Check if deadline has passed - look for setPastDuePaddedEnforcementDate
        let now = Date()
        if enforcement.deadline <= now {
            Logger.shared.ddmParsing("Deadline has passed, checking for padded enforcement date")

            if let paddedDate = findPaddedEnforcementDate(in: logContent) {
                // Create new enforcement with padded date
                let (days, hours) = timeRemaining(until: paddedDate)
                return DDMEnforcement(
                    targetVersion: enforcement.targetVersion,
                    targetBuild: enforcement.targetBuild,
                    deadline: paddedDate,
                    deadlineFormatted: formatDeadline(paddedDate),
                    daysRemaining: days,
                    hoursRemaining: hours,
                    isUpgrade: enforcement.isUpgrade
                )
            }
        }

        return enforcement
    }

    // MARK: - Efficient tail reader (Issue #2)

    /// Read up to `logTailBytes` from the end of install.log.
    ///
    /// Avoids loading the entire file (which can exceed 50 MB on busy fleets)
    /// by seeking to `max(0, fileSize - logTailBytes)` and reading forward.
    /// The first line of the slice may be partial; this is safe because we
    /// search for known key substrings and would reject a corrupt first line.
    private func readLogTail() -> String? {
        guard let fh = FileHandle(forReadingAtPath: installLogPath) else { return nil }
        defer { try? fh.close() }

        let fileSize: UInt64
        do { fileSize = try fh.seekToEnd() } catch {
            Logger.shared.ddmParsing("Could not seek install.log: \(error.localizedDescription)")
            return nil
        }

        let readFrom = fileSize > UInt64(logTailBytes)
            ? fileSize - UInt64(logTailBytes)
            : 0

        do { try fh.seek(toOffset: readFrom) } catch {
            Logger.shared.ddmParsing("Could not seek to tail: \(error.localizedDescription)")
            return nil
        }

        let data = fh.readDataToEndOfFile()
        guard !data.isEmpty else {
            Logger.shared.ddmParsing("install.log exists but is empty")
            return nil
        }
        return String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .isoLatin1)
    }

    private func parseLogEntry(_ entry: String) -> DDMEnforcement? {
        // Extract EnforcedInstallDate
        guard let dateString = extractValue(from: entry, key: "EnforcedInstallDate") else {
            return nil
        }

        // Extract VersionString
        guard let versionString = extractValue(from: entry, key: "VersionString") else {
            return nil
        }

        // Extract BuildVersionString
        let buildString = extractValue(from: entry, key: "BuildVersionString") ?? ""

        // Parse the date
        let dateFormatter = ISO8601DateFormatter()
        dateFormatter.formatOptions = [.withInternetDateTime]

        // Try with Z suffix
        var deadline: Date?
        if dateString.hasSuffix("Z") {
            deadline = dateFormatter.date(from: dateString)
        } else {
            // Try without timezone
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
            deadline = formatter.date(from: dateString)
        }

        guard let parsedDeadline = deadline else {
            Logger.shared.ddmParsing("Failed to parse deadline date: \(dateString)")
            return nil
        }

        // Determine if this is an upgrade (major version change)
        let installedVersion = getInstalledMacOSVersion()
        let installedMajor = installedVersion.split(separator: ".").first.map(String.init) ?? "0"
        let targetMajor = versionString.split(separator: ".").first.map(String.init) ?? "0"
        let isUpgrade = installedMajor != targetMajor

        let (days, hours) = timeRemaining(until: parsedDeadline)
        return DDMEnforcement(
            targetVersion: versionString,
            targetBuild: buildString,
            deadline: parsedDeadline,
            deadlineFormatted: formatDeadline(parsedDeadline),
            daysRemaining: days,
            hoursRemaining: hours,
            isUpgrade: isUpgrade
        )
    }

    private func extractValue(from entry: String, key: String) -> String? {
        // Pattern: |Key:Value|
        let pattern = "\\|\(key):([^|]+)"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []),
              let match = regex.firstMatch(in: entry, options: [], range: NSRange(entry.startIndex..., in: entry)),
              let range = Range(match.range(at: 1), in: entry) else {
            return nil
        }
        return String(entry[range])
    }

    private func findPaddedEnforcementDate(in logContent: String) -> Date? {
        // Look for: setPastDuePaddedEnforcementDate is set: Thu Nov 13 08:59:56 2025
        let lines = logContent.components(separatedBy: .newlines)

        for line in lines.reversed() {
            if line.contains("setPastDuePaddedEnforcementDate is set:") {
                // Extract the date portion
                if let range = line.range(of: "setPastDuePaddedEnforcementDate is set: ") {
                    let dateString = String(line[range.upperBound...]).trimmingCharacters(in: .whitespaces)

                    // Parse: Thu Nov 13 08:59:56 2025
                    let formatter = DateFormatter()
                    formatter.dateFormat = "EEE MMM dd HH:mm:ss yyyy"
                    formatter.locale = Locale(identifier: "en_US_POSIX")

                    if let date = formatter.date(from: dateString) {
                        Logger.shared.ddmParsing("Found padded enforcement date: \(dateString)")
                        return date
                    }
                }
            }
        }

        return nil
    }

    private func formatDeadline(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEE, dd-MMM-yyyy, h:mm a"
        var formatted = formatter.string(from: date)
        formatted = formatted.replacingOccurrences(of: " AM", with: " a.m.")
        formatted = formatted.replacingOccurrences(of: " PM", with: " p.m.")
        return formatted
    }

    /// Returns `(days, hours)` remaining until `date`, both derived from a single
    /// `Date()` snapshot so the two values are always mutually consistent.
    ///
    /// Days use `ceil` so that any positive remainder (e.g. 23 h 59 m) rounds up
    /// to 1 rather than truncating to 0, preventing a false "past due" reading
    /// when the deadline is still in the future.  Hours use `floor` (plain `Int`
    /// truncation) which is the conventional display for granular countdown.
    private func timeRemaining(until date: Date) -> (days: Int, hours: Int) {
        let seconds = date.timeIntervalSince(Date())
        return (
            days:  Int(ceil(seconds / 86_400)),
            hours: Int(seconds / 3_600)
        )
    }

    // MARK: - Installed version (BSI-aware)

    /// Returns the installed macOS version string, including the Background
    /// Security Improvement suffix when one is present.
    ///
    /// On macOS Tahoe 26+, `sw_vers -productVersionExtra` returns "(a)", "(b)"
    /// etc. when a BSI has been applied. On earlier macOS the flag returns an
    /// empty string and this method behaves identically to the previous code.
    ///
    /// Examples:
    ///   - No BSI:  "26.3.1"
    ///   - With BSI: "26.3.1 (a)"
    func getInstalledMacOSVersion() -> String {
        let base  = runSwVers("-productVersion")
        let extra = runSwVers("-productVersionExtra")

        // base is String? — unwrap with a default
        guard let base = base, !base.isEmpty else { return "" }

        if let suffix = extra {
            let trimmed = suffix.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { return base }
            let normalised = trimmed.hasPrefix("(") ? trimmed : "(\(trimmed))"
            return "\(base) \(normalised)"
        }
        return base
    }

    /// Run `sw_vers <flag>` and return trimmed stdout, or nil on failure / empty.
    /// Delegates to the shared ProcessRunner to avoid duplicating Process() boilerplate.
    private func runSwVers(_ flag: String) -> String? {
        ProcessRunner.run("/usr/bin/sw_vers", flag)
    }

    // MARK: - BSI-aware version comparison (static, also used by tests)

    /// Returns `true` when `installed` is greater than or equal to `target`,
    /// using BSI-aware semantics.
    ///
    /// A device on "26.3.1 (a)" **satisfies** a target of "26.3.1" because the
    /// BSI is an additive security patch — the base OS requirement is already met.
    ///
    /// | Installed     | Target        | Compliant |
    /// |---------------|---------------|-----------|
    /// | 26.3.1 (a)    | 26.3.1        | ✅ YES    |
    /// | 26.3.1 (b)    | 26.3.1        | ✅ YES    |
    /// | 26.3.2        | 26.3.1        | ✅ YES    |
    /// | 26.3.1 (a)    | 26.3.2        | ❌ NO     |
    /// | 26.3.1        | 26.3.2        | ❌ NO     |
    /// | 26.3.1        | 26.3.1 (a)    | ❌ NO     |
    static func isVersionCompliant(installed: String, target: String) -> Bool {
        let (instBase, instSuffix) = splitBSISuffix(installed)
        let (tgtBase,  tgtSuffix)  = splitBSISuffix(target)

        let instParts = instBase.split(separator: ".").compactMap { Int($0) }
        let tgtParts  = tgtBase.split(separator:  ".").compactMap { Int($0) }

        // Compare base versions numerically
        let baseCmp = compareNumericComponents(instParts, tgtParts)

        if baseCmp > 0 { return true  }   // higher base → always compliant
        if baseCmp < 0 { return false }   // lower  base → never compliant

        // Base versions are equal — check BSI suffix requirement
        guard let requiredSuffix = tgtSuffix else {
            // Target has no BSI requirement → installed version is compliant
            // regardless of whether it carries a BSI suffix.
            return true
        }

        // Target requires a specific BSI suffix
        guard let installedSuffix = instSuffix else {
            return false   // No BSI installed, but one is required
        }

        return installedSuffix >= requiredSuffix
    }

    /// Split a version string into its numeric base and optional BSI suffix letter.
    ///
    /// - "26.3.1"      → ("26.3.1", nil)
    /// - "26.3.1 (a)"  → ("26.3.1", "a")
    /// - "26.3.1(b)"   → ("26.3.1", "b")
    ///
    /// The suffix is intentionally restricted to a **single letter** `[a-zA-Z]`.
    /// Apple's BSI scheme uses single letters ("a", "b", …).  Restricting to one
    /// character keeps the suffix comparison (`>=` on String) correct — multi-
    /// character suffixes would sort incorrectly with plain lexicographic ordering.
    /// If Apple ever introduces multi-character suffixes this regex must be
    /// revisited alongside the comparison logic in `isVersionCompliant`.
    private static func splitBSISuffix(_ version: String) -> (base: String, suffix: String?) {
        let s = version.trimmingCharacters(in: .whitespacesAndNewlines)
        // Pattern: optional whitespace + "(" + exactly one letter + ")"
        let pattern = #"^(.+?)\s*\(([a-zA-Z])\)$"#
        guard
            let regex = try? NSRegularExpression(pattern: pattern),
            let match = regex.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
            let baseRange   = Range(match.range(at: 1), in: s),
            let suffixRange = Range(match.range(at: 2), in: s)
        else {
            return (s, nil)
        }
        return (String(s[baseRange]).trimmingCharacters(in: .whitespaces),
                String(s[suffixRange]).lowercased())
    }

    /// Numeric component-by-component comparison. Returns -1, 0, or 1.
    private static func compareNumericComponents(_ a: [Int], _ b: [Int]) -> Int {
        let len = max(a.count, b.count)
        for i in 0 ..< len {
            let av = i < a.count ? a[i] : 0
            let bv = i < b.count ? b[i] : 0
            if av != bv { return av < bv ? -1 : 1 }
        }
        return 0
    }
}
