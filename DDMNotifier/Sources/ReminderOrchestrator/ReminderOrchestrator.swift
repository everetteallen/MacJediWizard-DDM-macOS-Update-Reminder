//
//  ReminderOrchestrator.swift
//  DDMmacOSUpdateReminder
//
//  Copyright (c) 2025-2026 MacJediWizard. MIT License.
//
//  CHANGE LOG
//  ----------
//  v1.7.0 — Issue #10: Extracted reminder flow from DDMUpdateReminderApp.performReminder()
//            in main.swift, which had grown to 220 lines inline.
//
//  ReminderOrchestrator owns the full decision pipeline:
//
//    1. Parse DDM enforcement from install.log (via DDMParser)
//    2. Optionally synthesise fake enforcement in test mode
//    3. Compliance check (is the device already up to date?)
//    4. Reminder-window check (are we within N days of deadline?)
//    5. Deferral state management
//    6. Snooze check
//    7. Meeting / Focus Mode detection
//    8. Random-delay jitter
//    9. Show swiftDialog reminder (via DialogController)
//   10. Handle every dialog result (open SU, defer, snooze, info, timeout, error)
//
//  DDMUpdateReminderApp.performReminder() now consists of a single call:
//
//    return ReminderOrchestrator(app: self).run()
//
//  Each numbered step above is a named private method, making the flow easy to
//  read, reason about, and unit-test independently.

import Foundation

// MARK: - ReminderOrchestrator

final class ReminderOrchestrator {

    // MARK: - Injected dependencies (all from DDMUpdateReminderApp)

    private let preferenceDomain: String
    private let config: Configuration
    private let isTestMode: Bool
    private let isDebugMode: Bool
    private let healthReporter: HealthReporter?

    init(
        preferenceDomain: String,
        config: Configuration,
        isTestMode: Bool,
        isDebugMode: Bool,
        healthReporter: HealthReporter?
    ) {
        self.preferenceDomain = preferenceDomain
        self.config           = config
        self.isTestMode       = isTestMode
        self.isDebugMode      = isDebugMode
        self.healthReporter   = healthReporter
    }

    // MARK: - Entry point

    func run() -> Int32 {
        Logger.shared.info("Running reminder flow")

        // Step 1 + 2: DDM enforcement (real or synthesised for test mode)
        guard let enforcement = resolveEnforcement() else {
            Logger.shared.info("No DDM enforcement found – system may be up to date or not in scope")
            if !isDebugMode {
                healthReporter?.updateHealthState(status: .success, userAction: "No enforcement")
            }
            return 0
        }

        // Step 3: Compliance check
        guard needsUpdate(enforcement: enforcement) else {
            return 0
        }

        // Step 4: Reminder-window check
        let daysRemaining = effectiveDaysRemaining(enforcement: enforcement)
        guard isInReminderWindow(daysRemaining: daysRemaining) else {
            return 0
        }

        // Step 5 + 6: Deferral / snooze
        let deferralManager = makeDeferralManager(enforcement: enforcement)
        if deferralManager.isSnoozeActive() {
            Logger.shared.info("Snooze is active – skipping reminder")
            healthReporter?.updateHealthState(status: .success, userAction: "Snoozed")
            return 0
        }

        // Step 7 + 8: Meeting detection + random delay
        if !isTestMode && !isDebugMode {
            guard passedMeetingCheck(enforcement: enforcement) else { return 0 }
            applyRandomDelay()
        } else {
            Logger.shared.info("\(isDebugMode ? "Debug" : "Test") mode: skipping meeting/focus checks")
        }

        // Step 9: Show dialog
        let dialogController = DialogController(
            configuration: config,
            enforcement: enforcement,
            deferralManager: deferralManager
        )
        let result = dialogController.showReminder()

        // Step 10: Handle result
        return handleResult(result,
                            enforcement: enforcement,
                            deferralManager: deferralManager,
                            daysRemaining: daysRemaining)
    }

    // MARK: - Step 1+2: Enforcement resolution

