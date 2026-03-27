//
//  AuditLogger.swift
//  DDMmacOSUpdateReminder
//
//  Audit logging for compliance timeline tracking
//
//  Copyright (c) 2025 MacJediWizard. MIT License.
//

import Foundation

// MARK: - Audit Event Types

enum AuditEventType: String {
    case enforcementDetected = "ENFORCEMENT_DETECTED"
    case dialogShown = "DIALOG_SHOWN"
    case userDeferred = "USER_DEFERRED"
    case userSnoozed = "USER_SNOOZED"
    case userOpenedUpdate = "USER_OPENED_UPDATE"
    case autoOpenedUpdate = "AUTO_OPENED_UPDATE"
    case deferralsExhausted = "DEFERRALS_EXHAUSTED"
    case deadlineReached = "DEADLINE_REACHED"
    case updateCompleted = "UPDATE_COMPLETED"
    case error = "ERROR"
    case configChanged = "CONFIG_CHANGED"
    case meetingDetected = "MEETING_DETECTED"
    case focusModeDetected = "FOCUS_MODE_DETECTED"
}

// MARK: - Audit Event

struct AuditEvent {
    let type: AuditEventType
    let data: [String: String]

    init(_ type: AuditEventType, _ data: [String: String] = [:]) {
        self.type = type
        self.data = data
    }
}

// MARK: - Audit Logger

final class AuditLogger {
    static let shared = AuditLogger()

    private var logPath: String = ""
    private var enabled: Bool = false
    private var maxLogSize: Int64 = 1_048_576  // 1MB default
    private let dateFormatter: ISO8601DateFormatter
    private let fileManager = FileManager.default
    private let queue = DispatchQueue(label: "com.ddm.auditlog", qos: .utility)

    private init() {
        dateFormatter = ISO8601DateFormatter()
        dateFormatter.formatOptions = [.withInternetDateTime]
    }

    // MARK: - Configuration

    func configure(directory: String, domain: String, enabled: Bool, maxSize: Int64 = 1_048_576) {
        self.enabled = enabled
        self.maxLogSize = maxSize

        if enabled {
            logPath = "\(directory)/\(domain)/audit.log"
            ensureLogFileExists()
            Logger.shared.verbose("Audit logging enabled at \(logPath)")
        }
    }

    // MARK: - Logging

    func log(_ event: AuditEvent) {
        guard enabled else { return }

        queue.async { [weak self] in
            self?.writeEvent(event)
        }
    }

    // Convenience methods for common events
    func logEnforcementDetected(version: String, deadline: Date, daysRemaining: Int) {
        log(AuditEvent(.enforcementDetected, [
            "version": version,
            "deadline": dateFormatter.string(from: deadline),
            "days_remaining": String(daysRemaining)
        ]))
    }

    func logDialogShown(deferralsRemaining: Int, urgencyWindow: String) {
        log(AuditEvent(.dialogShown, [
            "deferrals_remaining": String(deferralsRemaining),
            "urgency_window": urgencyWindow
        ]))
    }

    func logUserDeferred(deferralsRemaining: Int) {
        log(AuditEvent(.userDeferred, [
            "deferrals_remaining": String(deferralsRemaining)
        ]))
    }

    func logUserSnoozed(snoozeMinutes: Int) {
        let snoozeUntil = Date().addingTimeInterval(Double(snoozeMinutes * 60))
        log(AuditEvent(.userSnoozed, [
            "snooze_until": dateFormatter.string(from: snoozeUntil)
        ]))
    }

    func logUserOpenedUpdate() {
        log(AuditEvent(.userOpenedUpdate))
    }

    func logAutoOpenedUpdate() {
        log(AuditEvent(.autoOpenedUpdate))
    }

    func logDeferralsExhausted(behavior: String) {
        log(AuditEvent(.deferralsExhausted, [
            "behavior": behavior
        ]))
    }

