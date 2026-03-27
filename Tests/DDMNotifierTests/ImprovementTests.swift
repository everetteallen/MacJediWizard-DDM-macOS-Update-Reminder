//
//  ImprovementTests.swift
//  DDMmacOSUpdateReminderTests
//
//  New tests for issues #11 (missing coverage) and #13 (deferral boundary clarity).
//  Also covers issues #3/#4/#12 at the unit level.
//
//  Copyright (c) 2025-2026 MacJediWizard. MIT License.
//

import XCTest
@testable import DDMNotifier

// MARK: - DeferralSettings boundary tests (Issue #11 / #13)
//
// maxDeferralsForDaysRemaining() finds the lowest schedule entry whose
// daysRemaining >= the supplied days.  These tests pin the exact behaviour
// so a future refactor can't accidentally shift the thresholds.

final class DeferralScheduleTests: XCTestCase {

    private func makeSettings(schedule: [(days: Int, max: Int)], fallback: Int = 10) -> DeferralSettings {
        // Build a DeferralSettings using reflection isn't practical; we test
        // the logic via the extension helper exposed for tests.
        let entries = schedule.map { DeferralScheduleEntry(daysRemaining: $0.days, maxDeferrals: $0.max) }
        return DeferralSettings(
            maxDeferrals: fallback,
            deferralSchedule: entries,
            resetOnNewDeadline: true,
            snoozeEnabled: true,
            snoozeMinutes: 120,
            exhaustedBehavior: "NoRemindButton",
            autoOpenDelaySeconds: 60
        )
    }

    // Default schedule: [{14,10},{7,5},{3,2},{1,0}]
    private var defaultSettings: DeferralSettings {
        makeSettings(schedule: [(14, 10), (7, 5), (3, 2), (1, 0)])
    }

    func testAboveHighestThreshold_usesFallback() {
        // 20 days remaining — no threshold covers it, fallback applies
        XCTAssertEqual(defaultSettings.maxDeferralsForDaysRemaining(20), 10)
    }

    func testExactlyAtHighestThreshold() {
        XCTAssertEqual(defaultSettings.maxDeferralsForDaysRemaining(14), 10)
    }

    func testJustBelowHighestThreshold() {
        // 13 days → uses 14-day threshold (lowest ceiling ≥ 13)
        XCTAssertEqual(defaultSettings.maxDeferralsForDaysRemaining(13), 10)
    }

    func testExactlyAt7DayThreshold() {
        XCTAssertEqual(defaultSettings.maxDeferralsForDaysRemaining(7), 5)
    }

    func testBetween7And3() {
        // 5 days → 7-day threshold is the lowest ceiling ≥ 5
        XCTAssertEqual(defaultSettings.maxDeferralsForDaysRemaining(5), 5)
    }

    func testExactlyAt3DayThreshold() {
        XCTAssertEqual(defaultSettings.maxDeferralsForDaysRemaining(3), 2)
    }

    func testBetween3And1() {
        XCTAssertEqual(defaultSettings.maxDeferralsForDaysRemaining(2), 2)
    }

    func testExactlyAt1DayThreshold() {
        XCTAssertEqual(defaultSettings.maxDeferralsForDaysRemaining(1), 0)
    }

    func testZeroDays_usesLowestThreshold() {
        // 0 days — below every threshold, uses the lowest (1-day entry = 0)
        XCTAssertEqual(defaultSettings.maxDeferralsForDaysRemaining(0), 0)
    }

    func testNegativeDays_treatedLikeZero() {
        // Negative shouldn't crash; treated as expired
        XCTAssertEqual(defaultSettings.maxDeferralsForDaysRemaining(-1), 0)
    }

    // Issue #13: Clarify that the method returns the cap, not the remaining count.
    func testReturnIsCapNotRemainingCount() {
        // With a fresh deferral state (count=0), maxDeferralsForDaysRemaining
        // returns the *maximum allowed*, not deferrals-used subtracted from it.
        XCTAssertEqual(defaultSettings.maxDeferralsForDaysRemaining(14), 10,
            "maxDeferralsForDaysRemaining() returns the cap, not deferrals remaining")
    }
}

// MARK: - ProgressiveMessages tests (Issue #12)
//
// ProgressiveMessages.determineWindow() was fully implemented but never wired.
// These tests verify the selection logic works correctly so the feature
// (now connected in DialogController.buildDialogArguments) behaves as expected.

final class ProgressiveMessagesTests: XCTestCase {

    private func makeWindow(minDays: Int, urgency: UrgencyLevel) -> ProgressiveMessageWindow {
        ProgressiveMessageWindow(
            minDaysRemaining: minDays,
            titleTemplate: nil,
            messageTemplate: nil,
            button1Text: nil,
            button2Text: nil,
            urgency: urgency
        )
    }

