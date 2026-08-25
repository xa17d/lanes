//
//  AppInfo.swift
//  Lanes
//
//  App version, read from the bundle's Info.plist. The values come from
//  MARKETING_VERSION / CURRENT_PROJECT_VERSION in the Xcode project — bump
//  MARKETING_VERSION when shipping a change (see CLAUDE.md).
//

import Darwin
import Foundation

nonisolated enum AppInfo {
    /// The app's bundle identifier. Stable — TCC Automation grants are tied to it.
    static let bundleID = "at.xa1.lanes"

    /// The `Lanes.app` bundle.
    ///
    /// Usually just `Bundle.main`, but the `lanes` CLI is normally invoked through
    /// a symlink (`~/.local/bin/lanes` → `Lanes.app/Contents/MacOS/Lanes`), and in
    /// that case `Bundle.main` is *not* the app bundle — it resolves to the
    /// symlink's own directory, so the Info.plist is invisible and the version
    /// reads as unknown. Recover by locating the bundle from the running
    /// executable's real path.
    static var bundle: Bundle {
        if Bundle.main.bundleIdentifier == bundleID { return .main }
        return bundleFromExecutablePath() ?? .main
    }

    /// Whether `Bundle.main` really is the app bundle — i.e. whether
    /// `UserDefaults.standard` is already the app's preferences domain.
    static var isMainBundleTheApp: Bool { Bundle.main.bundleIdentifier == bundleID }

    /// Walk up from the running executable to the enclosing `.app`.
    private static func bundleFromExecutablePath() -> Bundle? {
        var size: UInt32 = 0
        _ = _NSGetExecutablePath(nil, &size)   // first call reports the length
        var buffer = [UInt8](repeating: 0, count: Int(size))
        guard buffer.withUnsafeMutableBytes({ raw in
            _NSGetExecutablePath(raw.baseAddress!.assumingMemoryBound(to: CChar.self), &size)
        }) == 0 else { return nil }
        let path = String(decoding: buffer.prefix { $0 != 0 }, as: UTF8.self)

        // Resolve symlinks so a PATH shim points at the real binary in the bundle.
        var dir = URL(fileURLWithPath: path)
            .resolvingSymlinksInPath()
            .deletingLastPathComponent()
        while dir.pathComponents.count > 1 {
            if dir.pathExtension == "app" { return Bundle(url: dir) }
            dir = dir.deletingLastPathComponent()
        }
        return nil
    }

    /// Marketing version string, e.g. `1.0`.
    static var version: String {
        bundle.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
    }

    /// Build number, e.g. `1`.
    static var build: String {
        bundle.infoDictionary?["CFBundleVersion"] as? String ?? "—"
    }

    /// Version with build for display, e.g. `1.0 (1)`.
    static var versionString: String { "\(version) (\(build))" }
}
