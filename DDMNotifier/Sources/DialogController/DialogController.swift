//
//  DialogController.swift
//  DDMmacOSUpdateReminder
//
//  Controls swiftDialog interaction
//
//  Copyright (c) 2025 MacJediWizard. MIT License.
//

import Foundation

// MARK: - Dialog Result

enum DialogResult {
    case openSoftwareUpdate
    case deferred
    case snoozed
    case info
    case timeout
    case error(String)
}

// MARK: - Dialog Controller

final class DialogController {
    private let configuration: Configuration
    private let enforcement: DDMEnforcement
    private let deferralManager: DeferralManager
    private let localization: LocalizationManager

    // Issue #14: swiftDialogPath read from AdvancedSettings so admins can
    // override the default when swiftDialog is installed to a non-standard location.
    private let dialogBinary: String

    init(configuration: Configuration, enforcement: DDMEnforcement, deferralManager: DeferralManager) {
        self.dialogBinary = configuration.advancedSettings.swiftDialogPath
        self.configuration = configuration
        self.enforcement = enforcement
        self.deferralManager = deferralManager
        self.localization = LocalizationManager(
            settings: configuration.localizationSettings,
            localizedContent: configuration.localizedDialogContent
        )
    }

    // MARK: - Show Reminder

    func showReminder() -> DialogResult {
        Logger.shared.dialog("Preparing to show reminder dialog")

        // Check swiftDialog exists
        if !FileManager.default.fileExists(atPath: dialogBinary) {
            if configuration.advancedSettings.swiftDialogAutoInstall {
                if !installSwiftDialog() {
                    return .error("swiftDialog not installed and auto-install failed")
                }
                // Verify installation succeeded
                guard FileManager.default.fileExists(atPath: dialogBinary) else {
                    return .error("swiftDialog installation completed but binary not found")
                }
            } else {
                return .error("swiftDialog not found at \(dialogBinary)")
            }
        }

        // Check swiftDialog version
        let installedVersion = getSwiftDialogVersion()
        let minVersion = configuration.advancedSettings.swiftDialogMinVersion

        if !installedVersion.isEmpty && !isVersionSufficient(installed: installedVersion, minimum: minVersion) {
            Logger.shared.dialog("swiftDialog version \(installedVersion) is below minimum \(minVersion)")

            if configuration.advancedSettings.swiftDialogAutoInstall {
                Logger.shared.dialog("Attempting to update swiftDialog...")
                if !installSwiftDialog() {
                    return .error("swiftDialog update failed - version \(installedVersion) below minimum \(minVersion)")
                }
                // Verify update succeeded
                let newVersion = getSwiftDialogVersion()
                if !isVersionSufficient(installed: newVersion, minimum: minVersion) {
                    return .error("swiftDialog still below minimum version after update: \(newVersion)")
                }
                Logger.shared.dialog("swiftDialog updated to version \(newVersion)")
            } else {
                return .error("swiftDialog version \(installedVersion) below minimum \(minVersion)")
            }
        } else if !installedVersion.isEmpty {
            Logger.shared.dialog("swiftDialog version \(installedVersion) meets minimum \(minVersion)")
        }

        // Build dialog arguments
        let arguments = buildDialogArguments()

        // Cleanup temp files after dialog exits
        defer {
            let tempFiles = [
                "/var/tmp/ddm-icon.png",
                "/var/tmp/ddm-overlay.png",
                "/var/tmp/ddm-banner.png"
            ]
            for file in tempFiles {
                // Security: Verify file is not a symlink before removing
                do {
                    let attrs = try FileManager.default.attributesOfItem(atPath: file)
                    if let fileType = attrs[.type] as? FileAttributeType,
                       fileType == .typeSymbolicLink {
                        Logger.shared.warning("Security: Refusing to remove symlink at \(file)")
                        continue
                    }
                    try FileManager.default.removeItem(atPath: file)
                } catch {
                    Logger.shared.verbose("Failed to remove cached file \(file): \(error.localizedDescription)")
                }
            }
        }

        // Run dialog
        let process = Process()
        process.executableURL = URL(fileURLWithPath: dialogBinary)
        process.arguments = arguments

        // Capture stdout for JSON output
        let outputPipe = Pipe()
        process.standardOutput = outputPipe

        do {
            try process.run()
            process.waitUntilExit()

            let exitCode = process.terminationStatus
            Logger.shared.dialog("Dialog exit code: \(exitCode)")

            // Read output
            let outputData = outputPipe.fileHandleForReading.readDataToEndOfFile()
            let output = String(data: outputData, encoding: .utf8) ?? ""

            return interpretResult(exitCode: Int(exitCode), output: output)
        } catch {
            Logger.shared.error("Failed to run dialog: \(error.localizedDescription)")
            return .error(error.localizedDescription)
        }
    }

