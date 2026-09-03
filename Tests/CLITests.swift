//
//  CLITests.swift
//  Lanes
//
//  Regression tests for the `lanes` CLI and the lane-name rules it shares with
//  the panel. Run with `./test.sh`.
//
//  There is no XCTest target (see CLAUDE.md); this is the repo's `swiftc`
//  harness pattern made durable — a plain executable compiled against the real
//  sources, asserting against real fixtures in a temp directory. `expect` records
//  a failure and keeps going, so one broken case doesn't hide the rest, and the
//  process exits nonzero if anything failed.
//
//  Every case here was written against a defect found in review: each one failed
//  before the corresponding fix.
//

import Foundation

// MARK: - Tiny assertion harness

nonisolated(unsafe) private var failures: [String] = []
nonisolated(unsafe) private var checks = 0

private func expect(_ condition: Bool, _ what: String,
                    file: StaticString = #file, line: UInt = #line) {
    checks += 1
    if !condition {
        failures.append("  ✗ \(what)  (\(URL(fileURLWithPath: "\(file)").lastPathComponent):\(line))")
    }
}

private func expectEqual<T: Equatable>(_ actual: T, _ expected: T, _ what: String,
                                       file: StaticString = #file, line: UInt = #line) {
    checks += 1
    if actual != expected {
        failures.append("  ✗ \(what)\n      expected: \(expected)\n      actual:   \(actual)"
                        + "  (\(URL(fileURLWithPath: "\(file)").lastPathComponent):\(line))")
    }
}

/// Assert that `body` throws. Returns the error so callers can inspect it.
@discardableResult
private func expectThrows(_ what: String, _ body: () throws -> Void,
                          file: StaticString = #file, line: UInt = #line) -> Error? {
    checks += 1
    do {
        try body()
        failures.append("  ✗ \(what) — expected a throw, none happened"
                        + "  (\(URL(fileURLWithPath: "\(file)").lastPathComponent):\(line))")
        return nil
    } catch {
        return error
    }
}

private func expectNoThrow(_ what: String, _ body: () throws -> Void,
                           file: StaticString = #file, line: UInt = #line) {
    checks += 1
    do {
        try body()
    } catch {
        failures.append("  ✗ \(what) — unexpected throw: \(error)"
                        + "  (\(URL(fileURLWithPath: "\(file)").lastPathComponent):\(line))")
    }
}

private func section(_ name: String) { print("\n\(name)") }

// MARK: - Fixtures

private let fm = FileManager.default

/// A fresh temp directory, removed when the run ends.
private func makeTempDir(_ label: String) -> URL {
    let url = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        .appendingPathComponent("lanes-tests-\(label)-\(UUID().uuidString.prefix(8))",
                                isDirectory: true)
        .resolvingSymlinksInPath()
    try? fm.createDirectory(at: url, withIntermediateDirectories: true)
    tempDirs.append(url)
    return url
}

nonisolated(unsafe) private var tempDirs: [URL] = []

private func args(_ tokens: [String], allowed: Set<String>) throws -> Args {
    try Args(tokens, allowed: allowed)
}

// MARK: - Tests

/// Review finding: `create`/`rename` accepted path separators, so a name with a
/// "/" or ".." wrote a directory outside the root, reported success, and then
/// never appeared in `list`. A leading "." produced a folder `childDirectories`
/// skips. Both front ends now go through `LaneFS.validateName`.
private func testLaneNameValidation() {
    section("LaneFS.validateName / create / rename")
    // The root sits one level inside a sandbox, so a name that escapes with ".."
    // lands in the sandbox — somewhere this test owns and cleans up — instead of
    // littering $TMPDIR. (Before the fix it really did escape, and the leftovers
    // then made the next run's assertion fail for the wrong reason.)
    let sandbox = makeTempDir("names")
    let root = sandbox.appendingPathComponent("root", isDirectory: true)
    try? fm.createDirectory(at: root, withIntermediateDirectories: true)

    for bad in ["../escape", "a/b", "..", ".", ".hidden", "", "   "] {
        expectThrows("create rejects “\(bad)”") { _ = try LaneFS.create(name: bad, in: root) }
    }

    // Nothing escaped, and nothing was left behind inside the root.
    let parent = sandbox
    expect(!fm.fileExists(atPath: parent.appendingPathComponent("escape").path),
           "no directory created outside the root")
    expectEqual(LaneFS.lanes(in: root).count, 0, "no lanes created by rejected names")

    // Valid names still work, and are trimmed.
    expectNoThrow("create accepts a normal name") { _ = try LaneFS.create(name: "  alpha  ", in: root) }
    expectEqual(LaneFS.lanes(in: root).map(\.name), ["alpha"], "name is trimmed")

    guard let alpha = LaneFS.lanes(in: root).first else { return }
    for bad in ["../escaped", "x/y", ".dot", ""] {
        expectThrows("rename rejects “\(bad)”") { _ = try LaneFS.rename(alpha, to: bad) }
    }
    expect(!fm.fileExists(atPath: parent.appendingPathComponent("escaped").path),
           "rename did not escape the root")
    expectNoThrow("rename accepts a normal name") { _ = try LaneFS.rename(alpha, to: "beta") }
    expectEqual(LaneFS.lanes(in: root).map(\.name), ["beta"], "rename applied")

    // Identity survives a rename — the pre-existing contract, guarded here
    // because validateName now sits in front of it.
    expectEqual(LaneFS.lanes(in: root).first?.id, alpha.id, "rename keeps the lane id")
}

