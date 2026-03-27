//
//  LocalizationManager.swift
//  DDMmacOSUpdateReminder
//
//  Multi-language support for dialog content
//
//  Copyright (c) 2025 MacJediWizard. MIT License.
//

import Foundation

// MARK: - Localization Settings

struct LocalizationSettings {
    let enabled: Bool
    let defaultLanguage: String
    let useSystemLanguage: Bool
    let supportedLanguages: [String]

    static func load(from defaults: UserDefaults?) -> LocalizationSettings {
        let dict = defaults?.dictionary(forKey: "LocalizationSettings") ?? [:]

        return LocalizationSettings(
            enabled: dict["Enabled"] as? Bool ?? false,
            defaultLanguage: dict["DefaultLanguage"] as? String ?? "en",
            useSystemLanguage: dict["UseSystemLanguage"] as? Bool ?? true,
            supportedLanguages: dict["SupportedLanguages"] as? [String] ?? ["en"]
        )
    }
}

// MARK: - Localized String Template

/// A template that can contain either a single string (legacy) or multiple language versions
struct LocalizedTemplate {
    let translations: [String: String]

    /// Initialize from a dictionary value that could be either a string or a dictionary
    init(from value: Any?) {
        if let dict = value as? [String: String] {
            // New format: {"en": "...", "fr": "...", etc.}
            self.translations = dict
        } else if let string = value as? String {
            // Legacy format: single string -> treat as English
            self.translations = ["en": string]
        } else {
            self.translations = [:]
        }
    }

    /// Initialize with a single default value
    init(defaultValue: String) {
        self.translations = ["en": defaultValue]
    }

    /// Check if any translations exist
    var isEmpty: Bool {
        return translations.isEmpty
    }

    /// Get the translation for a specific language with fallback chain
    func localized(for language: String, fallback: String) -> String {
        // Try exact match
        if let value = translations[language] {
            return value
        }

        // Try base language (e.g., "pt" for "pt-BR")
        let baseLanguage = String(language.prefix(2))
        if let value = translations[baseLanguage] {
            return value
        }

        // Try English as default
        if let value = translations["en"] {
            return value
        }

        // Use first available translation
        if let value = translations.values.first {
            return value
        }

        // Return fallback
        return fallback
    }
}

// MARK: - Localized Dialog Content

struct LocalizedDialogContent {
    let titleUpdate: LocalizedTemplate
    let titleUpgrade: LocalizedTemplate
    let button1Text: LocalizedTemplate
    let button2Text: LocalizedTemplate
    let button2TextExhausted: LocalizedTemplate
    let snoozeButtonText: LocalizedTemplate
    let infoButtonText: LocalizedTemplate
    let messageTemplate: LocalizedTemplate
    let messageTemplateExhausted: LocalizedTemplate
    let infoboxTemplate: LocalizedTemplate
    let helpMessageTemplate: LocalizedTemplate