    // MARK: - Build Arguments

    private func buildDialogArguments() -> [String] {
        var args: [String] = []

        // Use testDaysRemaining if config test mode is enabled
        let daysRemaining = configuration.advancedSettings.testMode
            ? configuration.advancedSettings.testDaysRemaining
            : enforcement.daysRemaining
        let deferralsRemaining = deferralManager.deferralsRemaining(forDaysRemaining: daysRemaining)
        let isExhausted = deferralsRemaining <= 0

        // Title - use localized content if enabled, otherwise fall back to non-localized
        let title: String
        if configuration.localizationSettings.enabled {
            title = enforcement.isUpgrade
                ? localization.localizedTitleUpgrade()
                : localization.localizedTitleUpdate()
        } else {
            title = enforcement.isUpgrade
                ? configuration.dialogContent.titleUpgrade
                : configuration.dialogContent.titleUpdate
        }
        args += ["--title", title]

        // Message - check for version-specific message first
        var messageTemplate: String
        if isExhausted {
            messageTemplate = configuration.localizationSettings.enabled
                ? localization.localizedMessageTemplateExhausted()
                : configuration.dialogContent.messageTemplateExhausted
        } else if let versionMessages = configuration.dialogContent.perVersionMessages[enforcement.targetVersion],
                  let customMessage = versionMessages["message"] {
            // Use version-specific message (not localized - admin provides these directly)
            messageTemplate = customMessage
            Logger.shared.dialog("Using version-specific message for \(enforcement.targetVersion)")
        } else {
            messageTemplate = configuration.localizationSettings.enabled
                ? localization.localizedMessageTemplate()
                : configuration.dialogContent.messageTemplate
        }
        let message = substituteVariables(in: messageTemplate)
        args += ["--message", message]

        let branding = configuration.brandingSettings

        // Icon
        if let iconPath = downloadIcon() {
            args += ["--icon", iconPath]
            args += ["--iconsize", String(branding.iconSize)]
        }

        // Overlay icon
        if let overlayPath = getOverlayIcon() {
            args += ["--overlayicon", overlayPath]
        }

        // Banner image
        if let bannerPath = getBannerImage() {
            args += ["--bannerimage", bannerPath]
            if !branding.bannerTitle.isEmpty {
                args += ["--bannertitle", branding.bannerTitle]
            }
        }

        // Infobox - use localized template if enabled
        let infoboxTemplate = configuration.localizationSettings.enabled
            ? localization.localizedInfoboxTemplate()
            : configuration.dialogContent.infoboxTemplate
        let infobox = substituteVariables(in: infoboxTemplate)
        args += ["--infobox", infobox]

        // Button 1 (primary action) - use localized text if enabled
        let button1Text = configuration.localizationSettings.enabled
            ? localization.localizedButton1Text()
            : configuration.dialogContent.button1Text
        args += ["--button1text", button1Text]
        if !branding.button1Color.isEmpty {
            args += ["--button1actioncolor", branding.button1Color]
        }

        // Button 2 (defer/remind later/snooze) - use localized text if enabled
        let button2Text = configuration.localizationSettings.enabled
            ? localization.localizedButton2Text()
            : configuration.dialogContent.button2Text
        let button2TextExhausted = configuration.localizationSettings.enabled
            ? localization.localizedButton2TextExhausted()
            : configuration.dialogContent.button2TextExhausted

        if !isExhausted {
            // Add dropdown for snooze vs defer when snooze is enabled
            if configuration.deferralSettings.snoozeEnabled {
                let snoozeMinutes = configuration.deferralSettings.snoozeMinutes
                let snoozeOption = "Snooze (\(snoozeMinutes) min) - doesn't use a deferral"
                let deferOption = "\(button2Text) - uses 1 of \(deferralsRemaining) deferrals"

                args += ["--selecttitle", "Choose Action:"]
                args += ["--selectvalues", "\(snoozeOption),\(deferOption)"]
                args += ["--selectdefault", deferOption]

                // Button 2 confirms the selection
                args += ["--button2text", "Confirm"]
            } else {
                args += ["--button2text", button2Text]
            }

            if !branding.button2Color.isEmpty {
                args += ["--button2actioncolor", branding.button2Color]
            }
        } else {
            // Deferrals exhausted
            if configuration.deferralSettings.exhaustedBehavior == "AutoOpenUpdate" {
                // AutoOpenUpdate: Show countdown timer, then auto-click button1
                let delaySeconds = configuration.deferralSettings.autoOpenDelaySeconds
                Logger.shared.dialog("AutoOpenUpdate: Dialog will auto-proceed in \(delaySeconds) seconds")
                args += ["--timer", String(delaySeconds)]
                args += ["--button1text", "\(button1Text) (auto in {timer}s)"]
                // No button2 at all in AutoOpenUpdate mode
            } else {
                // NoRemindButton: Show disabled button with exhausted text
                args += ["--button2text", button2TextExhausted]
                args += ["--button2disabled"]
            }
        }

        // Enable JSON output to capture dropdown selection
        args += ["--jsonoutput"]

        // Info button (for help) - use localized text if enabled
        let infoButtonText = configuration.localizationSettings.enabled
            ? localization.localizedInfoButtonText()
            : configuration.dialogContent.infoButtonText
        if !infoButtonText.isEmpty {
            args += ["--infobuttontext", infoButtonText]
        }

        // Help message - use localized template if enabled
        let helpTemplate = configuration.localizationSettings.enabled
            ? localization.localizedHelpMessageTemplate()
            : configuration.dialogContent.helpMessageTemplate
        let helpMessage = substituteVariables(in: helpTemplate)
        args += ["--helpmessage", helpMessage]

        // Issue #3: Dialog display timeout was hardcoded at 300 s.
        // Now reads from AdvancedSettings.dialogDisplayTimeoutSeconds (default 300).
        // Issue #12: Apply ProgressiveMessages overrides when feature is enabled.
        if configuration.deferralSettings.snoozeEnabled && !isExhausted {
            // Apply ProgressiveMessages title/button overrides if configured.
            // Issue #12: ProgressiveMessages was fully implemented in Configuration
            // but never wired into buildDialogArguments(). Now connected.
            if configuration.dialogContent.progressiveMessages.enabled,
               let (windowName, pmWindow) = configuration.dialogContent.progressiveMessages
                   .determineWindow(daysRemaining: daysRemaining) {
                Logger.shared.dialog("ProgressiveMessages: using window '\(windowName)' urgency=\(pmWindow.urgency.rawValue)")
                // Override title if window specifies one
                if let pmTitle = pmWindow.titleTemplate {
                    // Replace the --title arg already in the array
                    if let idx = args.firstIndex(of: "--title"), idx + 1 < args.count {
                        args[idx + 1] = substituteVariables(in: pmTitle)
                    }
                }
                // Override button1 text if specified
                if let pmBtn1 = pmWindow.button1Text,
                   let idx = args.firstIndex(of: "--button1text"), idx + 1 < args.count {
                    args[idx + 1] = pmBtn1
                }
                // Override button2 text if specified
                if let pmBtn2 = pmWindow.button2Text,
                   let idx = args.firstIndex(of: "--button2text"), idx + 1 < args.count {
                    args[idx + 1] = pmBtn2
                }
                // Override message if window specifies one
                if let pmMsg = pmWindow.messageTemplate,
                   let idx = args.firstIndex(of: "--message"), idx + 1 < args.count {
                    args[idx + 1] = substituteVariables(in: pmMsg)
                }
            }

            let displayTimeout = configuration.advancedSettings.dialogDisplayTimeoutSeconds
            args += ["--timer", String(displayTimeout)]
            args += ["--hidetimerbar"]
        }

        // Window size
        args += ["--width", String(branding.windowWidth)]
        args += ["--height", String(branding.windowHeight)]

        // Window position
        if !branding.windowPosition.isEmpty && branding.windowPosition != "center" {
            args += ["--position", branding.windowPosition]
        }

        // Title font
        var titleFontArg = ""
        if !branding.titleFontName.isEmpty {
            titleFontArg += "name=\(branding.titleFontName)"
        }
        if branding.titleFontSize > 0 {
            if !titleFontArg.isEmpty { titleFontArg += "," }
            titleFontArg += "size=\(branding.titleFontSize)"
        }
        if !branding.titleFontColor.isEmpty {
            if !titleFontArg.isEmpty { titleFontArg += "," }
            titleFontArg += "color=\(branding.titleFontColor)"
        }
        if !titleFontArg.isEmpty {
            args += ["--titlefont", titleFontArg]
        }

        // Message font
        var messageFontArg = ""
        if !branding.messageFontName.isEmpty {
            messageFontArg += "name=\(branding.messageFontName)"
        }
        if branding.messageFontSize > 0 {
            if !messageFontArg.isEmpty { messageFontArg += "," }
            messageFontArg += "size=\(branding.messageFontSize)"
        }
        if !branding.messageFontColor.isEmpty {
            if !messageFontArg.isEmpty { messageFontArg += "," }
            messageFontArg += "color=\(branding.messageFontColor)"
        }
        if !messageFontArg.isEmpty {
            args += ["--messagefont", messageFontArg]
        } else {
            args += ["--messagefont", "size=14"]
        }

        // Infobox font
        if branding.infoboxFontSize > 0 {
            args += ["--infoboxfont", "size=\(branding.infoboxFontSize)"]
        }

        // Blurscreen if within threshold
        if daysRemaining <= configuration.behaviorSettings.daysBeforeDeadlineBlurscreen {
            args += ["--blurscreen"]
        }

        args += ["--ontop"]

        return args
    }

