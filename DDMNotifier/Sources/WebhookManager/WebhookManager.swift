//
//  WebhookManager.swift
//  DDMmacOSUpdateReminder
//
//  Webhook integration for event notifications to external systems
//
//  Copyright (c) 2025 MacJediWizard. MIT License.
//

import Foundation
import CommonCrypto

// MARK: - Webhook Event Types

enum WebhookEventType: String, CaseIterable {
    case enforcementDetected = "enforcement_detected"
    case dialogShown = "dialog_shown"
    case userDeferred = "user_deferred"
    case userSnoozed = "user_snoozed"
    case userOpenedUpdate = "user_opened_update"
    case autoOpenedUpdate = "auto_opened_update"
    case deferralsExhausted = "deferrals_exhausted"
    case deadlineReached = "deadline_reached"
    case updateCompleted = "update_completed"
    case error = "error"

    var description: String {
        switch self {
        case .enforcementDetected: return "DDM enforcement detected"
        case .dialogShown: return "Update reminder dialog shown"
        case .userDeferred: return "User deferred update"
        case .userSnoozed: return "User snoozed reminder"
        case .userOpenedUpdate: return "User opened Software Update"
        case .autoOpenedUpdate: return "Auto-opened Software Update"
        case .deferralsExhausted: return "Deferrals exhausted"
        case .deadlineReached: return "Deadline reached"
        case .updateCompleted: return "Update completed"
        case .error: return "Error occurred"
        }
    }
}

// MARK: - Webhook Payload Templates

enum WebhookPayloadTemplate: String {
    case `default` = "default"
    case slack = "slack"
    case teams = "teams"
    case serviceNow = "servicenow"
    case pagerDuty = "pagerduty"
    case custom = "custom"
}

// MARK: - Webhook Configuration

struct WebhookConfiguration {
    let enabled: Bool
    let endpoints: [WebhookEndpoint]
    let retryAttempts: Int
    let retryDelaySeconds: Int
    let timeoutSeconds: Int
    let includeDeviceInfo: Bool
    let includeUserInfo: Bool

    struct WebhookEndpoint {
        let url: String
        let template: WebhookPayloadTemplate
        let customTemplate: String?
        let secret: String?
        let events: [WebhookEventType]
        let headers: [String: String]
    }

    static func load(from defaults: UserDefaults) -> WebhookConfiguration {
        guard let dict = defaults.dictionary(forKey: "WebhookSettings") else {
            return WebhookConfiguration(
                enabled: false,
                endpoints: [],
                retryAttempts: 3,
                retryDelaySeconds: 5,
                timeoutSeconds: 30,
                includeDeviceInfo: true,
                includeUserInfo: false
            )
        }

        let enabled = dict["Enabled"] as? Bool ?? false
        let retryAttempts = min(max(dict["RetryAttempts"] as? Int ?? 3, 1), 10)
        let retryDelaySeconds = min(max(dict["RetryDelaySeconds"] as? Int ?? 5, 1), 60)
        let timeoutSeconds = min(max(dict["TimeoutSeconds"] as? Int ?? 30, 5), 120)
        let includeDeviceInfo = dict["IncludeDeviceInfo"] as? Bool ?? true
        let includeUserInfo = dict["IncludeUserInfo"] as? Bool ?? false

        var endpoints: [WebhookEndpoint] = []
        if let endpointDicts = dict["Endpoints"] as? [[String: Any]] {
            for endpointDict in endpointDicts {
                guard let url = endpointDict["URL"] as? String, !url.isEmpty else { continue }

                let templateString = endpointDict["Template"] as? String ?? "default"
                let template = WebhookPayloadTemplate(rawValue: templateString) ?? .default
                let customTemplate = endpointDict["CustomTemplate"] as? String
                let secret = resolveSecret(endpointDict["Secret"] as? String)
                let headers = endpointDict["Headers"] as? [String: String] ?? [:]

                var events: [WebhookEventType] = []
                if let eventStrings = endpointDict["Events"] as? [String] {
                    for eventString in eventStrings {
                        if let event = WebhookEventType(rawValue: eventString) {
                            events.append(event)
                        }
                    }
                }
                // If no events specified, send all events
                if events.isEmpty {
                    events = WebhookEventType.allCases
                }

                endpoints.append(WebhookEndpoint(
                    url: url,
                    template: template,
                    customTemplate: customTemplate,
                    secret: secret,
                    events: events,
                    headers: headers
                ))
            }
        }

        return WebhookConfiguration(
            enabled: enabled,
            endpoints: endpoints,
            retryAttempts: retryAttempts,
            retryDelaySeconds: retryDelaySeconds,
            timeoutSeconds: timeoutSeconds,
            includeDeviceInfo: includeDeviceInfo,
            includeUserInfo: includeUserInfo
        )
    }