/// Review finding: `contentsOfDirectory` returns zero entries for a URL that is
/// a symlink to a directory, so a root passed via `--root`/`$LANES_ROOT` behind
/// a link listed as empty and every command quietly did nothing.
private func testSymlinkedRoot() {
    section("Symlinked roots and path selectors")
    let real = makeTempDir("symlink-real")
    _ = try? LaneFS.create(name: "alpha", in: real)

    let link = real.deletingLastPathComponent()
        .appendingPathComponent("lanes-tests-link-\(UUID().uuidString.prefix(8))")
    try? fm.createSymbolicLink(at: link, withDestinationURL: real)
    tempDirs.append(link)

    // The bug, at the Foundation level — kept as a test so the reason the fix
    // exists stays visible if someone reverts it.
    let rawEntries = (try? fm.contentsOfDirectory(
        at: URL(fileURLWithPath: link.path, isDirectory: true),
        includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
    expectEqual(rawEntries.count, 0, "Foundation still returns nothing for an unresolved symlink root")

    // resolveRoot must canonicalize, so the lane is found through the link.
    expectNoThrow("root behind a symlink lists its lanes") {
        let parsed = try args(["--root", link.path], allowed: ["root"])
        guard let resolved = CLIContext.resolveRoot(parsed) else {
            throw CLIError.runtime("resolveRoot returned nil")
        }
        expectEqual(resolved.path, real.path, "resolveRoot canonicalizes the symlink")
        expectEqual(LaneFS.lanes(in: resolved).map(\.name), ["alpha"],
                    "lanes are listed through a symlinked root")
    }

    // And a lane addressed by a path that runs through the link resolves too.
    expectNoThrow("lane selected by a symlinked path") {
        let parsed = try args(["--root", real.path], allowed: ["root"])
        let context = try CLIContext.make(parsed)
        let lane = try LaneSelector.resolve(link.appendingPathComponent("alpha").path,
                                            in: context, archivedOnly: false)
        expectEqual(lane.name, "alpha", "symlinked lane path resolves")
    }
}

/// Review finding: any `--`-prefixed token was treated as an option wherever it
/// appeared, and a bare `--` was swallowed as a positional instead of ending
/// option parsing — so a description like "--> triage" was unrepresentable.
private func testArgsTerminator() {
    section("Args: -- end-of-options")

    expectThrows("a stray --flag is still rejected") {
        _ = try args(["lane", "--nope"], allowed: ["root"])
    }

    expectNoThrow("-- makes the rest positional") {
        let parsed = try args(["lane", "--", "--> needs triage"], allowed: ["root"])
        expectEqual(parsed.positionals, ["lane", "--> needs triage"], "positionals after --")
    }

    expectNoThrow("-- does not swallow earlier options") {
        let parsed = try args(["--root", "/tmp/x", "lane", "--", "--weird"], allowed: ["root"])
        expectEqual(parsed.option("root"), "/tmp/x", "option before -- still parsed")
        expectEqual(parsed.positionals, ["lane", "--weird"], "positionals after --")
    }

    expectNoThrow("a second -- is a literal positional") {
        let parsed = try args(["--", "--", "x"], allowed: [])
        expectEqual(parsed.positionals, ["--", "x"], "only the first -- is the terminator")
    }

    // Values are still required, and unknown options still fail loudly.
    expectThrows("an option missing its value is a usage error") {
        _ = try args(["--root"], allowed: ["root"])
    }
}

/// Review finding: `CLI.parse` decides between the CLI and starting the menu-bar
/// app. Getting it wrong means a typo in a script launches a GUI and hangs, so
/// every branch is pinned here.
private func testParseDispatch() {
    section("CLI.parse: CLI vs GUI dispatch")
    func parse(_ tokens: [String]) -> [String]? { CLI.parse(["/path/to/Lanes"] + tokens) }

    expect(parse([]) == nil, "no arguments starts the GUI")
    expect(parse(["-psn_0_12345"]) == nil, "LaunchServices -psn starts the GUI")
    expect(parse(["-NSDocumentRevisionsDebugMode", "YES"]) == nil, "Xcode arguments start the GUI")
    expect(parse(["-AppleLanguages", "(en)"]) == nil, "system -Apple arguments start the GUI")

    expectEqual(parse(["list"]) ?? [], ["list"], "a known command is CLI")
    expectEqual(parse(["--help"]) ?? [], ["--help"], "--help is CLI")
    expectEqual(parse(["--version"]) ?? [], ["--version"], "--version is CLI")
    expect(parse(["lst"]) != nil, "a bare-word typo is CLI (so it reports usage, not a GUI launch)")
    expect(parse(["--jsno"]) != nil, "an unknown --option is CLI, not a GUI launch")
    expectEqual(parse(["script", "run", "x", "y"]) ?? [], ["script", "run", "x", "y"],
                "subcommand arguments pass through intact")
}

/// Review finding: `String.padding(toLength:)` counts UTF-16 units while the
/// column width is computed with `.count`, so a title containing an emoji was
/// silently truncated in the human listing.
private func testColumnPadding() {
    section("CLIOutput.pad")
    expectEqual(CLIOutput.pad("Hi", to: 7), "Hi     ", "pads a plain string")
    expectEqual(CLIOutput.pad("🎉 Party", to: 7), "🎉 Party", "non-BMP title is not truncated")
    expectEqual(CLIOutput.pad("🎉 Party", to: 10), "🎉 Party   ", "non-BMP title pads to width")
    expectEqual(CLIOutput.pad("much longer than width", to: 3), "much longer than width",
                "never truncates when longer than the column")
    expectEqual(CLIOutput.pad("x", to: 0), "x", "zero width is a no-op")
}

/// Review finding: `script list` ignored its lane argument entirely, so a
/// misspelled lane still printed a list and exited 0 — reading as confirmation
/// the lane existed, while `script run` rejected the very same name.
private func testScriptTargetValidation() {
    section("script list / run target validation")
    let root = makeTempDir("scripts")
    let scriptDir = root.appendingPathComponent(".lanes/config/script", isDirectory: true)
    try? fm.createDirectory(at: scriptDir, withIntermediateDirectories: true)
    let script = scriptDir.appendingPathComponent("10---bolt---Hi.sh")
    try? "#!/bin/sh\necho hi\n".write(to: script, atomically: true, encoding: .utf8)
    try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
    _ = try? LaneFS.create(name: "alpha", in: root)

    func run(_ tokens: [String]) throws {
        try Commands.scriptList(try args(tokens + ["--root", root.path],
                                         allowed: ["archived", "json", "root", "repo"]))
    }

    expectNoThrow("script list with no lane works") { try run([]) }
    expectNoThrow("script list with a real lane works") { try run(["alpha"]) }
    expectThrows("script list rejects an unknown lane") { try run(["no-such-lane"]) }
    expectThrows("script list rejects an unknown repo") { try run(["alpha", "--repo", "ghost"]) }
    expectThrows("script list rejects --repo without a lane") { try run(["--repo", "ghost"]) }

    // The scripts themselves are still discovered (the fix must not break listing).
    expectEqual(ScriptItems.matching("Hi", in: scriptDir, root: root).count, 1,
                "the action is still resolvable by title")
    expectEqual(ScriptItems.matching("10---bolt---Hi.sh", in: scriptDir, root: root).count, 1,
                "the action is still resolvable by filename")
}

/// The composite lifecycle steps must run their hook. Guards the shared-logic
/// contract that `LaneOperations` exists to hold: if `cleanup` stops firing
/// before archive/delete, a lane's terminal and browser windows are orphaned.
private func testLifecycleHooksFire() {
    section("LaneOperations runs the lifecycle hooks")
    let root = makeTempDir("hooks")
    let hookDir = root.appendingPathComponent(".lanes/config/hook", isDirectory: true)
    try? fm.createDirectory(at: hookDir, withIntermediateDirectories: true)
    let log = root.appendingPathComponent("hook.log")

    func writeHook(_ name: String, _ body: String) {
        let url = hookDir.appendingPathComponent(name)
        try? body.write(to: url, atomically: true, encoding: .utf8)
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }
    writeHook("update-lane-description", "#!/bin/sh\necho \"{{badge:green:ok}} described\"\n")
    // Records whether the lane folder still exists when cleanup runs — the whole
    // point of running it *before* the archive/delete.
    writeHook("cleanup", """
        #!/bin/sh
        [ -d "$LANE_DIR" ] && echo "cleanup:$LANE_NAME:dir-present" >> "\(log.path)"
        """)

    let hooks = LaneHooks(shell: Shell(), baseURL: { nil })

    guard let lane = try? LaneOperations.create(name: "alpha", root: root, hooks: hooks) else {
        expect(false, "LaneOperations.create succeeded"); return
    }
    expectEqual(lane.summary, "{{badge:green:ok}} described", "create runs update-lane-description")

    expectNoThrow("archive succeeds") { _ = try LaneOperations.archive(lane, root: root, hooks: hooks) }
    guard let archived = LaneFS.lanes(in: root, archivedOnly: true).first else {
        expect(false, "lane landed in the archive"); return
    }
    expectNoThrow("unarchive succeeds") { _ = try LaneFS.unarchive(archived, in: root) }
    guard let restored = LaneFS.lanes(in: root).first else {
        expect(false, "lane came back"); return
    }
    expectNoThrow("delete succeeds") { try LaneOperations.delete(restored, root: root, hooks: hooks) }

    let logged = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
    let cleanupRuns = logged.split(separator: "\n").count
    expectEqual(cleanupRuns, 2, "cleanup ran for both archive and delete, with the folder present")
    expectEqual(LaneFS.lanes(in: root).count, 0, "lane is gone after delete")
    let residue = (try? fm.contentsOfDirectory(atPath: root.path))?
        .filter { $0.hasPrefix(".") && $0.contains("deleting") } ?? []
    expectEqual(residue, [], "delete leaves no staging residue")
}

/// The lane a `<lane>` argument selects, by each accepted form.
private func testLaneSelector() {
    section("LaneSelector")
    let root = makeTempDir("selector")
    _ = try? LaneFS.create(name: "alpha", in: root)
    _ = try? LaneFS.create(name: "beta", in: root)
    guard let parsed = try? args(["--root", root.path], allowed: ["root"]),
          let context = try? CLIContext.make(parsed),
          let alpha = LaneFS.lanes(in: root).first(where: { $0.name == "alpha" }) else {
        expect(false, "selector fixtures built"); return
    }

    func resolve(_ selector: String) throws -> Lane {
        try LaneSelector.resolve(selector, in: context, archivedOnly: false)
    }
    expectEqual(try? resolve("alpha").name, "alpha", "by name")
    expectEqual(try? resolve("ALPHA").name, "alpha", "by name, case-insensitively")
    expectEqual(try? resolve(alpha.id.uuidString).name, "alpha", "by id")
    expectEqual(try? resolve(alpha.url.path).name, "alpha", "by path")
    expectThrows("unknown selector throws") { _ = try resolve("nope") }
    expectThrows("an archived-only lookup does not find an active lane") {
        _ = try LaneSelector.resolve("alpha", in: context, archivedOnly: true)
    }
}

// MARK: - Runner

/// Run every test, print the summary, and return the process exit status.
/// Called from `Tests/main.swift` — Swift only allows top-level code in a file
/// literally named `main.swift`, so the entry point lives there and the tests
/// live here.
func runAllTests() -> Int32 {
    testLaneNameValidation()
    testSymlinkedRoot()
    testArgsTerminator()
    testParseDispatch()
    testColumnPadding()
    testScriptTargetValidation()
    testLifecycleHooksFire()
    testLaneSelector()

    for dir in tempDirs { try? fm.removeItem(at: dir) }

    print("\n" + String(repeating: "─", count: 60))
    if failures.isEmpty {
        print("PASS — \(checks) checks")
        return 0
    }
    print("FAIL — \(failures.count) of \(checks) checks failed\n")
    for failure in failures { print(failure) }
    return 1
}