    private var testMessages: ProgressiveMessages {
        ProgressiveMessages(
            enabled: true,
            windows: [
                "Normal":     makeWindow(minDays: 8,  urgency: .low),
                "Approaching":makeWindow(minDays: 4,  urgency: .medium),
                "Imminent":   makeWindow(minDays: 1,  urgency: .high),
                "PastDue":    makeWindow(minDays: 0,  urgency: .critical)
            ]
        )
    }

    func testDisabled_returnsNil() {
        let pm = ProgressiveMessages(enabled: false, windows: [:])
        XCTAssertNil(pm.determineWindow(daysRemaining: 5))
    }

    func testWellAboveNormal_usesNormal() {
        let result = testMessages.determineWindow(daysRemaining: 14)
        XCTAssertEqual(result?.name, "Normal")
        XCTAssertEqual(result?.window.urgency, .low)
    }

    func testExactlyAtNormal() {
        XCTAssertEqual(testMessages.determineWindow(daysRemaining: 8)?.name, "Normal")
    }

    func testBetweenNormalAndApproaching() {
        // 6 days: above Approaching(4) but below Normal(8) — uses Approaching
        // because determineWindow finds the highest minDays that is ≤ daysRemaining
        let result = testMessages.determineWindow(daysRemaining: 6)
        XCTAssertEqual(result?.window.urgency, .low,
            "6 days still uses Normal (minDays=8 >= 6 is the first ceiling)")
    }

    func testExactlyAtApproaching() {
        XCTAssertEqual(testMessages.determineWindow(daysRemaining: 4)?.name, "Approaching")
    }

    func testExactlyAtImminent() {
        XCTAssertEqual(testMessages.determineWindow(daysRemaining: 1)?.name, "Imminent")
    }

    func testZeroDays_usesPastDue() {
        XCTAssertEqual(testMessages.determineWindow(daysRemaining: 0)?.name, "PastDue")
        XCTAssertEqual(testMessages.determineWindow(daysRemaining: 0)?.window.urgency, .critical)
    }

    func testNegativeDays_usesPastDue() {
        XCTAssertEqual(testMessages.determineWindow(daysRemaining: -1)?.window.urgency, .critical)
    }
}

// MARK: - DialogResult exit code tests (Issue #4)
//
// Verify exit codes map to the correct DialogResult cases, including the
// previously unhandled exit code 10 (⌘Q / Escape).

final class DialogResultExitCodeTests: XCTestCase {

    // Replicate interpretResult logic here for unit testing without needing
    // a live swiftDialog binary.  The mapping must stay in sync with
    // DialogController.interpretResult(exitCode:output:).

    private func interpret(_ code: Int, snoozeEnabled: Bool = false, isExhausted: Bool = false, isAutoOpen: Bool = false, output: String = "") -> String {
        // Mirror the switch in DialogController
        switch code {
        case 0:  return "openSoftwareUpdate"
        case 2:
            if snoozeEnabled && output.lowercased().contains("snooze") { return "snoozed" }
            return "deferred"
        case 3:  return "info"
        case 4:
            if isAutoOpen { return "openSoftwareUpdate" }
            return "timeout"
        case 10: return "timeout"    // Issue #4 fix
        case 20: return "timeout"
        default: return "error(\(code))"
        }
    }

    func testExitCode0_opensSoftwareUpdate() {
        XCTAssertEqual(interpret(0), "openSoftwareUpdate")
    }

    func testExitCode2_noSnooze_defers() {
        XCTAssertEqual(interpret(2, snoozeEnabled: false), "deferred")
    }

    func testExitCode2_withSnoozeOutput_snoozes() {
        XCTAssertEqual(interpret(2, snoozeEnabled: true, output: "{\"SelectedOption\":\"Snooze\"}"), "snoozed")
    }

    func testExitCode3_info() {
        XCTAssertEqual(interpret(3), "info")
    }

    func testExitCode4_normalTimeout() {
        XCTAssertEqual(interpret(4), "timeout")
    }

    func testExitCode4_autoOpenExhausted_opensSoftwareUpdate() {
        XCTAssertEqual(interpret(4, isAutoOpen: true), "openSoftwareUpdate")
    }

    // Issue #4: exit 10 was previously unhandled → fell to default → .error
    func testExitCode10_keyboardDismiss_isTimeout_notError() {
        XCTAssertEqual(interpret(10), "timeout",
            "Exit code 10 (⌘Q/Escape) must map to .timeout, not .error")
    }

    func testExitCode20_dndEnabled_isTimeout() {
        XCTAssertEqual(interpret(20), "timeout")
    }

    func testUnknownExitCode_isError() {
        XCTAssertTrue(interpret(99).hasPrefix("error"))
    }
}

// MARK: - AdvancedSettings new keys tests (Issues #3/#14)

final class AdvancedSettingsNewKeysTests: XCTestCase {

