//
//  CLIProcess.swift
//  Lanes
//
//  Running a lane action from the command line.
//
//  `Shell.run` deliberately *captures* stdout/stderr, because the panel runs
//  scripts silently and only needs the text to put in a toast. A CLI wants the
//  opposite: output should stream to the terminal as it happens (an agent script
//  may print progress, or prompt), and the child's exit status should become the
//  CLI's. That difference is what this file exists for — the environment and cwd
//  it runs with still come from the shared `ScriptItems` helpers.
//

import Foundation

nonisolated enum CLIProcess {
    /// Exec `path` with the caller's stdio attached, returning its exit status.
    ///
    /// The child inherits the CLI's own stdin/stdout/stderr, so an interactive
    /// script behaves exactly as it would if run directly from the shell.
    static func runInheritingIO(_ path: String, cwd: URL, env: [String: String]) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.currentDirectoryURL = cwd
        // Layer the lane vars over the inherited environment so PATH survives —
        // the same merge `Shell.run` does.
        process.environment = ProcessInfo.processInfo.environment.merging(env) { _, new in new }
        process.standardInput = FileHandle.standardInput
        process.standardOutput = FileHandle.standardOutput
        process.standardError = FileHandle.standardError

        do {
            try process.run()
        } catch {
            throw CLIError.runtime("Could not run \(path): \(error.localizedDescription)")
        }
        process.waitUntilExit()

        // A script killed by a signal has terminationStatus 0; report the signal
        // as 128+N the way a shell does, so the caller still sees a failure.
        if process.terminationReason == .uncaughtSignal {
            return 128 + process.terminationStatus
        }
        return process.terminationStatus
    }
}