    static func load(from defaults: UserDefaults?) -> LocalizedDialogContent {
        let dict = defaults?.dictionary(forKey: "LocalizedDialogContent") ?? [:]

        // Default templates (English only)
        let defaultMessage = """
        **A required macOS {actionLower} is now available**
        ---
        Happy {dayOfWeek}, {userFirstName}!

        Please {actionLower} to macOS **{targetVersion}** to ensure your Mac remains secure and compliant with organizational policies.

        To perform the {actionLower} now, click **{button1Text}**, review the on-screen instructions, then click **{softwareUpdateButtonText}**.

        If you are unable to perform this {actionLower} now, click **{button2Text}** to be reminded again later.

        However, your device **will automatically restart and {actionLower}** on **{deadlineFormatted}** if you have not completed the {actionLower} before the deadline.

        **Deferrals Remaining:** {deferralsRemaining} of {maxDeferrals}

        For assistance, please contact **{supportTeamName}**.
        """

        let defaultExhaustedMessage = """
        **Immediate Action Required**
        ---
        {userFirstName}, you have used all available deferrals.

        Your Mac **must** be updated to macOS **{targetVersion}** immediately.

        Click **{button1Text}** to begin the update process now.

        If you do not update, your device will automatically restart and update on **{deadlineFormatted}**.

        For assistance, contact **{supportTeamName}**.
        """

        let defaultInfobox = """
        **Current:** {installedVersion}

        **Required:** {targetVersion}

        **Deadline:** {deadlineFormatted}

        **Days Remaining:** {daysRemaining}
        """

        let defaultHelpMessage = """
        For assistance, please contact: **{supportTeamName}**
        - **Phone:** {supportPhone}
        - **Email:** {supportEmail}
        - **Website:** {supportWebsite}
        - **KB Article:** {supportKBArticleID}

        **User Information:**
        - **Name:** {userFullName}
        - **Username:** {userName}

        **Computer Information:**
        - **Name:** {computerName}
        - **Serial:** {serialNumber}
        - **macOS:** {installedVersion}
        """

        return LocalizedDialogContent(
            titleUpdate: LocalizedTemplate(from: dict["TitleUpdate"]),
            titleUpgrade: LocalizedTemplate(from: dict["TitleUpgrade"]),
            button1Text: LocalizedTemplate(from: dict["Button1Text"]),
            button2Text: LocalizedTemplate(from: dict["Button2Text"]),
            button2TextExhausted: LocalizedTemplate(from: dict["Button2TextExhausted"]),
            snoozeButtonText: LocalizedTemplate(from: dict["SnoozeButtonText"]),
            infoButtonText: LocalizedTemplate(from: dict["InfoButtonText"]),
            messageTemplate: dict["MessageTemplate"] != nil
                ? LocalizedTemplate(from: dict["MessageTemplate"])
                : LocalizedTemplate(defaultValue: defaultMessage),
            messageTemplateExhausted: dict["MessageTemplateExhausted"] != nil
                ? LocalizedTemplate(from: dict["MessageTemplateExhausted"])
                : LocalizedTemplate(defaultValue: defaultExhaustedMessage),
            infoboxTemplate: dict["InfoboxTemplate"] != nil
                ? LocalizedTemplate(from: dict["InfoboxTemplate"])
                : LocalizedTemplate(defaultValue: defaultInfobox),
            helpMessageTemplate: dict["HelpMessageTemplate"] != nil
                ? LocalizedTemplate(from: dict["HelpMessageTemplate"])
                : LocalizedTemplate(defaultValue: defaultHelpMessage)
        )
    }
}

// MARK: - Localization Manager

final class LocalizationManager {
    private let settings: LocalizationSettings
    private let localizedContent: LocalizedDialogContent
    private let currentLanguage: String

