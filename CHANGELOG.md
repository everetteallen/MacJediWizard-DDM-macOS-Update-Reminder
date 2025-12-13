# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Planned
- (No planned features at this time)

## [1.5.0] - 2025-12-13

### Added
- **Fleet Health Summary Command** - New `--fleet-summary` CLI option for instant compliance visibility. Shows device compliance status, days remaining breakdown, deferral status, health status, and recommendations. Supports `--json` and `--csv` output formats. (issue #59)
- **Multi-Language Support (Localization)** - Display dialog content in user's preferred system language. Built-in translations for 12 languages (en, fr, de, es, ja, zh-Hans, zh-Hant, pt-BR, it, nl, ko, ru). Admins can provide custom translations via `LocalizedDialogContent` configuration. Auto-detects system language with fallback chain. (issue #60)
- **FleetSummary module** - Generates local health summary with device info, compliance metrics, and attention items
- **LocalizationManager module** - Language detection, localized string resolution, and date/time formatting

### New CLI Options
- `--fleet-summary` - Generate fleet health summary report (local mode)
- `--csv` - Output fleet summary as CSV (use with `--fleet-summary`)

### New Configuration Options
- `LocalizationSettings.Enabled` - Enable multi-language support (boolean, default: false)
- `LocalizationSettings.DefaultLanguage` - Default language code (string, default: "en")
- `LocalizationSettings.UseSystemLanguage` - Auto-detect system language (boolean, default: true)
- `LocalizationSettings.SupportedLanguages` - Array of supported language codes
- `LocalizedDialogContent` - Per-language translations for dialog text (title, message, buttons, etc.)

### Changed
- Version bumped to 1.5.0
- JSON schema version updated to 1.5.0
- `DialogController` now uses `LocalizationManager` for localized content when enabled

### Built-in Translations
The following languages have built-in translations for common UI elements:
- English (en)
- French (fr)
- German (de)
- Spanish (es)
- Japanese (ja)
- Chinese Simplified (zh-Hans)
- Chinese Traditional (zh-Hant)
- Portuguese - Brazil (pt-BR)
- Italian (it)
- Dutch (nl)
- Korean (ko)
- Russian (ru)

## [1.4.1] - 2025-12-13

### Security
- **CRITICAL**: Path traversal prevention in `ManagementDirectory` and local file paths - blocks attempts to escape intended directories using `../` sequences
- **CRITICAL**: Eliminated force unwraps that could crash root process - configuration now safely unwrapped
- **HIGH**: TOCTOU/symlink attack prevention - temp files now verified before deletion to prevent symlink-based attacks
- **HIGH**: SSRF mitigation - curl now restricted to HTTPS-only (`--proto =https`) with redirect limits (`--max-redirs 3`)
- **MEDIUM**: File permission hardening - directories created with 0o700 instead of 0o755
- **MEDIUM**: HMAC error handling - webhook signature generation now handles encoding failures gracefully
- **MEDIUM**: Teams schema URL changed from HTTP to HTTPS

### Changed
- `Configuration.swift`: Added `validateManagementDirectory()` and `validateLocalPath()` methods
- `DialogController.swift`: Added symlink detection and curl security flags
- `WebhookManager.swift`: HMAC function returns optional, Teams uses HTTPS schema URL
- `DeferralManager.swift`, `HealthReporter.swift`, `main.swift`: Directory permissions hardened

## [1.4.0] - 2025-12-13

### Added
- **Audit Log for Compliance Timeline** - Append-only audit logging for compliance tracking. Logs key events (enforcement detected, dialog shown, user actions, errors) in pipe-delimited format. New configs: `EnableAuditLogging` (default: false), `MaxAuditLogSize` (default: 1MB). (issue #58)
- **Webhook Integration for Event Notifications** - Send HTTP notifications to external systems (Slack, Teams, ServiceNow, PagerDuty) when events occur. Supports multiple endpoints, payload templates, HMAC-SHA256 signatures, retry logic with exponential backoff. New `WebhookSettings` configuration section. (issue #61)
- **Interactive Troubleshooting Wizard** - New `--troubleshoot` CLI option launches guided diagnostic wizard. Checks configuration, LaunchDaemon, swiftDialog, DDM enforcement, deferral state, and meeting detection. (issue #62)
- **AuditLogger module** - Thread-safe append-only audit logging with log rotation
- **WebhookManager module** - Webhook delivery with retry logic and multiple payload templates
- **TroubleshootingWizard module** - Interactive CLI-based diagnostic tool

### Changed
- Version bumped to 1.4.0
- JSON schema version updated to 1.4.0

### New CLI Options
- `--troubleshoot` - Launch interactive troubleshooting wizard

### New Configuration Options
- `HealthSettings.EnableAuditLogging` - Enable compliance audit logging (boolean, default: false)
- `HealthSettings.MaxAuditLogSize` - Maximum audit log file size before rotation (integer, default: 1048576)
- `WebhookSettings.Enabled` - Enable webhook notifications (boolean, default: false)
- `WebhookSettings.RetryAttempts` - Number of retry attempts (integer, default: 3)
- `WebhookSettings.RetryDelaySeconds` - Base retry delay with exponential backoff (integer, default: 5)
- `WebhookSettings.TimeoutSeconds` - HTTP request timeout (integer, default: 30)
- `WebhookSettings.IncludeDeviceInfo` - Include device info in payloads (boolean, default: true)
- `WebhookSettings.IncludeUserInfo` - Include user info in payloads (boolean, default: false)
- `WebhookSettings.Endpoints` - Array of webhook endpoint configurations

### Webhook Event Types
- `enforcement_detected` - DDM enforcement detected
- `dialog_shown` - Update reminder dialog shown
- `user_deferred` - User deferred update
- `user_snoozed` - User snoozed reminder
- `user_opened_update` - User opened Software Update
- `auto_opened_update` - Auto-opened Software Update
- `deferrals_exhausted` - Deferrals exhausted
- `deadline_reached` - Deadline reached
- `update_completed` - Update completed
- `error` - Error occurred

### Webhook Payload Templates
- `default` - Standard JSON payload
- `slack` - Slack Block Kit format
- `teams` - Microsoft Teams MessageCard format
- `servicenow` - ServiceNow incident record format
- `pagerduty` - PagerDuty Events API v2 format
- `custom` - Custom template with {{placeholder}} substitution

## [1.3.0] - 2025-12-13

### Added
- **Camera Detection for Meeting Awareness** - Detects when camera is in use by video conferencing apps (Zoom, Teams, FaceTime) using AVFoundation. New config: `DetectCameraInUse` (default: true). (issue #53)
- **Focus Mode / Do Not Disturb Detection** - Respects macOS Focus Mode (DND, Work, Sleep, etc.) and delays reminders accordingly. New configs: `RespectFocusMode` (default: true), `BypassFocusWithinHours` (default: 24). (issue #54)
- **Diagnostic Bundle Generator** - New `--generate-diagnostics` CLI option creates timestamped ZIP bundle with system info, configuration, state files, logs (48h), and dependency status for troubleshooting. Automatically anonymizes sensitive data. (issue #55)
- **Configuration Validation Tool** - New `--validate-config` CLI option validates configuration profile before deployment. Supports `--verbose` and `--json` output. Exit codes: 0=pass, 1=warnings, 2=errors. (issue #56)
- **Progressive Message Templates** - Urgency-based messaging that changes as deadline approaches. Four windows: Normal (8+ days), Approaching (4-7 days), Imminent (1-3 days), PastDue (0 days). Each window can have custom title, message, buttons, and urgency level. (issue #57)
- **MeetingDetector module** - New centralized meeting/focus detection combining camera, Focus Mode, and display assertions

### Changed
- Version bumped to 1.3.0
- JSON schema version updated to 1.3.0
- Meeting detection now uses MeetingDetector class with camera and Focus Mode support
- Moved `hasActiveDisplayAssertions()` and `waitForMeetingToEnd()` from main.swift to MeetingDetector.swift

### New CLI Options
- `--generate-diagnostics` - Generate diagnostic bundle for troubleshooting
- `--validate-config` - Validate configuration profile
- `--verbose` - Show detailed validation output
- `--json` - Output validation results as JSON

### New Configuration Options
- `BehaviorSettings.DetectCameraInUse` - Enable/disable camera detection (boolean, default: true)
- `BehaviorSettings.RespectFocusMode` - Enable/disable Focus Mode detection (boolean, default: true)
- `BehaviorSettings.BypassFocusWithinHours` - Bypass Focus when deadline within X hours (integer, default: 24, range: 0-168)
- `DialogContent.ProgressiveMessages.Enabled` - Enable progressive messaging (boolean, default: false)
- `DialogContent.ProgressiveMessages.Windows` - Configure urgency windows (Normal, Approaching, Imminent, PastDue)

### Package
- Signed with Developer ID Application: William Grzybowski (96KRXXRRDF)
- Notarized by Apple
- Installs to `/usr/local/bin/DDMmacOSUpdateReminder`

## [1.2.0] - 2025-12-03

### Added
- **Input validation bounds checking** - All integer configuration values are now validated against documented min/max ranges (issue #39)
- **VerboseLogging implementation** - The `VerboseLogging` configuration option now enables detailed debug logging (issue #46)
- **AutoOpenUpdate behavior** - New `ExhaustedBehavior: AutoOpenUpdate` option shows countdown timer and auto-opens Software Update when deferrals exhausted (issue #50)
- **Missing template variables** - Added `{installedBuild}`, `{deadlineDate}`, and `{deadlineTime}` variables (issue #52)
- **Version mismatch detection** - Binary now logs warning when configuration version differs significantly from expected schema version (issue #43)
- **SECURITY.md** - New comprehensive security documentation covering privilege model, input validation, and code signing (issue #45)
- **Checksum verification helper** - Added SHA-256 checksum verification function for defense-in-depth (issue #41)
- **Rate limiting for swiftDialog install** - Exponential backoff (15min, 1hr, 4hr, 24hr) prevents repeated installation failures (issue #40)
- **Curl retry logic** - All icon/banner downloads now retry up to 3 times with exponential backoff (issue #44)
- **Structured error codes** - New `ErrorCode` enum with numeric codes for programmatic monitoring and alerting (issue #42)
- **Unit tests** - Added test suite for Configuration, DDMParser, and URL validation (issue #47)

### Fixed
- **create-pkg.sh version sync** - Package version now extracted from main.swift instead of hardcoded (issue #49)
- **HealthStatePath configuration** - The `HealthStatePath` setting is now properly used (was hardcoded before) (issue #51)
- **README version reference** - Documentation now references latest release generically (issue #48)
- **JSON schema HealthStatePath default** - Changed from `ddm-health.plist` to `health.plist` to match code

### Changed
- Version bumped to 1.2.0
- JSON schema version updated to 1.2.0
- Health state now includes `lastErrorCode`, `lastErrorCategory`, `binaryVersion`, and `structuredErrorLog` fields
- Logger now has `verboseMode` property and `verbose()` method

### Security
- URL validation blocks shell metacharacters to prevent command injection
- Configuration values clamped to safe ranges
- Team ID verification for swiftDialog downloads
- All security measures documented in SECURITY.md

### Package
- Signed with Developer ID Application: William Grzybowski (96KRXXRRDF)
- Notarized by Apple
- Installs to `/usr/local/bin/DDMmacOSUpdateReminder`

## [1.1.1] - 2025-11-20

### Fixed
- **Test mode now skips meeting detection** - Test mode (via `--test` flag or `TestMode: true` in config) now bypasses meeting/assertion detection entirely
- Users can now test dialogs immediately without needing to kill background apps (Zoho, Teams, screen sharing, etc.)
- Added clear log message: "Test mode: skipping meeting/assertion checks"

### Changed
- Test mode behavior now matches debug mode for meeting detection

### Package
- Signed with Developer ID Application: William Grzybowski (96KRXXRRDF)
- Notarized by Apple
- Installs to `/usr/local/bin/DDMmacOSUpdateReminder`

## [1.1.0] - 2025-11-20

### ⚠️ BREAKING CHANGES
- **Preference domain updated** from `com.macjediwizard.ddmupdatereminder` to `com.macjediwizard.ddmmacosupdatereminder`
- Resolves inconsistency between preference domain and logger subsystem (issue #36)
- **Migration required**: Update all Configuration Profiles to use new preference domain
- State files (deferrals, health) will not migrate automatically and will reset

### Changed
- Updated preference domain in all Extension Attributes (4 files)
- Renamed JSON schema file to `com.macjediwizard.ddmmacosupdatereminder.json`
- Updated all documentation (README, Configuration Guide, Deployment Guide, Troubleshooting, Logging Reference, Bug Report template)
- Updated main.swift default preference domain

### Migration Guide
1. Update Configuration Profile preference domain in Jamf Pro
2. Update Custom Schema JSON file reference
3. Update deployment policy post-install script to use new domain
4. Redeploy to all managed machines
5. See release notes for complete migration instructions

### Package
- Signed with Developer ID Application: William Grzybowski (96KRXXRRDF)
- Notarized by Apple
- Installs to `/usr/local/bin/DDMmacOSUpdateReminder`

## [1.0.6] - 2025-11-20

### Added
- **Dynamic ManagementDirectory**: Extension Attributes now automatically read ManagementDirectory from Configuration Profile

### Changed
- Documentation updated with correct ManagementDirectory default and file location details

### Package
- Signed with Developer ID Application: William Grzybowski (96KRXXRRDF)
- Notarized by Apple
- Installs to `/usr/local/bin/DDMmacOSUpdateReminder`

## [1.0.5] - 2025-11-20

### Added
- **Snooze/Defer dropdown**: Users can now explicitly choose between Snooze (no deferral used) and Remind Me Later (uses a deferral)
- Dropdown shows snooze duration and remaining deferrals for clarity

### Package
- Signed with Developer ID Application: William Grzybowski (96KRXXRRDF)
- Notarized by Apple
- Installs to `/usr/local/bin/DDMmacOSUpdateReminder`

## [1.0.4] - 2025-11-20

### Fixed
- **ManagementDirectory**: Now properly uses the configured ManagementDirectory for health.plist and deferral.plist file paths

### Package
- Signed with Developer ID Application: William Grzybowski (96KRXXRRDF)
- Notarized by Apple
- Installs to `/usr/local/bin/DDMmacOSUpdateReminder`

## [1.0.3] - 2025-11-20

### Fixed
- **EA-Health-Status.sh**: Fixed ERROR_COUNT calculation that caused blank results in Jamf Pro inventory

### Removed
- **EA-User-Actions.sh**: Removed redundant Extension Attribute - user action is already shown in EA-Last-Run-Status.sh

### Package
- Signed with Developer ID Application: William Grzybowski (96KRXXRRDF)
- Notarized by Apple
- Installs to `/usr/local/bin/DDMmacOSUpdateReminder`

## [1.0.2] - 2025-11-20

### Fixed
- **Template formatting**: Added automatic conversion of `\n` to actual newlines in message templates (Jamf Pro strips newlines from Custom Schema text fields)
- **Info button**: Fixed issue where both "Help" text and "?" icon appeared; now only shows icon when InfoButtonText is empty
- **Extension Attributes**: Fixed all EAs to use correct plist key names (lowercase camelCase) and proper managed preferences detection

### Changed
- Updated Configuration-Guide.md with documentation about using `\n` for line breaks in templates

### Package
- Signed with Developer ID Application: William Grzybowski (96KRXXRRDF)
- Notarized by Apple
- Installs to `/usr/local/bin/DDMmacOSUpdateReminder`

## [1.0.1] - 2025-11-19

### Added
- **Self-healing watcher daemon** - Automatically syncs LaunchDaemon schedule when Configuration Profile changes
- New `--sync-check` command-line flag for schedule synchronization
- Watcher daemon runs every 15 minutes to detect configuration changes

### Changed
- `--setup` now creates two LaunchDaemons:
  - Main daemon for scheduled reminders
  - Watcher daemon for automatic schedule sync
- Updated documentation throughout for watcher daemon feature

### Package
- Signed with Developer ID Application: William Grzybowski (96KRXXRRDF)
- Notarized by Apple
- Installs to `/usr/local/bin/DDMmacOSUpdateReminder`

## [1.0.0] - 2025-11-19

### Added
- Complete Swift binary implementation
- DDM enforcement detection and parsing
- SwiftDialog-based notification dialogs with customizable branding
- Configurable deferral system with threshold-based behavior
- Snooze functionality separate from deferrals
- Meeting/presentation detection (respects user assertions)
- Self-managing LaunchDaemon creation and updates
- Comprehensive health reporting for Jamf Extension Attributes
- macOS Unified Logging integration
- Test mode for development and validation
- Debug mode for Xcode testing without root privileges
- Configuration Profile JSON schema for Jamf Pro
- Extension Attributes for monitoring:
  - Health Status
  - Deferrals Remaining
  - Last Run Status
  - Enforcement Deadline
- Message template variables for dynamic content
- Support for custom icons, overlay images, and branding
- Automatic swiftDialog installation option
- Multi-entity support via preference domain argument

### Package
- Signed with Developer ID Application: William Grzybowski (96KRXXRRDF)
- Notarized by Apple
- Installs to `/usr/local/bin/DDMmacOSUpdateReminder`

### Requirements
- macOS 12.0 (Monterey) or later
- swiftDialog 2.4.0 or later
- Jamf Pro (or compatible MDM)