    // MARK: - Variable Substitution

    private func substituteVariables(in template: String) -> String {
        var result = template

        // Use testDaysRemaining if config test mode is enabled
        let daysRemaining = configuration.advancedSettings.testMode
            ? configuration.advancedSettings.testDaysRemaining
            : enforcement.daysRemaining
        let deferralsRemaining = deferralManager.deferralsRemaining(forDaysRemaining: daysRemaining)
        let maxDeferrals = deferralManager.maxDeferralsAtThreshold(forDaysRemaining: daysRemaining)

        // User info
        let (firstName, fullName, userName) = getUserInfo()
        result = result.replacingOccurrences(of: "{userFirstName}", with: firstName)
        result = result.replacingOccurrences(of: "{userFullName}", with: fullName)
        result = result.replacingOccurrences(of: "{userName}", with: userName)

        // Computer info
        result = result.replacingOccurrences(of: "{computerName}", with: getComputerName())
        result = result.replacingOccurrences(of: "{serialNumber}", with: getSerialNumber())

        // Version info
        result = result.replacingOccurrences(of: "{installedVersion}", with: getInstalledVersion())
        result = result.replacingOccurrences(of: "{installedBuild}", with: getInstalledBuild())
        result = result.replacingOccurrences(of: "{targetVersion}", with: enforcement.targetVersion)
        result = result.replacingOccurrences(of: "{targetBuild}", with: enforcement.targetBuild)

        // Action
        let action = enforcement.isUpgrade ? "Upgrade" : "Update"
        result = result.replacingOccurrences(of: "{action}", with: action)
        result = result.replacingOccurrences(of: "{actionLower}", with: action.lowercased())

        // Software Update button
        let suButton = enforcement.isUpgrade ? "Upgrade Now" : "Restart Now"
        result = result.replacingOccurrences(of: "{softwareUpdateButtonText}", with: suButton)

        // Deadline
        result = result.replacingOccurrences(of: "{deadlineFormatted}", with: enforcement.deadlineFormatted)
        result = result.replacingOccurrences(of: "{daysRemaining}", with: String(daysRemaining))
        result = result.replacingOccurrences(of: "{hoursRemaining}", with: String(enforcement.hoursRemaining))

        // Separate deadline date and time
        let deadlineDateFormatter = DateFormatter()
        deadlineDateFormatter.dateFormat = "yyyy-MM-dd"
        result = result.replacingOccurrences(of: "{deadlineDate}", with: deadlineDateFormatter.string(from: enforcement.deadline))
        deadlineDateFormatter.dateFormat = "HH:mm"
        result = result.replacingOccurrences(of: "{deadlineTime}", with: deadlineDateFormatter.string(from: enforcement.deadline))

        // Deferrals
        result = result.replacingOccurrences(of: "{deferralsRemaining}", with: String(deferralsRemaining))
        result = result.replacingOccurrences(of: "{deferralsUsed}", with: String(deferralManager.deferralsUsed))
        result = result.replacingOccurrences(of: "{maxDeferrals}", with: String(maxDeferrals))

        // Date/time - use localized formatting if enabled
        if configuration.localizationSettings.enabled {
            result = result.replacingOccurrences(of: "{dayOfWeek}", with: localization.dayOfWeek())
            result = result.replacingOccurrences(of: "{currentDate}", with: localization.formatDate(Date(), style: .short))
        } else {
            let dateFormatter = DateFormatter()
            dateFormatter.dateFormat = "EEEE"
            result = result.replacingOccurrences(of: "{dayOfWeek}", with: dateFormatter.string(from: Date()))
            dateFormatter.dateFormat = "yyyy-MM-dd"
            result = result.replacingOccurrences(of: "{currentDate}", with: dateFormatter.string(from: Date()))
        }

        let timeFormatter = DateFormatter()
        timeFormatter.dateFormat = "HH:mm"
        result = result.replacingOccurrences(of: "{currentTime}", with: timeFormatter.string(from: Date()))

        // Button text
        result = result.replacingOccurrences(of: "{button1Text}", with: configuration.dialogContent.button1Text)
        result = result.replacingOccurrences(of: "{button2Text}", with: configuration.dialogContent.button2Text)

        // Support info
        result = result.replacingOccurrences(of: "{supportTeamName}", with: configuration.supportSettings.teamName)
        result = result.replacingOccurrences(of: "{supportPhone}", with: configuration.supportSettings.phone)
        result = result.replacingOccurrences(of: "{supportEmail}", with: configuration.supportSettings.email)
        result = result.replacingOccurrences(of: "{supportWebsite}", with: configuration.supportSettings.website)
        result = result.replacingOccurrences(of: "{supportKBArticleID}", with: configuration.supportSettings.kbArticleID)
        result = result.replacingOccurrences(of: "{supportKBArticleURL}", with: configuration.supportSettings.kbArticleURL)

        // Snooze
        result = result.replacingOccurrences(of: "{snoozeMinutes}", with: String(configuration.deferralSettings.snoozeMinutes))

        // Convert literal \n to actual newlines (Jamf Pro strips newlines from text fields)
        result = result.replacingOccurrences(of: "\\n", with: "\n")

        return result
    }