    private static func resolveSecret(_ secret: String?) -> String? {
        guard let secret = secret else { return nil }

        // Support environment variable substitution: ${ENV_VAR_NAME}
        if secret.hasPrefix("${") && secret.hasSuffix("}") {
            let envVarName = String(secret.dropFirst(2).dropLast(1))
            return ProcessInfo.processInfo.environment[envVarName]
        }

        return secret
    }
}

// MARK: - Webhook Payload

struct WebhookPayload: Codable {
    let event: String
    let eventDescription: String
    let timestamp: String
    let data: [String: String]
    let device: DeviceInfo?
    let user: UserInfo?

    struct DeviceInfo: Codable {
        let computerName: String
        let serialNumber: String
        let osVersion: String
        let osBuild: String
    }

    struct UserInfo: Codable {
        let username: String
        let fullName: String
    }
}

// MARK: - Webhook Manager

final class WebhookManager {
    static let shared = WebhookManager()

    private var configuration: WebhookConfiguration?
    private let queue = DispatchQueue(label: "com.ddm.webhook", qos: .utility)
    private let dateFormatter: ISO8601DateFormatter
    private var deviceInfo: WebhookPayload.DeviceInfo?
    private var userInfo: WebhookPayload.UserInfo?

    private init() {
        dateFormatter = ISO8601DateFormatter()
        dateFormatter.formatOptions = [.withInternetDateTime]
    }

    // MARK: - Configuration

    func configure(from defaults: UserDefaults) {
        configuration = WebhookConfiguration.load(from: defaults)

        if let config = configuration, config.enabled {
            Logger.shared.verbose("Webhook integration enabled with \(config.endpoints.count) endpoint(s)")

            // Pre-fetch device and user info
            if config.includeDeviceInfo {
                deviceInfo = fetchDeviceInfo()
            }
            if config.includeUserInfo {
                userInfo = fetchUserInfo()
            }
        }
    }

    // MARK: - Send Events

    func send(event: WebhookEventType, data: [String: String] = [:]) {
        guard let config = configuration, config.enabled else { return }

        queue.async { [weak self] in
            self?.sendEventToEndpoints(event: event, data: data)
        }
    }

    private func sendEventToEndpoints(event: WebhookEventType, data: [String: String]) {
        guard let config = configuration else { return }

        for endpoint in config.endpoints {
            // Check if this endpoint wants this event
            guard endpoint.events.contains(event) else { continue }

            sendToEndpoint(endpoint, event: event, data: data)
        }
    }

    private func sendToEndpoint(_ endpoint: WebhookConfiguration.WebhookEndpoint, event: WebhookEventType, data: [String: String]) {
        guard let config = configuration else { return }

        let payload = WebhookPayload(
            event: event.rawValue,
            eventDescription: event.description,
            timestamp: dateFormatter.string(from: Date()),
            data: data,
            device: config.includeDeviceInfo ? deviceInfo : nil,
            user: config.includeUserInfo ? userInfo : nil
        )

        guard let payloadData = formatPayload(payload, template: endpoint.template, customTemplate: endpoint.customTemplate) else {
            Logger.shared.verbose("Failed to format webhook payload for \(endpoint.url)")
            return
        }

        var attempt = 0
        var lastError: Error?

        while attempt < config.retryAttempts {
            attempt += 1

            if let error = sendRequest(to: endpoint, payload: payloadData) {
                lastError = error
                Logger.shared.verbose("Webhook attempt \(attempt) failed: \(error.localizedDescription)")

                if attempt < config.retryAttempts {
                    // Exponential backoff
                    let delay = config.retryDelaySeconds * Int(pow(2.0, Double(attempt - 1)))
                    Thread.sleep(forTimeInterval: Double(delay))
                }
            } else {
                Logger.shared.verbose("Webhook sent successfully to \(endpoint.url) (attempt \(attempt))")
                return
            }
        }

        Logger.shared.error("Webhook failed after \(config.retryAttempts) attempts: \(lastError?.localizedDescription ?? "Unknown error")")
        AuditLogger.shared.logError(code: 601, message: "Webhook delivery failed to \(endpoint.url)")
    }

