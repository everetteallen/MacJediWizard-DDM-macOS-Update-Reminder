//
//  MeetingDetector.swift
//  DDMmacOSUpdateReminder
//
//  Comprehensive meeting/focus detection including camera, Focus Mode, and assertions
//
//  Copyright (c) 2025 MacJediWizard. MIT License.
//

import Foundation
import AVFoundation

// MARK: - Meeting Detection Reason

enum MeetingDetectionReason: String {
    case cameraInUse = "Camera in use"
    case focusModeActive = "Focus Mode active"
    case displayAssertion = "Display assertion active"
    case none = "No meeting detected"
}

// MARK: - Meeting Detector

final class MeetingDetector {
    private let configuration: Configuration

    init(configuration: Configuration) {
        self.configuration = configuration
    }

    // MARK: - Primary Detection

    /// Check if user appears to be in a meeting or focused state
    /// Returns tuple of (shouldDelay, reason)
    func shouldDelayReminder(daysRemaining: Int) -> (delay: Bool, reason: MeetingDetectionReason) {
        // 1. Check camera first (most reliable for video calls)
        if configuration.behaviorSettings.detectCameraInUse && isCameraInUse() {
            Logger.shared.info("Meeting detected: camera in use")
            return (true, .cameraInUse)
        }

        // 2. Check Focus Mode (Do Not Disturb, Work Focus, etc.)
        if configuration.behaviorSettings.respectFocusMode {
            // Skip Focus check if deadline is imminent
            let bypassHours = configuration.behaviorSettings.bypassFocusWithinHours
            if daysRemaining * 24 > bypassHours {
                if isFocusModeActive() {
                    Logger.shared.info("Meeting detected: Focus Mode active")
                    return (true, .focusModeActive)
                }
            } else {
                Logger.shared.info("Deadline within \(bypassHours) hours - bypassing Focus check")
            }
        }

        // 3. Check display assertions (presentations, screen sharing)
        if hasActiveDisplayAssertions() {
            Logger.shared.info("Meeting detected: display assertion active")
            return (true, .displayAssertion)
        }

        return (false, .none)
    }

    // MARK: - Camera Detection (Issue #53)

