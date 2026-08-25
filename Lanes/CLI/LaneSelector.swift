//
//  LaneSelector.swift
//  Lanes
//
//  Turning a `<lane>` command-line argument into a `Lane`.
//

import Foundation

nonisolated enum LaneSelector {
    /// Resolve `selector` against the lanes in `context`.
    ///
    /// Matching is tried in order — folder name (case-insensitive), then id, then
    /// filesystem path — because the folder name is what the user sees in the
    /// panel and types, while ids and paths are what scripts pipe back in from
    /// `--json` output.
    ///
    /// `archivedOnly` picks the archived set instead of the active one, mirroring
    /// the panel's either/or archived view.
    static func resolve(_ selector: String, in context: CLIContext, archivedOnly: Bool) throws -> Lane {
        let lanes = context.lanes(archivedOnly: archivedOnly)

        let byName = lanes.filter { $0.name.compare(selector, options: .caseInsensitive) == .orderedSame }
        if byName.count == 1 { return byName[0] }
        if byName.count > 1 {
            // Only reachable when the filesystem holds names differing in case.
            throw CLIError.usage(ambiguous(selector, byName))
        }

        if let uuid = UUID(uuidString: selector), let match = lanes.first(where: { $0.id == uuid }) {
            return match
        }

        // Compare with symlinks resolved on both sides: the root is canonicalized
        // by `CLIContext`, so a lane's own URL is already real, while the path a
        // user (or a `--json` round trip through a synced folder) hands us may
        // still run through a link. `standardizedFileURL` alone only removes
        // "."/".." and would miss that.
        let expanded = (selector as NSString).expandingTildeInPath
        if expanded.contains("/") {
            let target = URL(fileURLWithPath: expanded, isDirectory: true).resolvingSymlinksInPath()
            if let match = lanes.first(where: { $0.url.resolvingSymlinksInPath() == target }) {
                return match
            }
        }

        throw CLIError.runtime(notFound(selector, archivedOnly: archivedOnly, among: lanes))
    }

    /// Resolve the lane named by positional `index`, honoring `--archived`.
    static func resolve(from args: Args, at index: Int, in context: CLIContext) throws -> Lane {
        let selector = try args.positional(index, "lane")
        return try resolve(selector, in: context, archivedOnly: args.flag("archived"))
    }

    // MARK: - Messages

    private static func ambiguous(_ selector: String, _ matches: [Lane]) -> String {
        let paths = matches.map { "  \($0.url.path)" }.joined(separator: "\n")
        return "“\(selector)” matches \(matches.count) lanes:\n\(paths)\nUse the id or full path instead."
    }

    /// "not found", plus the closest names so a typo is obvious without a second
    /// `lanes list` round trip.
    private static func notFound(_ selector: String, archivedOnly: Bool, among lanes: [Lane]) -> String {
        let scope = archivedOnly ? "archived lane" : "lane"
        let needle = selector.lowercased()
        let close = lanes.map(\.name)
            .filter { $0.lowercased().contains(needle) || needle.contains($0.lowercased()) }
            .prefix(5)
        guard !close.isEmpty else {
            return "No \(scope) matches “\(selector)”. Run `lanes list\(archivedOnly ? " --archived" : "")` to see them."
        }
        return "No \(scope) matches “\(selector)”. Did you mean:\n"
            + close.map { "  \($0)" }.joined(separator: "\n")
    }
}