    private func resolveEnforcement() -> DDMEnforcement? {
        var enforcement = DDMParser().parseEnforcement()

        if enforcement == nil && isTestMode {
            Logger.shared.info("Test mode: creating fake DDM enforcement")
            let days     = config.advancedSettings.testDaysRemaining
            let deadline = Date().addingTimeInterval(TimeInterval(days * 86400))
            enforcement  = DDMEnforcement(
                targetVersion:    "15.2",
                targetBuild:      "24C101",
                deadline:         deadline,
                deadlineFormatted: formatDeadline(deadline),
                daysRemaining:    days,
                hoursRemaining:   days * 24,
                isUpgrade:        false
            )
        }

        if let e = enforcement {
            Logger.shared.ddmParsing("DDM enforcement found: \(e.targetVersion) by \(e.deadline)")
            AuditLogger.shared.logEnforcementDetected(
                version: e.targetVersion, deadline: e.deadline, daysRemaining: e.daysRemaining)
            WebhookManager.shared.sendEnforcementDetected(
                version: e.targetVersion, deadline: e.deadline, daysRemaining: e.daysRemaining)
        }
        return enforcement
    }

    // MARK: - Step 3: Compliance check

    private func needsUpdate(enforcement: DDMEnforcement) -> Bool {
        let installed = DDMParser().getInstalledMacOSVersion()

        if !enforcement.isUpdateRequired(currentVersion: installed) && !isTestMode {
            Logger.shared.info("System is up to date (\(installed) >= \(enforcement.targetVersion))")
            if !isDebugMode {
                healthReporter?.updateHealthState(status: .success, userAction: "Up to date")
            }
            return false
        }
        return true
    }

    // MARK: - Step 4: Reminder-window check

    private func effectiveDaysRemaining(enforcement: DDMEnforcement) -> Int {
        config.advancedSettings.testMode
            ? config.advancedSettings.testDaysRemaining
            : enforcement.daysRemaining
    }

    private func isInReminderWindow(daysRemaining: Int) -> Bool {
        guard !isTestMode else { return true }
        let threshold = config.behaviorSettings.daysBeforeDeadlineDisplayReminder
        if daysRemaining > threshold {
            Logger.shared.info("Outside reminder window (\(daysRemaining) days > \(threshold))")
            healthReporter?.updateHealthState(status: .success, userAction: "Outside window")
            return false
        }
        if config.advancedSettings.testMode {
            Logger.shared.info("Config test mode – using testDaysRemaining: \(daysRemaining)")
        }
        return true
    }

    // MARK: - Step 5: Deferral manager

    private func makeDeferralManager(enforcement: DDMEnforcement) -> DeferralManager {
        let dm = DeferralManager(preferenceDomain: preferenceDomain, configuration: config)
        dm.checkDeadlineChanged(currentDeadline: enforcement.deadline)
        return dm
    }

    // MARK: - Step 7: Meeting / Focus detection

    private func passedMeetingCheck(enforcement: DDMEnforcement) -> Bool {
        if enforcement.hoursRemaining > config.behaviorSettings.ignoreAssertionsWithinHours {
            let detector = MeetingDetector(configuration: config)
            if !detector.waitForMeetingToEnd() {
                Logger.shared.info("User still in meeting/focus after max wait – exiting")
                healthReporter?.updateHealthState(
                    status: .success, userAction: "Meeting/Focus timeout – will retry later")
                return false
            }
        } else {
            Logger.shared.info(
                "Within \(config.behaviorSettings.ignoreAssertionsWithinHours) hours of deadline – ignoring meeting/focus")
        }
        return true
    }

    // MARK: - Step 8: Random delay jitter

    private func applyRandomDelay() {
        let calendar = Calendar.current
        let now      = Date()
        let hour     = calendar.component(.hour,   from: now)
        let minute   = calendar.component(.minute, from: now)
        let current  = hour * 60 + minute

        for time in config.scheduleSettings.launchDaemonTimes {
            let scheduled = time.hour * 60 + time.minute
            if abs(current - scheduled) <= 5 {
                let delay = Int.random(in: 0...config.behaviorSettings.randomDelayMaxSeconds)
                Logger.shared.info("Applying random delay: \(delay)s")
                sleep(UInt32(delay))
                return
            }
        }

        let loginDelay = config.scheduleSettings.loginDelaySeconds
        if loginDelay > 0 {
            Logger.shared.info("Applying login delay: \(loginDelay)s")
            sleep(UInt32(loginDelay))
        }
    }

