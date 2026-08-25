//
//  main.swift
//  Lanes
//
//  The process entry point, shared by the two front ends.
//
//  Lanes ships one binary that is both the menu-bar app and the `lanes` CLI
//  (install.sh symlinks `~/.local/bin/lanes` at it). This file is the fork in the
//  road: `CLI.parse` recognizes a command-line invocation from its arguments and,
//  when it does, the command runs and the process exits **before NSApplication is
//  ever created** — so no menu-bar item appears, no hotkey is registered, and a
//  CLI run cannot disturb the copy of Lanes the user already has running.
//
//  Everything else — including a plain double-click, and the arguments macOS
//  itself adds (`-psn_0_…`, Xcode's `-NSDocumentRevisionsDebugMode`) — falls
//  through to the app. `CLI.parse` is an allowlist for exactly that reason.
//
//  Having a `main.swift` is what makes this possible: it replaces the `@main`
//  attribute as the entry point, so `LanesApp` is started explicitly below
//  rather than implicitly by the compiler.
//

import Foundation
import SwiftUI   // for LanesApp.main(), the App protocol's entry point

if let arguments = CLI.parse(CommandLine.arguments) {
    exit(CLI.run(arguments))
}

LanesApp.main()