    /// Built-in translations for common UI elements
    private static let builtInTranslations: [String: [String: String]] = [
        "TitleUpdate": [
            "en": "macOS Update Required",
            "fr": "Mise à jour macOS requise",
            "de": "macOS-Update erforderlich",
            "es": "Actualización de macOS requerida",
            "ja": "macOSアップデートが必要です",
            "zh-Hans": "需要更新 macOS",
            "zh-Hant": "需要更新 macOS",
            "pt-BR": "Atualização do macOS necessária",
            "it": "Aggiornamento macOS richiesto",
            "nl": "macOS-update vereist",
            "ko": "macOS 업데이트 필요",
            "ru": "Требуется обновление macOS"
        ],
        "TitleUpgrade": [
            "en": "macOS Upgrade Required",
            "fr": "Mise à niveau macOS requise",
            "de": "macOS-Upgrade erforderlich",
            "es": "Actualización mayor de macOS requerida",
            "ja": "macOSアップグレードが必要です",
            "zh-Hans": "需要升级 macOS",
            "zh-Hant": "需要升級 macOS",
            "pt-BR": "Upgrade do macOS necessário",
            "it": "Upgrade macOS richiesto",
            "nl": "macOS-upgrade vereist",
            "ko": "macOS 업그레이드 필요",
            "ru": "Требуется обновление macOS"
        ],
        "Button1Text": [
            "en": "Open Software Update",
            "fr": "Ouvrir Mise à jour de logiciels",
            "de": "Softwareaktualisierung öffnen",
            "es": "Abrir Actualización de Software",
            "ja": "ソフトウェアアップデートを開く",
            "zh-Hans": "打开软件更新",
            "zh-Hant": "打開軟體更新",
            "pt-BR": "Abrir Atualização de Software",
            "it": "Apri Aggiornamento Software",
            "nl": "Software-update openen",
            "ko": "소프트웨어 업데이트 열기",
            "ru": "Открыть Обновление ПО"
        ],
        "Button2Text": [
            "en": "Remind Me Later",
            "fr": "Me rappeler plus tard",
            "de": "Später erinnern",
            "es": "Recordarme más tarde",
            "ja": "後で通知",
            "zh-Hans": "稍后提醒",
            "zh-Hant": "稍後提醒",
            "pt-BR": "Lembrar mais tarde",
            "it": "Ricordamelo dopo",
            "nl": "Herinner me later",
            "ko": "나중에 알림",
            "ru": "Напомнить позже"
        ],
        "Button2TextExhausted": [
            "en": "No Deferrals Remaining",
            "fr": "Aucun report restant",
            "de": "Keine Aufschübe mehr",
            "es": "Sin aplazamientos restantes",
            "ja": "延期回数なし",
            "zh-Hans": "无剩余延期次数",
            "zh-Hant": "無剩餘延期次數",
            "pt-BR": "Sem adiamentos restantes",
            "it": "Nessun rinvio rimanente",
            "nl": "Geen uitstel meer",
            "ko": "연기 불가",
            "ru": "Отсрочек не осталось"
        ],
        "InfoButtonText": [
            "en": "Help",
            "fr": "Aide",
            "de": "Hilfe",
            "es": "Ayuda",
            "ja": "ヘルプ",
            "zh-Hans": "帮助",
            "zh-Hant": "幫助",
            "pt-BR": "Ajuda",
            "it": "Aiuto",
            "nl": "Help",
            "ko": "도움말",
            "ru": "Справка"
        ]
    ]

    init(settings: LocalizationSettings, localizedContent: LocalizedDialogContent) {
        self.settings = settings
        self.localizedContent = localizedContent
        self.currentLanguage = LocalizationManager.detectLanguage(settings: settings)

        Logger.shared.info("Localization: Using language '\(currentLanguage)' (enabled: \(settings.enabled))")
    }

    // MARK: - Language Detection

    private static func detectLanguage(settings: LocalizationSettings) -> String {
        // If localization disabled or not using system language, use default
        guard settings.enabled, settings.useSystemLanguage else {
            return settings.defaultLanguage
        }

        // Get user's preferred languages
        let preferredLanguages = Locale.preferredLanguages

        // Find first supported language
        for language in preferredLanguages {
            // Handle language codes like "en-US" -> "en" or "en_US" -> "en"
            // Use string manipulation for macOS 12 compatibility (Locale.language is macOS 13+)
            let normalizedCode = language.replacingOccurrences(of: "_", with: "-")

            // Extract base language (first component before "-")
            let baseLanguage: String
            if let hyphenIndex = normalizedCode.firstIndex(of: "-") {
                baseLanguage = String(normalizedCode[..<hyphenIndex])
            } else {
                baseLanguage = normalizedCode
            }

            // Check exact match first (e.g., "pt-BR")
            if settings.supportedLanguages.contains(normalizedCode) {
                return normalizedCode
            }

            // Check base language (e.g., "pt")
            if settings.supportedLanguages.contains(baseLanguage) {
                return baseLanguage
            }
        }

        // Fall back to default
        return settings.defaultLanguage
    }

    // MARK: - Localized Strings

    /// Get the current language code being used
    var language: String {
        return currentLanguage
    }

    /// Get localized title for updates
    func localizedTitleUpdate() -> String {
        // Check admin-provided translation first
        if !localizedContent.titleUpdate.isEmpty {
            return localizedContent.titleUpdate.localized(for: currentLanguage, fallback: "macOS Update Required")
        }
        // Fall back to built-in
        return LocalizationManager.builtInTranslations["TitleUpdate"]?[currentLanguage]
            ?? LocalizationManager.builtInTranslations["TitleUpdate"]?["en"]
            ?? "macOS Update Required"
    }