    private func sendRequest(to endpoint: WebhookConfiguration.WebhookEndpoint, payload: Data) -> Error? {
        guard let url = URL(string: endpoint.url) else {
            return NSError(domain: "WebhookManager", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid URL"])
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = payload
        request.timeoutInterval = Double(configuration?.timeoutSeconds ?? 30)

        // Set content type based on template
        switch endpoint.template {
        case .slack, .teams:
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        case .serviceNow:
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
        default:
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }

        // Add custom headers
        for (key, value) in endpoint.headers {
            request.setValue(value, forHTTPHeaderField: key)
        }

        // Add HMAC signature if secret is configured
        if let secret = endpoint.secret,
           let signature = hmacSHA256(data: payload, key: secret) {
            request.setValue("sha256=\(signature)", forHTTPHeaderField: "X-DDM-Signature")
        }

        let semaphore = DispatchSemaphore(value: 0)
        var responseError: Error?

        let task = URLSession.shared.dataTask(with: request) { _, response, error in
            if let error = error {
                responseError = error
            } else if let httpResponse = response as? HTTPURLResponse {
                if !(200...299).contains(httpResponse.statusCode) {
                    responseError = NSError(
                        domain: "WebhookManager",
                        code: httpResponse.statusCode,
                        userInfo: [NSLocalizedDescriptionKey: "HTTP \(httpResponse.statusCode)"]
                    )
                }
            }
            semaphore.signal()
        }

        task.resume()
        semaphore.wait()

        return responseError
    }

    // MARK: - Payload Formatting

    private func formatPayload(_ payload: WebhookPayload, template: WebhookPayloadTemplate, customTemplate: String?) -> Data? {
        switch template {
        case .slack:
            return formatSlackPayload(payload)
        case .teams:
            return formatTeamsPayload(payload)
        case .serviceNow:
            return formatServiceNowPayload(payload)
        case .pagerDuty:
            return formatPagerDutyPayload(payload)
        case .custom:
            return formatCustomPayload(payload, template: customTemplate)
        case .default:
            return formatDefaultPayload(payload)
        }
    }

    private func formatDefaultPayload(_ payload: WebhookPayload) -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try? encoder.encode(payload)
    }

    private func formatSlackPayload(_ payload: WebhookPayload) -> Data? {
        var blocks: [[String: Any]] = []

        // Header
        blocks.append([
            "type": "header",
            "text": [
                "type": "plain_text",
                "text": "DDM Update Reminder: \(payload.eventDescription)",
                "emoji": true
            ]
        ])

        // Event details section
        var fields: [[String: Any]] = [
            ["type": "mrkdwn", "text": "*Event:*\n\(payload.event)"],
            ["type": "mrkdwn", "text": "*Time:*\n\(payload.timestamp)"]
        ]

        // Add device info
        if let device = payload.device {
            fields.append(["type": "mrkdwn", "text": "*Computer:*\n\(device.computerName)"])
            fields.append(["type": "mrkdwn", "text": "*OS:*\n\(device.osVersion) (\(device.osBuild))"])
        }

        blocks.append([
            "type": "section",
            "fields": fields
        ])

        // Add event-specific data
        if !payload.data.isEmpty {
            var dataText = ""
            for (key, value) in payload.data.sorted(by: { $0.key < $1.key }) {
                dataText += "*\(key):* \(value)\n"
            }
            blocks.append([
                "type": "section",
                "text": ["type": "mrkdwn", "text": dataText]
            ])
        }

        let slackPayload: [String: Any] = ["blocks": blocks]
        return try? JSONSerialization.data(withJSONObject: slackPayload)
    }

    private func formatTeamsPayload(_ payload: WebhookPayload) -> Data? {
        var facts: [[String: String]] = [
            ["name": "Event", "value": payload.event],
            ["name": "Time", "value": payload.timestamp]
        ]

        if let device = payload.device {
            facts.append(["name": "Computer", "value": device.computerName])
            facts.append(["name": "Serial", "value": device.serialNumber])
            facts.append(["name": "OS Version", "value": "\(device.osVersion) (\(device.osBuild))"])
        }

        for (key, value) in payload.data.sorted(by: { $0.key < $1.key }) {
            facts.append(["name": key, "value": value])
        }

        let teamsPayload: [String: Any] = [
            "@type": "MessageCard",
            "@context": "https://schema.org/extensions",
            "themeColor": getThemeColor(for: WebhookEventType(rawValue: payload.event)),
            "summary": "DDM Update Reminder: \(payload.eventDescription)",
            "sections": [
                [
                    "activityTitle": "DDM Update Reminder",
                    "activitySubtitle": payload.eventDescription,
                    "facts": facts,
                    "markdown": true
                ]
            ]
        ]

        return try? JSONSerialization.data(withJSONObject: teamsPayload)
    }

    private func formatServiceNowPayload(_ payload: WebhookPayload) -> Data? {
        var record: [String: Any] = [
            "short_description": "DDM Update Reminder: \(payload.eventDescription)",
            "description": buildServiceNowDescription(payload),
            "category": "software",
            "subcategory": "os_update",
            "urgency": getServiceNowUrgency(for: WebhookEventType(rawValue: payload.event)),
            "impact": "3"
        ]

        if let device = payload.device {
            record["cmdb_ci"] = device.serialNumber
            record["u_computer_name"] = device.computerName
        }

        if let user = payload.user {
            record["caller_id"] = user.username
        }

        return try? JSONSerialization.data(withJSONObject: record)
    }

    private func formatPagerDutyPayload(_ payload: WebhookPayload) -> Data? {
        let severity = getPagerDutySeverity(for: WebhookEventType(rawValue: payload.event))

        var customDetails: [String: String] = payload.data
        if let device = payload.device {
            customDetails["computer_name"] = device.computerName
            customDetails["serial_number"] = device.serialNumber
            customDetails["os_version"] = device.osVersion
            customDetails["os_build"] = device.osBuild
        }

        let pagerDutyPayload: [String: Any] = [
            "routing_key": "", // Should be set via headers or custom template
            "event_action": "trigger",
            "dedup_key": "ddm-\(payload.device?.serialNumber ?? "unknown")-\(payload.event)",
            "payload": [
                "summary": "DDM Update Reminder: \(payload.eventDescription)",
                "timestamp": payload.timestamp,
                "severity": severity,
                "source": payload.device?.computerName ?? "unknown",
                "component": "DDMmacOSUpdateReminder",
                "group": "macos_updates",
                "class": payload.event,
                "custom_details": customDetails
            ]
        ]

        return try? JSONSerialization.data(withJSONObject: pagerDutyPayload)
    }

    private func formatCustomPayload(_ payload: WebhookPayload, template: String?) -> Data? {
        guard let template = template else {
            return formatDefaultPayload(payload)
        }

        var result = template

        // Replace placeholders
        result = result.replacingOccurrences(of: "{{event}}", with: payload.event)
        result = result.replacingOccurrences(of: "{{event_description}}", with: payload.eventDescription)
        result = result.replacingOccurrences(of: "{{timestamp}}", with: payload.timestamp)

        if let device = payload.device {
            result = result.replacingOccurrences(of: "{{computer_name}}", with: device.computerName)
            result = result.replacingOccurrences(of: "{{serial_number}}", with: device.serialNumber)
            result = result.replacingOccurrences(of: "{{os_version}}", with: device.osVersion)
            result = result.replacingOccurrences(of: "{{os_build}}", with: device.osBuild)
        }

        if let user = payload.user {
            result = result.replacingOccurrences(of: "{{username}}", with: user.username)
            result = result.replacingOccurrences(of: "{{full_name}}", with: user.fullName)
        }

        // Replace data placeholders
        for (key, value) in payload.data {
            result = result.replacingOccurrences(of: "{{data.\(key)}}", with: value)
        }

        return result.data(using: .utf8)
    }

    // MARK: - Helper Methods

    private func getThemeColor(for event: WebhookEventType?) -> String {
        switch event {
        case .deadlineReached, .deferralsExhausted, .error:
            return "FF0000"  // Red
        case .userDeferred, .userSnoozed:
            return "FFA500"  // Orange
        case .updateCompleted, .userOpenedUpdate:
            return "00FF00"  // Green
        default:
            return "0078D7"  // Blue
        }
    }

    private func getServiceNowUrgency(for event: WebhookEventType?) -> String {
        switch event {
        case .deadlineReached, .deferralsExhausted:
            return "1"  // High
        case .error:
            return "2"  // Medium
        default:
            return "3"  // Low
        }
    }

    private func getPagerDutySeverity(for event: WebhookEventType?) -> String {
        switch event {
        case .deadlineReached:
            return "critical"
        case .deferralsExhausted, .error:
            return "error"
        case .userDeferred, .userSnoozed:
            return "warning"
        default:
            return "info"
        }
    }

    private func buildServiceNowDescription(_ payload: WebhookPayload) -> String {
        var description = "Event: \(payload.eventDescription)\n"
        description += "Time: \(payload.timestamp)\n\n"

        if let device = payload.device {
            description += "Device Information:\n"
            description += "- Computer: \(device.computerName)\n"
            description += "- Serial: \(device.serialNumber)\n"
            description += "- OS: \(device.osVersion) (\(device.osBuild))\n\n"
        }

        if !payload.data.isEmpty {
            description += "Event Details:\n"
            for (key, value) in payload.data.sorted(by: { $0.key < $1.key }) {
                description += "- \(key): \(value)\n"
            }
        }

        return description
    }

    private func hmacSHA256(data: Data, key: String) -> String? {
        guard let keyData = key.data(using: .utf8) else {
            Logger.shared.error("Security: Failed to encode HMAC key as UTF-8")
            return nil
        }

        var hmac = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))