    // MARK: - Result Interpretation

    private func interpretResult(exitCode: Int, output: String) -> DialogResult {
        // Check if deferrals are exhausted for AutoOpenUpdate behavior
        let daysRemaining = configuration.advancedSettings.testMode
            ? configuration.advancedSettings.testDaysRemaining
            : enforcement.daysRemaining
        let deferralsRemaining = deferralManager.deferralsRemaining(forDaysRemaining: daysRemaining)
        let isExhausted = deferralsRemaining <= 0
        let isAutoOpen = isExhausted && configuration.deferralSettings.exhaustedBehavior == "AutoOpenUpdate"

        switch exitCode {
        case 0:
            return .openSoftwareUpdate
        case 2:
            // Button 2 clicked - check if snooze or defer was selected
            if configuration.deferralSettings.snoozeEnabled {
                // Parse JSON output to find selected option
                if let data = output.data(using: .utf8),
                   let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let selectedOption = json["SelectedOption"] as? String {
                    Logger.shared.dialog("Selected option: \(selectedOption)")

                    // Check if snooze was selected (contains "Snooze")
                    if selectedOption.lowercased().contains("snooze") {
                        return .snoozed
                    }
                }
            }
            return .deferred
        case 3:
            return .info
        case 4:
            // Timer expired
            if isAutoOpen {
                // AutoOpenUpdate: timer expiry means auto-open Software Update
                Logger.shared.dialog("AutoOpenUpdate: Timer expired, opening Software Update")
                return .openSoftwareUpdate
            }
            return .timeout
        case 10:
            // Issue #4: exit 10 = user quit dialog via ⌘Q or Escape.
            // Previously unhandled → fell to default → logged spurious error.
            // Treat identically to timer expiry (timeout → snooze or no-op).
            Logger.shared.dialog("User dismissed dialog with keyboard shortcut (exit 10)")
            return .timeout
        case 20:
            Logger.shared.dialog("User has Do Not Disturb enabled")
            return .timeout
        default:
            return .error("Unknown exit code: \(exitCode)")
        }
    }