    /// Get localized title for upgrades
    func localizedTitleUpgrade() -> String {
        if !localizedContent.titleUpgrade.isEmpty {
            return localizedContent.titleUpgrade.localized(for: currentLanguage, fallback: "macOS Upgrade Required")
        }
        return LocalizationManager.builtInTranslations["TitleUpgrade"]?[currentLanguage]
            ?? LocalizationManager.builtInTranslations["TitleUpgrade"]?["en"]
            ?? "macOS Upgrade Required"
    }

    /// Get localized primary button text
    func localizedButton1Text() -> String {
        if !localizedContent.button1Text.isEmpty {
            return localizedContent.button1Text.localized(for: currentLanguage, fallback: "Open Software Update")
        }
        return LocalizationManager.builtInTranslations["Button1Text"]?[currentLanguage]
            ?? LocalizationManager.builtInTranslations["Button1Text"]?["en"]
            ?? "Open Software Update"
    }

    /// Get localized secondary button text
    func localizedButton2Text() -> String {
        if !localizedContent.button2Text.isEmpty {
            return localizedContent.button2Text.localized(for: currentLanguage, fallback: "Remind Me Later")
        }
        return LocalizationManager.builtInTranslations["Button2Text"]?[currentLanguage]
            ?? LocalizationManager.builtInTranslations["Button2Text"]?["en"]
            ?? "Remind Me Later"
    }

    /// Get localized exhausted button text
    func localizedButton2TextExhausted() -> String {
        if !localizedContent.button2TextExhausted.isEmpty {
            return localizedContent.button2TextExhausted.localized(for: currentLanguage, fallback: "No Deferrals Remaining")
        }
        return LocalizationManager.builtInTranslations["Button2TextExhausted"]?[currentLanguage]
            ?? LocalizationManager.builtInTranslations["Button2TextExhausted"]?["en"]
            ?? "No Deferrals Remaining"
    }

    /// Get localized snooze button text
    func localizedSnoozeButtonText() -> String {
        if !localizedContent.snoozeButtonText.isEmpty {
            return localizedContent.snoozeButtonText.localized(for: currentLanguage, fallback: "Snooze {snoozeMinutes} Minutes")
        }
        // No built-in for snooze (uses variable), return English default
        return "Snooze {snoozeMinutes} Minutes"
    }

    /// Get localized info/help button text
    func localizedInfoButtonText() -> String {
        if !localizedContent.infoButtonText.isEmpty {
            return localizedContent.infoButtonText.localized(for: currentLanguage, fallback: "Help")
        }
        return LocalizationManager.builtInTranslations["InfoButtonText"]?[currentLanguage]
            ?? LocalizationManager.builtInTranslations["InfoButtonText"]?["en"]
            ?? "Help"
    }

    /// Get localized message template
    func localizedMessageTemplate() -> String {
        return localizedContent.messageTemplate.localized(for: currentLanguage, fallback: "")
    }

    /// Get localized exhausted message template
    func localizedMessageTemplateExhausted() -> String {
        return localizedContent.messageTemplateExhausted.localized(for: currentLanguage, fallback: "")
    }

    /// Get localized infobox template
    func localizedInfoboxTemplate() -> String {
        return localizedContent.infoboxTemplate.localized(for: currentLanguage, fallback: "")
    }

    /// Get localized help message template
    func localizedHelpMessageTemplate() -> String {
        return localizedContent.helpMessageTemplate.localized(for: currentLanguage, fallback: "")
    }

    // MARK: - Date/Time Formatting

    /// Format a date according to the current locale
    func formatDate(_ date: Date, style: DateFormatter.Style = .long) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: currentLanguage)
        formatter.dateStyle = style
        return formatter.string(from: date)
    }

    /// Format a date and time according to the current locale
    func formatDateTime(_ date: Date, dateStyle: DateFormatter.Style = .long, timeStyle: DateFormatter.Style = .short) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: currentLanguage)
        formatter.dateStyle = dateStyle
        formatter.timeStyle = timeStyle
        return formatter.string(from: date)
    }

    /// Get localized day of week
    func dayOfWeek(from date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: currentLanguage)
        formatter.dateFormat = "EEEE"
        return formatter.string(from: date)
    }
}
