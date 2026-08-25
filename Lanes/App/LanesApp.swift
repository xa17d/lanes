//
//  LanesApp.swift
//  Lanes
//
//  Keyboard-first macOS launcher for switching between parallel work lanes.
//
//  Not `@main`: the entry point is `main.swift`, which routes command-line
//  invocations to the `lanes` CLI and otherwise calls `LanesApp.main()`.
//

import SwiftUI

struct LanesApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Settings {
            SettingsView(library: AppCore.shared.library, nav: SettingsNavigation())
        }
    }
}