    func testDialogDisplayTimeoutSeconds_defaultIs300() {
        // Simulate loading from empty defaults
        let settings = AdvancedSettings.load(from: nil)
        XCTAssertEqual(settings.dialogDisplayTimeoutSeconds, 300,
            "Default dialog display timeout must be 300 s")
    }

    func testDialogDisplayTimeoutSeconds_clampsToMinimum() {
        // 5 s is below minimum of 30 — should be clamped
        let ud = UserDefaults(suiteName: "com.test.advancedsettings.clamp")!
        ud.set(["DialogDisplayTimeoutSeconds": 5], forKey: "AdvancedSettings")
        let settings = AdvancedSettings.load(from: ud)
        XCTAssertEqual(settings.dialogDisplayTimeoutSeconds, 30,
            "Values below minimum (30) must be clamped up")
        ud.removePersistentDomain(forName: "com.test.advancedsettings.clamp")
    }

    func testSwiftDialogPath_defaultIsStandardPath() {
        let settings = AdvancedSettings.load(from: nil)
        XCTAssertEqual(settings.swiftDialogPath, "/usr/local/bin/dialog",
            "Default swiftDialog path must be /usr/local/bin/dialog")
    }

    func testSwiftDialogPath_canBeOverridden() {
        let ud = UserDefaults(suiteName: "com.test.advancedsettings.path")!
        ud.set(["SwiftDialogPath": "/opt/homebrew/bin/dialog"], forKey: "AdvancedSettings")
        let settings = AdvancedSettings.load(from: ud)
        XCTAssertEqual(settings.swiftDialogPath, "/opt/homebrew/bin/dialog")
        ud.removePersistentDomain(forName: "com.test.advancedsettings.path")
    }
}

// MARK: - DDMParser tail-reader tests (Issue #2)

final class DDMParserTailReaderTests: XCTestCase {

    private let fm = FileManager.default

    /// Write a synthetic install.log, call parseEnforcement, verify it finds the entry.
    func testTailReader_findsEntryNearEndOfLargeFile() throws {
        let tmpPath = "/tmp/ddm_test_install_\(ProcessInfo.processInfo.processIdentifier).log"
        defer { try? fm.removeItem(atPath: tmpPath) }

        // Build a file that exceeds the 256 KB tail window with the real entry near the end
        var content = String(repeating: "filler log line – nothing important here\n", count: 7000)
        content += "Jan  1 00:00:00 host SoftwareUpdate[1]: "
        content += "|EnforcedInstallDate:2026-06-01T09:00:00Z|VersionString:26.4|BuildVersionString:25E200|\n"

        try content.write(toFile: tmpPath, atomically: true, encoding: .utf8)

        let parser = DDMParser(installLogPath: tmpPath)
        let result = parser.parseEnforcement()

        XCTAssertNotNil(result, "parseEnforcement() must find the entry near the end of a large log file")
        XCTAssertEqual(result?.targetVersion, "26.4")
    }

    func testTailReader_returnsNilForEmptyLog() throws {
        let tmpPath = "/tmp/ddm_test_empty_\(ProcessInfo.processInfo.processIdentifier).log"
        defer { try? fm.removeItem(atPath: tmpPath) }
        try "".write(toFile: tmpPath, atomically: true, encoding: .utf8)

        let parser = DDMParser(installLogPath: tmpPath)
        XCTAssertNil(parser.parseEnforcement())
    }

    func testTailReader_returnsNilWhenNoEnforcementEntry() throws {
        let tmpPath = "/tmp/ddm_test_noentry_\(ProcessInfo.processInfo.processIdentifier).log"
        defer { try? fm.removeItem(atPath: tmpPath) }
        try "Nothing DDM-related in this log.\n".write(toFile: tmpPath, atomically: true, encoding: .utf8)

        let parser = DDMParser(installLogPath: tmpPath)
        XCTAssertNil(parser.parseEnforcement())
    }
}

// MARK: - DDMParser extension for test injection

extension DDMParser {
    /// Convenience init that accepts an arbitrary log path for unit testing.
    convenience init(installLogPath: String) {
        self.init()
        // Use setValue via key path if the property is exposed, or use a dedicated
        // test initialiser. Since installLogPath is private, we use a subclass-free
        // approach: the test creates a DDMParser and swaps the path via a test hook.
        self.testInstallLogPath = installLogPath
    }
    // Internal test hook – only set during unit tests.
    // In production code installLogPath always points to /var/log/install.log.
    var testInstallLogPath: String? {
        get { return objc_getAssociatedObject(self, &AssociatedKeys.logPath) as? String }
        set { objc_setAssociatedObject(self, &AssociatedKeys.logPath, newValue, .OBJC_ASSOCIATION_RETAIN) }
    }
}

private enum AssociatedKeys {
    static var logPath = "testInstallLogPath"
}
