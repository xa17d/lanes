//
//  CLIContext.swift
//  Lanes
//
//  Everything a CLI command needs: the resolved root, and the same `Services`
//  bundle the app injects into providers.
//

import Foundation

nonisolated struct CLIContext {
    let root: URL
    let services: Services

    /// The app's preferences domain — the same `rootPath` / `ticketBaseURL` the
    /// GUI reads, so the CLI needs no configuration of its own.
    ///
    /// Which API reaches it depends on how the binary was invoked, and **both
    /// ways are normal**, so neither can be assumed:
    ///
    /// - Run directly (`Lanes.app/Contents/MacOS/Lanes list`), `Bundle.main` *is*
    ///   the app, so `.standard` already points at the domain. Opening it by
    ///   suite name instead silently yields an empty one — macOS logs "Using your
    ///   own bundle identifier as an NSUserDefaults suite name … will not work".
    /// - Run through the installed symlink (`~/.local/bin/lanes`), `Bundle.main`
    ///   does *not* resolve to the app, so `.standard` is some other domain and
    ///   the suite name is the only way in.
    private static var defaults: UserDefaults? {
        AppInfo.isMainBundleTheApp ? .standard : UserDefaults(suiteName: AppInfo.bundleID)
    }

    /// The configured root, in precedence order: `--root`, then `$LANES_ROOT`,
    /// then the root the app has stored. nil when none of the three is set.
    ///
    /// The CLI only ever *reads* preferences — it never writes the root back and
    /// never seeds catalogs, so running a command can't reconfigure the app.
    static func resolveRoot(_ args: Args) -> URL? {
        if let explicit = args.option("root") {
            return canonical((explicit as NSString).expandingTildeInPath)
        }
        if let env = ProcessInfo.processInfo.environment["LANES_ROOT"], !env.isEmpty {
            return canonical(env)
        }
        guard let stored = defaults?.string(forKey: "rootPath"), !stored.isEmpty else { return nil }
        return canonical(stored)
    }

    /// A directory URL with symlinks resolved.
    ///
    /// **Resolving is required, not cosmetic.** `FileManager.contentsOfDirectory`
    /// returns *zero* entries for a URL that is itself a symlink to a directory,
    /// so `LaneFS.lanes(in:)` would report an empty root and every command would
    /// quietly do nothing — `list` prints "No lanes", `refresh` becomes a no-op.
    /// Unlike the app, whose root comes from an already-resolved `NSOpenPanel`
    /// URL, the CLI takes arbitrary paths from `--root` and `$LANES_ROOT`, so a
    /// root behind a symlink (a synced folder, a dotfiles shim) is easy to hit.
    private static func canonical(_ path: String) -> URL {
        URL(fileURLWithPath: path, isDirectory: true).resolvingSymlinksInPath()
    }

    /// The ticket base URL from the app's settings, used to turn a bare ticket
    /// key into a link for `TICKET_URL` and the JSON output.
    static func ticketBaseURL() -> URL? {
        defaults?.string(forKey: "ticketBaseURL").flatMap(URL.init(string:))
    }

    /// Build the context, failing with a clear message when no root is
    /// configured or the configured one has gone missing.
    static func make(_ args: Args) throws -> CLIContext {
        guard let root = resolveRoot(args) else {
            throw CLIError.runtime(
                "No root folder configured. Pass --root <path>, set LANES_ROOT, "
                + "or choose one in Lanes › Settings.")
        }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDir), isDir.boolValue else {
            throw CLIError.runtime("Root folder does not exist: \(root.path)")
        }
        return CLIContext(root: root,
                          services: Services(shell: Shell(), ticketBaseURL: { ticketBaseURL() }))
    }

    // MARK: - Convenience

    var hooks: LaneHooks { services.hooks }
    var git: GitInspector { services.git }
    var shell: Shell { services.shell }

    func lanes(archivedOnly: Bool) -> [Lane] {
        LaneFS.lanes(in: root, archivedOnly: archivedOnly)
    }
}