    /// Check if any camera is currently in use by another application
    private func isCameraInUse() -> Bool {
        // Get all video capture devices (built-in and external)
        let discoverySession = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .externalUnknown],
            mediaType: .video,
            position: .unspecified
        )

        for device in discoverySession.devices {
            // Check if device is being used by another app
            if device.isInUseByAnotherApplication {
                Logger.shared.verbose("Camera '\(device.localizedName)' is in use by another application", category: .preflight)
                return true
            }
        }

        Logger.shared.verbose("No cameras currently in use", category: .preflight)
        return false
    }

    // MARK: - Focus Mode Detection (Issue #54)

    /// Check if any Focus Mode (including Do Not Disturb) is active
    private func isFocusModeActive() -> Bool {
        // Method 1: Check pmset assertions for Focus-related entries
        if checkFocusAssertion() {
            return true
        }

        // Method 2: Check notification center state via defaults
        // This checks if the Focus indicator is visible in Control Center
        if let focusDefaults = UserDefaults(suiteName: "com.apple.controlcenter") {
            // Check for FocusModes status item visibility
            if let visible = focusDefaults.object(forKey: "NSStatusItem Visible FocusModes") as? Bool,
               visible {
                Logger.shared.verbose("Focus Mode indicator visible in Control Center", category: .preflight)
                return true
            }
        }

        // Method 3: Check Do Not Disturb state (legacy and current)
        if checkDoNotDisturbState() {
            return true
        }

        Logger.shared.verbose("No Focus Mode or DND active", category: .preflight)
        return false
    }

    /// Check pmset assertions for Focus Mode indicators
    private func checkFocusAssertion() -> Bool {
        let pipe = Pipe()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = ["-g", "assertions"]
        process.standardOutput = pipe

        do {
            try process.run()
            process.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let output = String(data: data, encoding: .utf8) ?? ""

            // Check for Focus-related assertions
            if output.contains("com.apple.Focus") ||
               output.contains("com.apple.donotdisturb") ||
               output.contains("FocusState") {
                Logger.shared.verbose("Focus assertion detected in pmset", category: .preflight)
                return true
            }
        } catch {
            Logger.shared.verbose("Failed to check Focus assertions: \(error.localizedDescription)", category: .preflight)
        }
        return false
    }

    /// Check Do Not Disturb state through various methods
    private func checkDoNotDisturbState() -> Bool {
        // Check the notification center defaults for DND state
        // This works on macOS 12+ (Monterey and later)
        if let ncDefaults = UserDefaults(suiteName: "com.apple.ncprefs") {
            // Check for DND assertion in preferences
            if let dndEnabled = ncDefaults.object(forKey: "dnd_prefs") as? [String: Any] {
                if let enabled = dndEnabled["dndDisplaySleep"] as? Bool, enabled {
                    Logger.shared.verbose("DND enabled via ncprefs", category: .preflight)
                    return true
                }
            }
        }

        // Alternative: Check for DND via notificationcenterui
        if let ncui = UserDefaults(suiteName: "com.apple.notificationcenterui") {
            if let dndEnabled = ncui.object(forKey: "doNotDisturb") as? Bool, dndEnabled {
                Logger.shared.verbose("DND enabled via notificationcenterui", category: .preflight)
                return true
            }
        }

        return false
    }

    // MARK: - Display Assertions

    /// Check for active display assertions (meetings/presentations)
    private func hasActiveDisplayAssertions() -> Bool {
        let pipe = Pipe()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = ["-g", "assertions"]
        process.standardOutput = pipe

        do {
            try process.run()
            process.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let output = String(data: data, encoding: .utf8) ?? ""

            // Check for display assertions (excluding coreaudiod which sets them for audio playback)
            let lines = output.components(separatedBy: .newlines)
            for line in lines {
                if (line.contains("NoDisplaySleepAssertion") || line.contains("PreventUserIdleDisplaySleep"))
                    && !line.contains("coreaudiod") {
                    Logger.shared.verbose("Display assertion found: \(line.trimmingCharacters(in: .whitespaces))", category: .preflight)
                    return true
                }
            }
        } catch {
            Logger.shared.verbose("Failed to check display assertions: \(error.localizedDescription)", category: .preflight)
        }
        return false
    }

    // MARK: - Wait for Meeting to End

    /// Wait for user to exit meeting state, with configurable timeout
    /// Returns true if user is no longer in meeting, false if timeout exceeded
    func waitForMeetingToEnd() -> Bool {
        let maxWaitMinutes = configuration.behaviorSettings.meetingDelayMinutes
        let checkIntervalSeconds = configuration.behaviorSettings.meetingCheckIntervalSeconds
        let maxWaitSeconds = maxWaitMinutes * 60
        var totalWaitedSeconds = 0

        // Initial check
        let (inMeeting, reason) = shouldDelayReminder(daysRemaining: 999)  // Use high value to not bypass Focus
        if !inMeeting {
            return true
        }

        Logger.shared.info("User in meeting (\(reason.rawValue)) - waiting up to \(maxWaitMinutes) minutes")

        while totalWaitedSeconds < maxWaitSeconds {
            // Wait for check interval
            Thread.sleep(forTimeInterval: Double(checkIntervalSeconds))
            totalWaitedSeconds += checkIntervalSeconds

            // Check again
            let (stillInMeeting, _) = shouldDelayReminder(daysRemaining: 999)
            if !stillInMeeting {
                Logger.shared.info("Meeting ended after \(totalWaitedSeconds / 60) minutes - proceeding")
                return true
            }

            let remainingMinutes = (maxWaitSeconds - totalWaitedSeconds) / 60
            Logger.shared.verbose("Still in meeting - \(remainingMinutes) minutes remaining before timeout", category: .preflight)
        }

        Logger.shared.info("Maximum wait time (\(maxWaitMinutes) minutes) exceeded - meeting still active")
        return false
    }
}
