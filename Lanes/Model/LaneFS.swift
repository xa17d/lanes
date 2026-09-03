//
//  LaneFS.swift
//  Lanes
//
//  Pure filesystem operations behind LaneLibrary. Foundation-only and
//  isolation-free so the rules (discovery, atomic meta, archive collisions,
//  rename-keeps-id) can be unit-tested directly.
//

import Foundation

nonisolated enum LaneFSError: LocalizedError {
    case alreadyExists(String)
    case invalidName(String)

    var errorDescription: String? {
        switch self {
        case .alreadyExists(let name): return "“\(name)” already exists."
        case .invalidName(let reason): return reason
        }
    }
}

nonisolated enum LaneFS {
    /// The single dotfolder under the root that holds all of Lanes' own state:
    /// `archive/` (archived lanes) and `config/template/` (new-lane template).
    static let lanesDirName = ".lanes"
    /// Archived lanes live under `<root>/.lanes/archive/` (no leading dot — the
    /// `.lanes` parent already hides the whole tree).
    static let archiveDirName = "archive"
    static let metaKey = "lane"

    private static var fm: FileManager { .default }

    // MARK: - Well-known locations

    static func lanesDir(in root: URL) -> URL {
        root.appendingPathComponent(lanesDirName, isDirectory: true)
    }

    static func archiveDir(in root: URL) -> URL {
        lanesDir(in: root).appendingPathComponent(archiveDirName, isDirectory: true)
    }

    private static func configDir(in root: URL) -> URL {
        lanesDir(in: root).appendingPathComponent("config", isDirectory: true)
    }

    /// `<root>/.lanes/config/template` — its contents seed every new lane.
    static func templateDir(in root: URL) -> URL {
        configDir(in: root).appendingPathComponent("template", isDirectory: true)
    }

    /// `<root>/.lanes/config/template.catalog` — optional pointer to a template
    /// directory inside a catalog. When present it takes precedence over the
    /// local `template/` dir.
    static func templatePointer(in root: URL) -> URL {
        configDir(in: root).appendingPathComponent("template.catalog")
    }

    /// `<root>/.lanes/config/script` — each executable file (or `.catalog`
    /// pointer) is a custom lane-level action (run with the lane dir as cwd).
    static func scriptDir(in root: URL) -> URL {
        configDir(in: root).appendingPathComponent("script", isDirectory: true)
    }

    /// `<root>/.lanes/config/script/repository` — each executable file (or
    /// `.catalog` pointer) is a custom per-repository action (run with the repo
    /// dir as cwd).
    static func repoScriptDir(in root: URL) -> URL {
        scriptDir(in: root).appendingPathComponent("repository", isDirectory: true)
    }

    /// `<root>/.lanes/config/hook` — lifecycle hook scripts (e.g.
    /// `update-lane-description`), optionally backed by a `<name>.catalog` pointer.
    static func hookDir(in root: URL) -> URL {
        configDir(in: root).appendingPathComponent("hook", isDirectory: true)
    }

    /// `<root>/.lanes/config/clone-repo` — optional handler for the "Clone repo…"
    /// action (run with the lane dir as cwd and `REPO_URL`/`REPO_NAME` exported).
    /// When absent, Lanes falls back to a plain `git clone`.
    static func cloneScript(in root: URL) -> URL {
        configDir(in: root).appendingPathComponent("clone-repo")
    }

    /// `<root>/.lanes/config/clone-repo.catalog` — optional pointer to a
    /// clone-repo handler inside a catalog. When present it takes precedence over
    /// the local `clone-repo` file (like the hook/template singletons).
    static func cloneScriptPointer(in root: URL) -> URL {
        configDir(in: root).appendingPathComponent("clone-repo.catalog")
    }

    /// `<root>/.lanes/repos.json` — the per-root known-repos registry that backs
    /// the "Clone repo…" action (auto-harvested from discovered repos + manual
    /// additions).
    static func repoRegistryURL(in root: URL) -> URL {
        lanesDir(in: root).appendingPathComponent("repos.json")
    }

    // MARK: - Catalogs

    /// `<root>/.lanes/catalog` — subscribed catalogs (shared config git repos).
    static func catalogDir(in root: URL) -> URL {
        lanesDir(in: root).appendingPathComponent("catalog", isDirectory: true)
    }

    /// `<root>/.lanes/catalog/<id>` — one subscribed catalog.
    static func catalogDir(id: String, in root: URL) -> URL {
        catalogDir(in: root).appendingPathComponent(id, isDirectory: true)
    }

    /// `<root>/.lanes/catalog/<id>/catalog.json` — the catalog descriptor.
    static func catalogConfigURL(id: String, in root: URL) -> URL {
        catalogDir(id: id, in: root).appendingPathComponent("catalog.json")
    }

    /// `<root>/.lanes/catalog/<id>/checkout` — the catalog's git clone (a
    /// rebuildable cache; the descriptor is the source of truth).
    static func catalogCheckout(id: String, in root: URL) -> URL {
        catalogDir(id: id, in: root).appendingPathComponent("checkout", isDirectory: true)
    }

    // MARK: - Meta

    private static func metaURL(for laneURL: URL) -> URL {
        laneURL
            .appendingPathComponent(".lane", isDirectory: true)
            .appendingPathComponent("\(metaKey).json")
    }

    /// Load a lane's meta, creating `lane.json` (new UUID, createdAt now) if
    /// it is missing.
    static func loadOrCreateMeta(at laneURL: URL) throws -> LaneMeta {
        let url = metaURL(for: laneURL)
        if let meta = JSONFile.read(LaneMeta.self, at: url) {
            return meta
        }
        let meta = LaneMeta(id: UUID(), createdAt: Date(), lastOpenedAt: nil, summary: nil)
        try JSONFile.writeAtomic(meta, to: url)
        // The folder becomes a lane the moment its meta is first written —
        // whether we just created it or adopted an externally-made folder on
        // scan. Either way, seed it from the template here so both paths share
        // exactly one code path.
        applyTemplateIfPresent(to: laneURL)
        return meta
    }

    private static func lane(at url: URL) throws -> Lane {
        Lane(url: url, meta: try loadOrCreateMeta(at: url))
    }

    // MARK: - Listing

    private static func childDirectories(of dir: URL) -> [URL] {
        guard let entries = try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }
        return entries.filter { url in
            // skip dotfiles (belt-and-suspenders with skipsHiddenFiles) and
            // non-directories
            !url.lastPathComponent.hasPrefix(".")
                && (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        }
    }

    /// Lanes in `root`, sorted by lastOpenedAt desc (nil last), then name.
    /// `archivedOnly` selects **only** the archived lanes (under `archive/`)
    /// instead of the active ones — the list shows one set or the other, never
    /// a mix, so archived lanes are a distinct view rather than extra rows.
    static func lanes(in root: URL, archivedOnly: Bool = false) -> [Lane] {
        let urls = archivedOnly
            ? childDirectories(of: archiveDir(in: root))
            : childDirectories(of: root)
        let loaded = urls.compactMap { try? lane(at: $0) }
        return loaded.sorted { a, b in
            switch (a.lastOpenedAt, b.lastOpenedAt) {
            case let (x?, y?): return x == y ? a.name.localizedStandardCompare(b.name) == .orderedAscending : x > y
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
        }
    }

    // MARK: - Mutations

    /// Trim `raw` and reject anything that would not come back as a lane.
    ///
    /// A lane is *identified by its folder name*, so the name has to be a single
    /// path component that the scan in `lanes(in:)` will actually find again.
    /// Without this, a name carrying `/` or `..` resolves through
    /// `appendingPathComponent` into a directory somewhere else entirely, and a
    /// leading `.` produces a folder that `childDirectories` skips — both succeed
    /// and then simply never appear in the list. That silent orphaning is easy to
    /// hit from a script (`lanes create "$TITLE"`) and easy to hit by accident in
    /// the panel's text field, so both front ends validate here rather than each
    /// guarding for itself.
    static func validateName(_ raw: String) throws -> String {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            throw LaneFSError.invalidName("Lane name must not be empty.")
        }
        guard !name.contains("/") else {
            throw LaneFSError.invalidName("Lane name must not contain “/”.")
        }
        guard name != ".", name != ".." else {
            throw LaneFSError.invalidName("“\(name)” is not a valid lane name.")
        }
        guard !name.hasPrefix(".") else {
            throw LaneFSError.invalidName("Lane name must not start with “.” — it would be hidden from the lane list.")
        }
        return name
    }

    static func create(name rawName: String, in root: URL) throws -> Lane {
        let name = try validateName(rawName)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let dest = root.appendingPathComponent(name, isDirectory: true)
        guard !fm.fileExists(atPath: dest.path) else { throw LaneFSError.alreadyExists(name) }
        try fm.createDirectory(at: dest, withIntermediateDirectories: true)
        // Go through loadOrCreateMeta (via lane(at:)) so creation and external
        // adoption share the same meta-write + template-seeding logic.
        return try lane(at: dest)
    }

    @discardableResult
    static func touch(_ lane: Lane, now: Date = Date()) throws -> Lane {
        var meta = try loadOrCreateMeta(at: lane.url)
        meta.lastOpenedAt = now
        try JSONFile.writeAtomic(meta, to: metaURL(for: lane.url))
        return Lane(url: lane.url, meta: meta)
    }

    /// Set (or clear) the lane's one-line description. Returns the updated lane.
    static func setSummary(_ lane: Lane, to summary: String) throws -> Lane {
        var meta = try loadOrCreateMeta(at: lane.url)
        let trimmed = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        meta.summary = trimmed.isEmpty ? nil : trimmed
        try JSONFile.writeAtomic(meta, to: metaURL(for: lane.url))
        return Lane(url: lane.url, meta: meta)
    }

    static func archive(_ lane: Lane, in root: URL) throws -> Lane {
        let dir = archiveDir(in: root)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = uniqueDestination(in: dir, base: lane.name)
        try fm.moveItem(at: lane.url, to: dest)
        return try self.lane(at: dest)
    }

    static func unarchive(_ lane: Lane, in root: URL) throws -> Lane {
        let dest = uniqueDestination(in: root, base: lane.name)
        try fm.moveItem(at: lane.url, to: dest)
        return try self.lane(at: dest)
    }

    static func rename(_ lane: Lane, to rawName: String) throws -> Lane {
        let name = try validateName(rawName)
        let parent = lane.url.deletingLastPathComponent()
        let dest = parent.appendingPathComponent(name, isDirectory: true)
        guard !fm.fileExists(atPath: dest.path) else { throw LaneFSError.alreadyExists(name) }
        try fm.moveItem(at: lane.url, to: dest)
        // id in lane.json keeps identity; reload at the new url.
        return try self.lane(at: dest)
    }

    /// Delete a lane robustly, even while another app (Fork, an editor) still
    /// has files inside its git clone open.
    ///
    /// A bare recursive `removeItem` races such apps: as it empties a directory
    /// and then `rmdir`s it, the other app writes a fresh file back in (index
    /// refresh, fetch head, Fork's `.git/fork-settings`, …), the `rmdir` fails
    /// with ENOTEMPTY, and the whole call throws mid-traversal — leaving the
    /// lane half-deleted (the "fails on the first try" symptom).
    ///
    /// Instead: atomically move the lane aside with a single `rename(2)`, which
    /// always succeeds regardless of open handles and instantly removes it from
    /// the list, then recursively delete the staged copy. The staged name is
    /// hidden so a partial teardown can never resurface as a visible lane, and
    /// the delete is retried to absorb any residual writes from an app that
    /// still had the *old* path open.
    static func delete(_ lane: Lane) throws {
        let parent = lane.url.deletingLastPathComponent()
        let staged = parent.appendingPathComponent(
            ".\(lane.url.lastPathComponent).deleting-\(UUID().uuidString.prefix(8))",
            isDirectory: true)
        try fm.moveItem(at: lane.url, to: staged)   // atomic; this is the user-visible delete
        removeWithRetry(staged)                      // best-effort; never throws
    }

    /// Recursively delete `url`, retrying a few times with a short backoff so a
    /// straggling write from an app that still had the tree open can't abort it.
    /// Best-effort: if it still can't finish, the (hidden) folder is left behind
    /// rather than surfacing an error for an already-removed lane.
    private static func removeWithRetry(_ url: URL, attempts: Int = 4) {
        for attempt in 0..<attempts {
            do {
                try fm.removeItem(at: url)
                return
            } catch {
                guard attempt < attempts - 1 else { return }
                Thread.sleep(forTimeInterval: 0.15 * Double(attempt + 1))
            }
        }
    }

    // MARK: - Helpers

    /// Copy the contents of the effective template dir into a freshly minted
    /// lane. The root is the lane's parent (active lanes sit directly under the
    /// root). A `template.catalog` pointer takes precedence over the local
    /// `template/` dir. No-op when there is no template. Existing entries in the
    /// lane (e.g. the `.lane` meta we just wrote) are never clobbered.
    private static func applyTemplateIfPresent(to laneURL: URL) {
        let root = laneURL.deletingLastPathComponent()
        let pointer = templatePointer(in: root)
        let template = Catalogs.resolveItemFolder(at: pointer, root: root) ?? templateDir(in: root)
        guard let entries = try? fm.contentsOfDirectory(
            at: template, includingPropertiesForKeys: nil, options: []
        ) else { return }
        // A catalog template item folder also holds a lanes-item.json companion;
        // it's metadata, not template content, so never seed it into the lane.
        for entry in entries where entry.lastPathComponent != Catalogs.itemManifestFilename {
            let dest = laneURL.appendingPathComponent(entry.lastPathComponent)
            guard !fm.fileExists(atPath: dest.path) else { continue }
            try? fm.copyItem(at: entry, to: dest)
        }
    }

    /// First of `base`, `base-2`, `base-3`, … that does not exist in `dir`.
    private static func uniqueDestination(in dir: URL, base: String) -> URL {
        let first = dir.appendingPathComponent(base, isDirectory: true)
        if !fm.fileExists(atPath: first.path) { return first }
        var n = 2
        while true {
            let candidate = dir.appendingPathComponent("\(base)-\(n)", isDirectory: true)
            if !fm.fileExists(atPath: candidate.path) { return candidate }
            n += 1
        }
    }
}
