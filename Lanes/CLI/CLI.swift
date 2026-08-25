//
//  CLI.swift
//  Lanes
//
//  The `lanes` command-line interface, hosted inside the app binary. `main.swift`
//  asks `CLI.parse` whether this invocation is a CLI one; if it is, the process
//  runs the command and exits without ever touching NSApplication.
//
//  Everything here is a thin wrapper over the same `nonisolated` model layer the
//  panel drives (`LaneFS`, `LaneHooks`, `TicketProvider`, `ScriptItems`), so the
//  rules that are easy to get wrong — archive collisions, the staged-rename
//  delete, template seeding, hook order, `.catalog` pointer resolution — have
//  exactly one implementation.
//

import Foundation

nonisolated enum CLIError: LocalizedError {
    /// Bad arguments: exits 2, prints usage guidance.
    case usage(String)
    /// Everything else that went wrong at runtime: exits 1.
    case runtime(String)

    var errorDescription: String? {
        switch self {
        case .usage(let message), .runtime(let message): return message
        }
    }
}

nonisolated enum CLI {
    /// Subcommands that switch the binary into CLI mode.
    static let commands: Set<String> = [
        "list", "show", "create", "rename", "describe",
        "archive", "unarchive", "delete", "refresh",
        "ticket", "script", "root", "help",
    ]

    /// Top-level flags that are also CLI-mode triggers.
    static let topLevelFlags: Set<String> = ["--help", "-h", "--version"]

    /// The CLI arguments (argv minus the program name) when this invocation is a
    /// CLI one, else nil — in which case the caller starts the GUI.
    ///
    /// A GUI launch arrives with arguments of macOS's own choosing — `-psn_0_…`
    /// from LaunchServices, Xcode's `-NSDocumentRevisionsDebugMode YES`,
    /// `-AppleLanguages` — and none of them may be mistaken for a command.
    /// Those are all **single-dash** `-Key value` arguments, which is the shape
    /// this uses to tell the two worlds apart:
    ///
    /// - a known command or top-level flag → CLI;
    /// - anything starting with `--` → CLI, so a mistyped `--jsno` is reported
    ///   rather than silently starting the app (macOS never passes `--`);
    /// - anything else starting with `-` → the GUI, system arguments;
    /// - a bare word → CLI, so a typo like `lanes lst` fails with usage.
    ///
    /// Deciding on shape rather than on `isatty` matters: the CLI's whole point
    /// is being scripted, and a pipeline has no terminal — keying off one would
    /// make a typo in a script launch a menu-bar app and hang, the exact failure
    /// this is meant to prevent.
    static func parse(_ argv: [String]) -> [String]? {
        let args = Array(argv.dropFirst())
        guard let first = args.first else { return nil }
        if commands.contains(first) || topLevelFlags.contains(first) { return args }
        if first.hasPrefix("--") { return args }
        if first.hasPrefix("-") { return nil }
        return args
    }

    /// Run a parsed CLI invocation and return the process exit status:
    /// 0 success, 1 runtime failure, 2 usage error.
    static func run(_ args: [String]) -> Int32 {
        do {
            try dispatch(args)
            return 0
        } catch let error as CLIError {
            printError(error.localizedDescription)
            if case .usage = error { printError("Run `lanes --help` for usage.") }
            return error.isUsage ? 2 : 1
        } catch let error as ExitStatus {
            // A `script run` child exited nonzero: mirror its status verbatim
            // rather than flattening every failure to 1.
            return error.status
        } catch {
            printError(error.localizedDescription)
            return 1
        }
    }

    // MARK: - Dispatch

    private static func dispatch(_ argv: [String]) throws {
        let command = argv[0]
        let rest = Array(argv.dropFirst())

        if topLevelFlags.contains(command) {
            if command == "--version" { print(AppInfo.versionString) } else { print(usage) }
            return
        }

        switch command {
        case "help":
            print(usage)
        case "list":
            try Commands.list(Args(rest, allowed: ["archived", "repos", "json", "root"]))
        case "show":
            try Commands.show(Args(rest, allowed: ["archived", "repos", "json", "root"]))
        case "create":
            try Commands.create(Args(rest, allowed: ["json", "root"]))
        case "rename":
            try Commands.rename(Args(rest, allowed: ["archived", "root"]))
        case "describe":
            try Commands.describe(Args(rest, allowed: ["archived", "root"]))
        case "archive":
            try Commands.archive(Args(rest, allowed: ["root"]))
        case "unarchive":
            try Commands.unarchive(Args(rest, allowed: ["root"]))
        case "delete":
            try Commands.delete(Args(rest, allowed: ["archived", "yes", "root"]))
        case "refresh":
            try Commands.refresh(Args(rest, allowed: ["archived", "root"]))
        case "root":
            try Commands.root(Args(rest, allowed: ["root"]))
        case "ticket":
            try dispatchTicket(rest)
        case "script":
            try dispatchScript(rest)
        default:
            throw CLIError.usage(command.hasPrefix("-")
                ? "Unknown option “\(command)”."
                : "Unknown command “\(command)”.")
        }
    }

    private static func dispatchTicket(_ argv: [String]) throws {
        guard let sub = argv.first else {
            throw CLIError.usage("`lanes ticket` needs a subcommand: list, link, or unlink.")
        }
        let rest = Array(argv.dropFirst())
        switch sub {
        case "list":   try Commands.ticketList(Args(rest, allowed: ["archived", "json", "root"]))
        case "link":   try Commands.ticketLink(Args(rest, allowed: ["archived", "root", "url"]))
        case "unlink": try Commands.ticketUnlink(Args(rest, allowed: ["archived", "root"]))
        default:       throw CLIError.usage("Unknown `lanes ticket` subcommand “\(sub)”.")
        }
    }

    private static func dispatchScript(_ argv: [String]) throws {
        guard let sub = argv.first else {
            throw CLIError.usage("`lanes script` needs a subcommand: list or run.")
        }
        let rest = Array(argv.dropFirst())
        switch sub {
        case "list": try Commands.scriptList(Args(rest, allowed: ["archived", "json", "root", "repo"]))
        case "run":  try Commands.scriptRun(Args(rest, allowed: ["archived", "root", "repo"]))
        default:     throw CLIError.usage("Unknown `lanes script` subcommand “\(sub)”.")
        }
    }

    // MARK: - Usage

    static let usage = """
        lanes — command-line access to the Lanes app.

        USAGE
          lanes <command> [<args>] [--root <path>]

        LANES
          list [--archived] [--repos] [--json]     List lanes in the root.
          show <lane> [--repos] [--json]           Show one lane in detail.
          create <name> [--json]                   Create a lane (seeds the template, runs hooks).
          rename <lane> <new-name>                 Rename a lane, keeping its id.
          describe <lane> <text>                   Set the description; {{badge:…}} / {{refresh:…}} allowed.
          archive <lane>                           Run the cleanup hook, then archive.
          unarchive <lane>                         Restore an archived lane.
          delete <lane> --yes                      Run the cleanup hook, then delete permanently.
          refresh [<lane>]                         Re-run the lifecycle hooks (the ⌘R equivalent).

        TICKETS
          ticket list <lane> [--json]              List the lane's linked tickets.
          ticket link <lane> <KEY> [--url <url>]   Link a ticket (idempotent).
          ticket unlink <lane> <KEY>               Remove a ticket link.

        SCRIPTS
          script list [<lane>] [--repo <name>]     List the configured actions.
          script run <lane> <name> [--repo <name>] Run one, streaming its output.

        OTHER
          root                                     Print the configured root folder.
          --help, --version

        The root is taken from --root, else $LANES_ROOT, else the root configured
        in the Lanes app. A <lane> is matched by folder name, then id, then path;
        pass --archived to look among archived lanes instead.

        See doc/CLI.md for the full reference.
        """

    // MARK: - Output helpers

    static func printError(_ message: String) {
        FileHandle.standardError.write(Data("lanes: \(message)\n".utf8))
    }
}

