//
//  ProcessRunner.swift
//  DDMmacOSUpdateReminder
//
//  Centralised process execution utility.
//
//  Copyright (c) 2025-2026 MacJediWizard. MIT License.
//
//  CHANGE LOG
//  ----------
//  v1.7.0 — Extracted from 29 duplicated Process()/Pipe() blocks spread across
//            DDMParser, DialogController, DiagnosticGenerator, FleetSummary,
//            ConfigurationValidator, and main.swift.
//
//  All call sites that previously did:
//
//    let pipe = Pipe()
//    let process = Process()
//    process.executableURL = URL(fileURLWithPath: "/usr/bin/sw_vers")
//    process.arguments = ["-productVersion"]
//    process.standardOutput = pipe
//    process.standardError = Pipe()
//    try process.run()
//    process.waitUntilExit()
//    let data = pipe.fileHandleForReading.readDataToEndOfFile()
//    return String(data: data, encoding: .utf8)?.trimmingCharacters(…) ?? ""
//
//  can now do:
//
//    ProcessRunner.run("/usr/bin/sw_vers", "-productVersion") ?? ""

import Foundation

// MARK: - ProcessRunner

enum ProcessRunner {

    // MARK: - Core execute

    /// Run an executable synchronously and return its trimmed stdout.
    ///
    /// - Parameters:
    ///   - path: Absolute path to the executable.
    ///   - arguments: Arguments to pass.
    ///   - timeoutSeconds: Hard wall-clock timeout (default 30 s). The process
    ///     is terminated if it exceeds this. Pass 0 to disable.
    /// - Returns: Trimmed stdout string, or `nil` on launch failure or non-zero exit.
    @discardableResult
    static func run(
        _ path: String,
        _ arguments: String...,
        timeoutSeconds: Double = 30
    ) -> String? {
        run(path, arguments: arguments, timeoutSeconds: timeoutSeconds)
    }

    /// Variadic overload that accepts a pre-built array of arguments.
    @discardableResult
    static func run(
        _ path: String,
        arguments: [String],
        timeoutSeconds: Double = 30
    ) -> String? {
        let stdout = Pipe()
        let stderr = Pipe()   // captured but discarded — prevents blocking on large stderr

        let process = Process()
        process.executableURL    = URL(fileURLWithPath: path)
        process.arguments        = arguments
        process.standardOutput   = stdout
        process.standardError    = stderr

        do {
            try process.run()
        } catch {
            Logger.shared.verbose(
                "ProcessRunner: failed to launch \(path): \(error.localizedDescription)"
            )
            return nil
        }

        // Optional timeout — avoids hanging the LaunchDaemon indefinitely.
        if timeoutSeconds > 0 {
            let deadline = Date().addingTimeInterval(timeoutSeconds)
            while process.isRunning {
                if Date() > deadline {
                    process.terminate()
                    Logger.shared.warning("ProcessRunner: \(path) timed out after \(timeoutSeconds)s")
                    return nil
                }
                Thread.sleep(forTimeInterval: 0.05)
            }
        } else {
            process.waitUntilExit()
        }

        guard process.terminationStatus == 0 else { return nil }

        let data = stdout.fileHandleForReading.readDataToEndOfFile()
        let raw  = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return raw.isEmpty ? nil : raw
    }

    // MARK: - Convenience wrappers

    /// Run and return stdout regardless of exit code (useful for tools like
    /// `spctl` that write useful output on non-zero exit).
    static func runUnchecked(
        _ path: String,
        arguments: [String],
        captureStderr: Bool = false,
        timeoutSeconds: Double = 30
    ) -> (output: String, exitCode: Int32) {
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()

        let process = Process()
        process.executableURL  = URL(fileURLWithPath: path)
        process.arguments      = arguments
        process.standardOutput = stdoutPipe
        process.standardError  = stderrPipe

        do { try process.run() } catch {
            return ("", -1)
        }

        if timeoutSeconds > 0 {
            let deadline = Date().addingTimeInterval(timeoutSeconds)
            while process.isRunning {
                if Date() > deadline { process.terminate(); break }
                Thread.sleep(forTimeInterval: 0.05)
            }
        } else {
            process.waitUntilExit()
        }

        let outData  = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        let errData  = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        let outStr   = String(data: outData, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let errStr   = String(data: errData, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        let combined = captureStderr && !errStr.isEmpty
            ? (outStr.isEmpty ? errStr : "\(outStr)\n\(errStr)")
            : outStr

        return (combined, process.terminationStatus)
    }
}