    // MARK: - Step 10: Result handling

    private func handleResult(
        _ result: DialogResult,
        enforcement: DDMEnforcement,
        deferralManager: DeferralManager,
        daysRemaining: Int
    ) -> Int32 {
        switch result {
        case .openSoftwareUpdate:
            Logger.shared.userAction("User clicked: Open Software Update")
            openSoftwareUpdate()
            healthReporter?.updateHealthState(
                status: .success, enforcement: enforcement,
                deferralManager: deferralManager, userAction: "Opened Software Update")
            AuditLogger.shared.logUserOpenedUpdate()
            WebhookManager.shared.sendUserOpenedUpdate()

        case .deferred:
            Logger.shared.userAction("User clicked: Remind Me Later")
            deferralManager.recordDeferral()
            let remaining = deferralManager.deferralsRemaining(forDaysRemaining: daysRemaining)
            healthReporter?.updateHealthState(
                status: .success, enforcement: enforcement,
                deferralManager: deferralManager, userAction: "Deferred")
            AuditLogger.shared.logUserDeferred(deferralsRemaining: remaining)
            WebhookManager.shared.sendUserDeferred(deferralsRemaining: remaining)

        case .snoozed:
            Logger.shared.userAction("User selected: Snooze")
            deferralManager.recordSnooze()
            healthReporter?.updateHealthState(
                status: .success, enforcement: enforcement,
                deferralManager: deferralManager, userAction: "Snoozed")
            AuditLogger.shared.logUserSnoozed(snoozeMinutes: config.deferralSettings.snoozeMinutes)
            WebhookManager.shared.sendUserSnoozed(snoozeMinutes: config.deferralSettings.snoozeMinutes)

        case .info:
            Logger.shared.userAction("User clicked: Info/Help")
            healthReporter?.updateHealthState(
                status: .success, enforcement: enforcement,
                deferralManager: deferralManager, userAction: "Viewed help")

        case .timeout:
            if config.deferralSettings.snoozeEnabled {
                Logger.shared.userAction("Dialog timed out – treating as snooze")
                deferralManager.recordSnooze()
                healthReporter?.updateHealthState(
                    status: .success, enforcement: enforcement,
                    deferralManager: deferralManager, userAction: "Snoozed (timeout)")
                AuditLogger.shared.logUserSnoozed(snoozeMinutes: config.deferralSettings.snoozeMinutes)
                WebhookManager.shared.sendUserSnoozed(snoozeMinutes: config.deferralSettings.snoozeMinutes)
            } else {
                Logger.shared.userAction("Dialog timed out")
                healthReporter?.updateHealthState(
                    status: .success, enforcement: enforcement,
                    deferralManager: deferralManager, userAction: "Timeout")
            }

        case .error(let message):
            Logger.shared.error("Dialog error: \(message)")
            healthReporter?.updateHealthState(
                status: .dialogError, enforcement: enforcement,
                deferralManager: deferralManager, error: message)
            AuditLogger.shared.logError(code: 500, message: message)
            WebhookManager.shared.sendError(code: 500, message: message)
            return 1
        }
        return 0
    }

    // MARK: - Helpers

    private func formatDeadline(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "EEE, dd-MMM-yyyy, h:mm a"
        var s = f.string(from: date)
        s = s.replacingOccurrences(of: " AM", with: " a.m.")
        s = s.replacingOccurrences(of: " PM", with: " p.m.")
        return s
    }

    private func openSoftwareUpdate() {
        ProcessRunner.run(
            "/usr/bin/open",
            "x-apple.systempreferences:com.apple.preferences.softwareupdate"
        )
    }
}