private extension CLIError {
    var isUsage: Bool {
        if case .usage = self { return true }
        return false
    }
}

/// Thrown to propagate a child process's exit status unchanged (`script run`).
nonisolated struct ExitStatus: Error {
    let status: Int32
}

// MARK: - Argument parsing

/// A tiny argument model: `--flag`, `--option value`, and positionals.
///
/// `allowed` is the set of option/flag names each command accepts (without the
/// `--`); anything else is a usage error, so a typo like `--jsno` fails loudly
/// instead of being silently ignored.
nonisolated struct Args {
    /// Options that take a following value; every other `--name` is a boolean.
    static let valueOptions: Set<String> = ["root", "url", "repo"]

    private(set) var positionals: [String] = []
    private var flags: Set<String> = []
    private var options: [String: String] = [:]

    init(_ raw: [String], allowed: Set<String>) throws {
        var iterator = raw.makeIterator()
        // Everything after a bare `--` is a positional, whatever it looks like.
        // Lane names and descriptions are arbitrary text, so a value may legally
        // begin with `--` (`lanes describe x -- "--> triage"`); without the
        // terminator such a value is unrepresentable.
        var endOfOptions = false
        while let token = iterator.next() {
            if !endOfOptions, token == "--" {
                endOfOptions = true
                continue
            }
            guard !endOfOptions, token.hasPrefix("--"), token.count > 2 else {
                positionals.append(token)
                continue
            }
            let name = String(token.dropFirst(2))
            guard allowed.contains(name) else {
                throw CLIError.usage("Unknown option “\(token)” for this command.")
            }
            if Self.valueOptions.contains(name) {
                guard let value = iterator.next() else {
                    throw CLIError.usage("Option “\(token)” needs a value.")
                }
                options[name] = value
            } else {
                flags.insert(name)
            }
        }
    }

    func flag(_ name: String) -> Bool { flags.contains(name) }
    func option(_ name: String) -> String? { options[name] }

    /// The positional at `index`, or a usage error naming what was expected.
    func positional(_ index: Int, _ what: String) throws -> String {
        guard positionals.indices.contains(index) else {
            throw CLIError.usage("Missing <\(what)>.")
        }
        return positionals[index]
    }

    /// Reject leftover positionals so a quoting mistake (an unquoted lane name
    /// arriving as several arguments) surfaces instead of being ignored.
    func requireNoExtras(after count: Int) throws {
        guard positionals.count <= count else {
            throw CLIError.usage("Unexpected extra argument “\(positionals[count])”.")
        }
    }
}