        keyData.withUnsafeBytes { keyBytes in
            data.withUnsafeBytes { dataBytes in
                CCHmac(
                    CCHmacAlgorithm(kCCHmacAlgSHA256),
                    keyBytes.baseAddress,
                    keyData.count,
                    dataBytes.baseAddress,
                    data.count,
                    &hmac
                )
            }
        }

        return hmac.map { String(format: "%02x", $0) }.joined()
    }

    private func fetchDeviceInfo() -> WebhookPayload.DeviceInfo {
        let computerName = Host.current().localizedName ?? "Unknown"

        // Get serial number
        var serialNumber = "Unknown"
        let platformExpert = IOServiceGetMatchingService(
            kIOMainPortDefault,
            IOServiceMatching("IOPlatformExpertDevice")
        )
        if platformExpert != 0 {
            if let serialNumberAsCFString = IORegistryEntryCreateCFProperty(
                platformExpert,
                kIOPlatformSerialNumberKey as CFString,
                kCFAllocatorDefault,
                0
            )?.takeUnretainedValue() as? String {
                serialNumber = serialNumberAsCFString
            }
            IOObjectRelease(platformExpert)
        }

        // Get OS version
        let osVersion = ProcessInfo.processInfo.operatingSystemVersion
        let osVersionString = "\(osVersion.majorVersion).\(osVersion.minorVersion).\(osVersion.patchVersion)"

        // Get build number
        var size = 0
        sysctlbyname("kern.osversion", nil, &size, nil, 0)
        var build = [CChar](repeating: 0, count: size)
        sysctlbyname("kern.osversion", &build, &size, nil, 0)
        let osBuild = String(cString: build)

        return WebhookPayload.DeviceInfo(
            computerName: computerName,
            serialNumber: serialNumber,
            osVersion: osVersionString,
            osBuild: osBuild
        )
    }

    private func fetchUserInfo() -> WebhookPayload.UserInfo {
        let username = NSUserName()
        let fullName = NSFullUserName()

        return WebhookPayload.UserInfo(
            username: username,
            fullName: fullName
        )
    }

    // MARK: - Convenience Methods

    func sendEnforcementDetected(version: String, deadline: Date, daysRemaining: Int) {
        send(event: .enforcementDetected, data: [
            "target_version": version,
            "deadline": dateFormatter.string(from: deadline),
            "days_remaining": String(daysRemaining)
        ])
    }

    func sendDialogShown(deferralsRemaining: Int, urgencyWindow: String) {
        send(event: .dialogShown, data: [
            "deferrals_remaining": String(deferralsRemaining),
            "urgency_window": urgencyWindow
        ])
    }

    func sendUserDeferred(deferralsRemaining: Int) {
        send(event: .userDeferred, data: [
            "deferrals_remaining": String(deferralsRemaining)
        ])
    }

    func sendUserSnoozed(snoozeMinutes: Int) {
        send(event: .userSnoozed, data: [
            "snooze_minutes": String(snoozeMinutes)
        ])
    }

    func sendUserOpenedUpdate() {
        send(event: .userOpenedUpdate)
    }

    func sendAutoOpenedUpdate() {
        send(event: .autoOpenedUpdate)
    }

    func sendDeferralsExhausted(behavior: String) {
        send(event: .deferralsExhausted, data: [
            "behavior": behavior
        ])
    }

    func sendDeadlineReached() {
        send(event: .deadlineReached)
    }

    func sendUpdateCompleted(oldVersion: String, newVersion: String) {
        send(event: .updateCompleted, data: [
            "old_version": oldVersion,
            "new_version": newVersion
        ])
    }

    func sendError(code: Int, message: String) {
        send(event: .error, data: [
            "error_code": String(code),
            "error_message": message
        ])
    }
}