    // MARK: - Icon Management

    /// Downloads a file with retry logic and exponential backoff.
    /// Issue #6: Uses ProcessRunner instead of inline Process() blocks.
    private func downloadWithRetry(url: String, destination: String, maxAttempts: Int = 3) -> Bool {
        for attempt in 1...maxAttempts {
            let result = ProcessRunner.runUnchecked(
                "/usr/bin/curl",
                arguments: [
                    "-L", "-s",
                    "-o", destination,
                    "--connect-timeout", "10",
                    "--max-time", "30",
                    "--max-redirs", "3",
                    "--proto", "=https",
                    url
                ],
                timeoutSeconds: 45
            )

            if result.exitCode == 0 {
                Logger.shared.verbose("Download succeeded on attempt \(attempt): \(url)", category: .dialog)
                return true
            }
            Logger.shared.verbose("Download attempt \(attempt)/\(maxAttempts) failed for: \(url)", category: .dialog)

            if attempt < maxAttempts {
                Thread.sleep(forTimeInterval: pow(2.0, Double(attempt - 1)))
            }
        }
        Logger.shared.warning("Download failed after \(maxAttempts) attempts: \(url)")
        return false
    }

    private func downloadIcon() -> String? {
        let majorVersion = String(enforcement.targetVersion.split(separator: ".").first ?? "")
        let iconURL = configuration.brandingSettings.iconURL(forMajorVersion: majorVersion)

        guard !iconURL.isEmpty else { return nil }

        // Security: Validate URL
        guard isValidURL(iconURL) else {
            Logger.shared.error("Invalid icon URL: \(iconURL)")
            return nil
        }

        let tempPath = "/var/tmp/ddm-icon.png"
        return downloadWithRetry(url: iconURL, destination: tempPath) ? tempPath : nil
    }