    func logDeadlineReached() {
        log(AuditEvent(.deadlineReached))
    }

    func logUpdateCompleted(oldVersion: String, newVersion: String) {
        log(AuditEvent(.updateCompleted, [
            "old_version": oldVersion,
            "new_version": newVersion
        ]))
    }

    func logError(code: Int, message: String) {
        log(AuditEvent(.error, [
            "code": String(code),
            "message": message.replacingOccurrences(of: "|", with: "-")
        ]))
    }

    func logConfigChanged(version: String) {
        log(AuditEvent(.configChanged, [
            "version": version
        ]))
    }

    func logMeetingDetected(reason: String) {
        log(AuditEvent(.meetingDetected, [
            "reason": reason
        ]))
    }

    func logFocusModeDetected() {
        log(AuditEvent(.focusModeDetected))
    }

    // MARK: - File Operations

    private func writeEvent(_ event: AuditEvent) {
        rotateLogIfNeeded()

        let timestamp = dateFormatter.string(from: Date())
        var line = "\(timestamp)|\(event.type.rawValue)"

        for (key, value) in event.data.sorted(by: { $0.key < $1.key }) {
            // Sanitize value to prevent log injection
            let sanitizedValue = value
                .replacingOccurrences(of: "|", with: "-")
                .replacingOccurrences(of: "\n", with: " ")
                .replacingOccurrences(of: "\r", with: "")
            line += "|\(key)=\(sanitizedValue)"
        }
        line += "\n"

        guard let data = line.data(using: .utf8) else { return }

        if let handle = FileHandle(forWritingAtPath: logPath) {
            defer { try? handle.close() }
            do {
                try handle.seekToEnd()
                try handle.write(contentsOf: data)
            } catch {
                Logger.shared.verbose("Failed to write audit log: \(error.localizedDescription)")
            }
        } else {
            // Try to create file and write
            fileManager.createFile(atPath: logPath, contents: data)
        }
    }

    private func ensureLogFileExists() {
        if !fileManager.fileExists(atPath: logPath) {
            let dir = (logPath as NSString).deletingLastPathComponent
            do {
                try fileManager.createDirectory(atPath: dir, withIntermediateDirectories: true)
                fileManager.createFile(atPath: logPath, contents: nil)
            } catch {
                Logger.shared.verbose("Failed to create audit log directory: \(error.localizedDescription)")
            }
        }
    }

    private func rotateLogIfNeeded() {
        guard let attrs = try? fileManager.attributesOfItem(atPath: logPath),
              let size = attrs[.size] as? Int64,
              size > maxLogSize else { return }

        // Rotate: audit.log -> audit.log.1
        let rotatedPath = logPath + ".1"
        do {
            try? fileManager.removeItem(atPath: rotatedPath)
            try fileManager.moveItem(atPath: logPath, toPath: rotatedPath)
            fileManager.createFile(atPath: logPath, contents: nil)
            Logger.shared.verbose("Rotated audit log (size exceeded \(maxLogSize) bytes)")
        } catch {
            Logger.shared.verbose("Failed to rotate audit log: \(error.localizedDescription)")
        }
    }

    // MARK: - Read Audit Log

    func getRecentEvents(count: Int = 50) -> [String] {
        guard enabled, fileManager.fileExists(atPath: logPath) else { return [] }

        do {
            let content = try String(contentsOfFile: logPath, encoding: .utf8)
            let lines = content.components(separatedBy: .newlines).filter { !$0.isEmpty }
            return Array(lines.suffix(count))
        } catch {
            return []
        }
    }

    func getEventCount(type: AuditEventType) -> Int {
        guard enabled, fileManager.fileExists(atPath: logPath) else { return 0 }

        do {
            let content = try String(contentsOfFile: logPath, encoding: .utf8)
            return content.components(separatedBy: type.rawValue).count - 1
        } catch {
            return 0
        }
    }
}