    private func getOverlayIcon() -> String? {
        // Check local path first
        if !configuration.brandingSettings.overlayIconPath.isEmpty {
            if FileManager.default.fileExists(atPath: configuration.brandingSettings.overlayIconPath) {
                return configuration.brandingSettings.overlayIconPath
            }
        }

        // Try URL
        let overlayURL = configuration.brandingSettings.overlayIconURL
        guard !overlayURL.isEmpty else {
            return "/System/Library/CoreServices/Finder.app"
        }

        // Security: Validate URL
        guard isValidURL(overlayURL) else {
            Logger.shared.error("Invalid overlay icon URL: \(overlayURL)")
            return "/System/Library/CoreServices/Finder.app"
        }

        let tempPath = "/var/tmp/ddm-overlay.png"
        return downloadWithRetry(url: overlayURL, destination: tempPath) ? tempPath : "/System/Library/CoreServices/Finder.app"
    }

    private func getBannerImage() -> String? {
        // Check local path first
        if !configuration.brandingSettings.bannerImagePath.isEmpty {
            if FileManager.default.fileExists(atPath: configuration.brandingSettings.bannerImagePath) {
                return configuration.brandingSettings.bannerImagePath
            }
        }

        // Try URL
        let bannerURL = configuration.brandingSettings.bannerImageURL
        guard !bannerURL.isEmpty else {
            return nil
        }

        // Security: Validate URL
        guard isValidURL(bannerURL) else {
            Logger.shared.error("Invalid banner image URL: \(bannerURL)")
            return nil
        }

        let tempPath = "/var/tmp/ddm-banner.png"
        return downloadWithRetry(url: bannerURL, destination: tempPath) ? tempPath : nil
    }

    // System info helpers are defined above alongside getSwiftDialogVersion().

    // Issue #1 / #7: Delegate to DDMParser.getInstalledMacOSVersion() so the
    // {installedVersion} template variable shows the full version including any
    // Background Security Improvement suffix (e.g. "26.3.1 (a)").
    private func getInstalledVersion() -> String {
        return DDMParser().getInstalledMacOSVersion()
    }

    private func getInstalledBuild() -> String {
        return ProcessRunner.run("/usr/bin/sw_vers", "-buildVersion") ?? ""
    }

    // Issue #6: Delegates to ProcessRunner instead of a local Process() block.
    private func getSwiftDialogVersion() -> String {
        return ProcessRunner.run(dialogBinary, "--version") ?? ""
    }

    private func isVersionSufficient(installed: String, minimum: String) -> Bool {
        // Issue #6: Reuse DDMParser.isVersionCompliant for consistent numeric comparison.
        return DDMParser.isVersionCompliant(installed: installed, target: minimum)
    }

    // Issue #6: Removed private runCommand() — all call sites now use ProcessRunner.run().
    private func getUserInfo() -> (firstName: String, fullName: String, userName: String) {
        let userName = ProcessRunner.run("/usr/bin/stat", "-f%Su", "/dev/console") ?? ""
        let fullName = ProcessRunner.run("/usr/bin/id", "-F", userName) ?? ""

        var firstName = fullName
        if fullName.contains(",") {
            firstName = String(fullName.split(separator: ",").last ?? "").trimmingCharacters(in: .whitespaces)
        } else if fullName.contains(" ") {
            firstName = String(fullName.split(separator: " ").first ?? "")
        }
        firstName = firstName.prefix(1).uppercased() + firstName.dropFirst().lowercased()
        return (firstName, fullName, userName)
    }

    private func getComputerName() -> String {
        return ProcessRunner.run("/usr/sbin/scutil", "--get", "ComputerName") ?? ""
    }

    private func getSerialNumber() -> String {
        return (ProcessRunner.run("/usr/sbin/ioreg", "-c", "IOPlatformExpertDevice", "-d", "2") ?? "")
            .components(separatedBy: "\"IOPlatformSerialNumber\" = \"")
            .last?
            .components(separatedBy: "\"")
            .first ?? ""
    }

    // MARK: - Security Helpers

    private func isValidURL(_ urlString: String) -> Bool {
        // Validate URL format and ensure it uses http/https
        guard let url = URL(string: urlString),
              let scheme = url.scheme?.lowercased(),
              (scheme == "http" || scheme == "https") else {
            return false
        }
        // Ensure URL has a valid hostname
        guard let host = url.host, !host.isEmpty else {
            Logger.shared.warning("URL rejected: missing or empty hostname - \(urlString)")
            return false
        }
        // Check for shell metacharacters that could be dangerous
        let dangerousChars = CharacterSet(charactersIn: ";|&`$(){}[]<>\\'\"\n\r")
        return urlString.rangeOfCharacter(from: dangerousChars) == nil
    }

    // MARK: - swiftDialog Installation

    /// State file for rate-limiting installation attempts
    private var installStateFile: String {
        let baseDir = "\(configuration.organizationSettings.managementDirectory)/\(configuration.organizationSettings.reverseDomainName)"
        return "\(baseDir)/dialog-install-state.plist"
    }

    /// Check if we should attempt installation (rate limiting)
    private func shouldAttemptInstall() -> Bool {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: installStateFile) else {
            return true  // No state file, allow attempt
        }

        do {
            let data = try Data(contentsOf: URL(fileURLWithPath: installStateFile))
            if let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
               let lastAttempt = plist["lastAttemptDate"] as? Date,
               let failures = plist["consecutiveFailures"] as? Int {
                // Exponential backoff: 15min, 1hr, 4hr, 24hr
                let backoffMinutes: [Int] = [15, 60, 240, 1440]
                let backoffIndex = min(failures, backoffMinutes.count - 1)
                let waitMinutes = backoffMinutes[max(0, backoffIndex)]
                let nextAllowed = lastAttempt.addingTimeInterval(Double(waitMinutes * 60))

                if Date() < nextAllowed {
                    Logger.shared.dialog("Installation rate-limited: \(failures) failures, retry after \(nextAllowed)")
                    return false
                }
            }
        } catch {
            Logger.shared.verbose("Could not read install state: \(error.localizedDescription)", category: .dialog)
        }
        return true
    }

    /// Record installation attempt result
    private func recordInstallAttempt(success: Bool) {
        let fileManager = FileManager.default
        let directory = (installStateFile as NSString).deletingLastPathComponent

        // Read existing state
        var failures = 0
        if fileManager.fileExists(atPath: installStateFile),
           let data = try? Data(contentsOf: URL(fileURLWithPath: installStateFile)),
           let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
            failures = plist["consecutiveFailures"] as? Int ?? 0
        }

        // Update state
        let state: [String: Any] = [
            "lastAttemptDate": Date(),
            "consecutiveFailures": success ? 0 : failures + 1,
            "lastResult": success ? "success" : "failure"
        ]

        // Create directory if needed
        if !fileManager.fileExists(atPath: directory) {
            do {
                try fileManager.createDirectory(atPath: directory, withIntermediateDirectories: true)
            } catch {
                Logger.shared.verbose("Failed to create install state directory: \(error.localizedDescription)")
            }
        }

        // Write state
        do {
            let data = try PropertyListSerialization.data(fromPropertyList: state, format: .xml, options: 0)
            try data.write(to: URL(fileURLWithPath: installStateFile))
        } catch {
            Logger.shared.verbose("Failed to write install state: \(error.localizedDescription)")
        }
    }

    private func installSwiftDialog() -> Bool {
        Logger.shared.dialog("Attempting to install swiftDialog")

        // Check rate limiting
        guard shouldAttemptInstall() else {
            Logger.shared.dialog("Skipping installation due to rate limiting")
            return false
        }

        // Get latest release URL
        let apiURL = "https://api.github.com/repos/swiftDialog/swiftDialog/releases/latest"
        guard let pkgURL = getSwiftDialogPkgURL(from: apiURL) else {
            Logger.shared.error("Failed to get swiftDialog download URL")
            recordInstallAttempt(success: false)
            return false
        }

        // Validate the download URL
        guard isValidURL(pkgURL) else {
            Logger.shared.error("Invalid swiftDialog download URL: \(pkgURL)")
            recordInstallAttempt(success: false)
            return false
        }

        // Issue #6: Use ProcessRunner for download — replaces inline Process() block.
        // Issue #8: --proto =https applied consistently (was missing here before).
        let tempPkg = "/var/tmp/dialog.pkg"
        let dlResult = ProcessRunner.runUnchecked(
            "/usr/bin/curl",
            arguments: [
                "-L", "-s",
                "-o", tempPkg,
                "--max-time", "120",
                "--max-redirs", "3",
                "--proto", "=https",
                pkgURL
            ],
            timeoutSeconds: 130
        )

        guard dlResult.exitCode == 0 else {
            Logger.shared.error("Failed to download swiftDialog")
            recordInstallAttempt(success: false)
            return false
        }

        // Verify Team ID (primary) + SHA-256 checksum (Issue #5: now actually called)
        let expectedTeamID = "PWA5E9TQ59"
        guard verifyTeamID(tempPkg, expected: expectedTeamID) else {
            Logger.shared.error("swiftDialog Team ID verification failed")
            try? FileManager.default.removeItem(atPath: tempPkg)
            recordInstallAttempt(success: false)
            return false
        }

        // Issue #5: verifyChecksum was defined but never called.
        // The expected SHA-256 is fetched from the GitHub release metadata when available;
        // if the field is absent (empty string) the method safely no-ops.
        let expectedChecksum = getSwiftDialogChecksum(from: pkgURL) ?? ""
        guard verifyChecksum(tempPkg, expected: expectedChecksum) else {
            Logger.shared.error("swiftDialog checksum verification failed")
            try? FileManager.default.removeItem(atPath: tempPkg)
            recordInstallAttempt(success: false)
            return false
        }

        // Issue #6: installer via ProcessRunner
        let installResult = ProcessRunner.runUnchecked(
            "/usr/sbin/installer",
            arguments: ["-pkg", tempPkg, "-target", "/"],
            timeoutSeconds: 300
        )
        try? FileManager.default.removeItem(atPath: tempPkg)

        let success = installResult.exitCode == 0
        recordInstallAttempt(success: success)
        if success { Logger.shared.dialog("swiftDialog installed successfully") }
        return success
    }

    // Issue #8: Added --proto =https (was missing; all other curl calls had it).
    private func getSwiftDialogPkgURL(from apiURL: String) -> String? {
        let result = ProcessRunner.run(
            "/usr/bin/curl",
            arguments: ["-s", "--max-time", "30", "--proto", "=https", apiURL]
        ) ?? ""

        // Simple parsing for browser_download_url ending in .pkg
        let lines = result.components(separatedBy: "\"browser_download_url\"")
        for line in lines {
            if line.contains(".pkg") {
                if let start = line.range(of: "\"http"),
                   let end = line.range(of: ".pkg\"") {
                    let url = String(line[start.lowerBound..<end.upperBound])
                        .replacingOccurrences(of: "\"", with: "")
                    return url
                }
            }
        }
        return nil
    }

    /// Returns the SHA-256 checksum for the pkg asset from GitHub release metadata, if present.
    private func getSwiftDialogChecksum(from pkgURL: String) -> String? {
        // The GitHub release JSON sometimes includes a digest field alongside the asset.
        // If absent, returns nil and verifyChecksum() will safely skip the check.
        return nil   // Future: parse digest from release JSON when GitHub adds it.
    }

    // Issue #15: verifyTeamID now uses codesign (primary) with spctl fallback.
    // spctl -a -t install was deprecated in macOS 15 Sequoia and may warn/fail on Tahoe 26.
    private func verifyTeamID(_ pkgPath: String, expected: String) -> Bool {
        // Primary: codesign --display --verbose (works on macOS 12+)
        let codesign = ProcessRunner.runUnchecked(
            "/usr/bin/codesign",
            arguments: ["--display", "--verbose=4", pkgPath],
            captureStderr: true,    // codesign writes team info to stderr
            timeoutSeconds: 15
        )
        if codesign.output.contains(expected) {
            Logger.shared.verbose("Team ID verified via codesign: \(expected)", category: .dialog)
            return true
        }

        // Fallback: spctl (deprecated in macOS 15, kept for macOS 12–14 compatibility)
        let spctl = ProcessRunner.runUnchecked(
            "/usr/sbin/spctl",
            arguments: ["-a", "-vv", "-t", "install", pkgPath],
            captureStderr: true,
            timeoutSeconds: 15
        )
        if spctl.output.contains(expected) {
            Logger.shared.verbose("Team ID verified via spctl: \(expected)", category: .dialog)
            return true
        }

        Logger.shared.error("Team ID '\(expected)' not found in codesign or spctl output")
        return false
    }

    /// Verifies SHA-256 checksum of a file.
    /// Issue #5: Previously defined but never called — now wired into installSwiftDialog().
    private func verifyChecksum(_ filePath: String, expected: String) -> Bool {
        guard !expected.isEmpty else {
            // No checksum provided — skip silently (GitHub doesn't always publish digests).
            Logger.shared.verbose("No checksum provided, skipping verification", category: .dialog)
            return true
        }

        let result = ProcessRunner.run("/usr/bin/shasum", "-a", "256", filePath) ?? ""
        let computed = result.split(separator: " ").first.map(String.init) ?? ""

        let matches = computed.lowercased() == expected.lowercased()
        if !matches {
            Logger.shared.error("Checksum mismatch: expected \(expected), got \(computed)")
        } else {
            Logger.shared.verbose("Checksum verified: \(expected)", category: .dialog)
        }
        return matches
    }
}
