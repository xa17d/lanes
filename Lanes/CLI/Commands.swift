//
//  Commands.swift
//  Lanes
//
//  One function per CLI command. Each is a thin shell around the same shared
//  logic the panel uses — `LaneOperations` for the composite lifecycle steps,
//  `LaneFS` for the single-call ones, `LaneHooks` for ⌘R, `TicketProvider` for
//  ticket links, and `ScriptItems` for resolving custom actions — so there is no
//  second implementation of any rule here.
//

import Foundation

nonisolated enum Commands {
    // MARK: - Lanes

    static func list(_ args: Args) throws {
        try args.requireNoExtras(after: 0)
        let context = try CLIContext.make(args)
        let lanes = context.lanes(archivedOnly: args.flag("archived"))
        let dtos = lanes.map { CLIOutput.lane($0, context: context, includeRepos: args.flag("repos")) }

        if args.flag("json") {
            try CLIOutput.emitJSON(dtos)
        } else if dtos.isEmpty {
            print("No \(args.flag("archived") ? "archived " : "")lanes in \(context.root.path).")
        } else {
            for dto in dtos { CLIOutput.printLane(dto) }
        }
    }

    static func show(_ args: Args) throws {
        try args.requireNoExtras(after: 1)
        let context = try CLIContext.make(args)
        let lane = try LaneSelector.resolve(from: args, at: 0, in: context)
        let dto = CLIOutput.lane(lane, context: context, includeRepos: args.flag("repos"))
        if args.flag("json") { try CLIOutput.emitJSON(dto) } else { CLIOutput.printLaneDetail(dto) }
    }

    static func create(_ args: Args) throws {
        try args.requireNoExtras(after: 1)
        // Trimming and validation live in `LaneFS.validateName`, shared with the
        // panel — a name with a "/" or a leading "." is rejected, not silently
        // turned into a directory that never shows up as a lane.
        let name = try args.positional(0, "name")
        let context = try CLIContext.make(args)
        // Same call the panel's "New lane…" makes: create, seed the template,
        // then run extract-ticket + update-lane-description.
        let lane = try LaneOperations.create(name: name, root: context.root, hooks: context.hooks)
        if args.flag("json") {
            try CLIOutput.emitJSON(CLIOutput.lane(lane, context: context, includeRepos: false))
        } else {
            print(lane.url.path)
        }
    }

    static func rename(_ args: Args) throws {
        try args.requireNoExtras(after: 2)
        let context = try CLIContext.make(args)
        let lane = try LaneSelector.resolve(from: args, at: 0, in: context)
        let renamed = try LaneFS.rename(lane, to: try args.positional(1, "new-name"))
        print(renamed.url.path)
    }

    static func describe(_ args: Args) throws {
        try args.requireNoExtras(after: 2)
        let context = try CLIContext.make(args)
        let lane = try LaneSelector.resolve(from: args, at: 0, in: context)
        let text = try args.positional(1, "text")
        let updated = try LaneFS.setSummary(lane, to: text)
        print(updated.summary ?? "")
    }

    static func archive(_ args: Args) throws {
        try args.requireNoExtras(after: 1)
        let context = try CLIContext.make(args)
        // Archiving always targets an active lane, so never search the archive.
        let lane = try LaneSelector.resolve(try args.positional(0, "lane"),
                                            in: context, archivedOnly: false)
        let archived = try LaneOperations.archive(lane, root: context.root, hooks: context.hooks)
        print(archived.url.path)
    }

    static func unarchive(_ args: Args) throws {
        try args.requireNoExtras(after: 1)
        let context = try CLIContext.make(args)
        let lane = try LaneSelector.resolve(try args.positional(0, "lane"),
                                            in: context, archivedOnly: true)
        let restored = try LaneFS.unarchive(lane, in: context.root)
        print(restored.url.path)
    }

    static func delete(_ args: Args) throws {
        try args.requireNoExtras(after: 1)
        let context = try CLIContext.make(args)
        let lane = try LaneSelector.resolve(from: args, at: 0, in: context)
        // The panel makes you pick "Delete permanently" from a confirm level;
        // --yes is the non-interactive equivalent. Never infer it.
        guard args.flag("yes") else {
            throw CLIError.usage("Refusing to delete “\(lane.name)” without --yes.")
        }
        try LaneOperations.delete(lane, root: context.root, hooks: context.hooks)
        print("Deleted \(lane.url.path)")
    }

    /// ⌘R for the command line: re-run the lifecycle hooks. With no lane, every
    /// lane in the root, printing each as it lands — the hooks usually shell out
    /// to a ticket tracker, so a silent multi-lane run looks hung.
    static func refresh(_ args: Args) throws {
        try args.requireNoExtras(after: 1)
        let context = try CLIContext.make(args)
        let targets: [Lane]
        if args.positionals.isEmpty {
            targets = context.lanes(archivedOnly: args.flag("archived"))
        } else {
            targets = [try LaneSelector.resolve(from: args, at: 0, in: context)]
        }
        for lane in targets {
            let updated = context.hooks.apply(to: lane, root: context.root)
            let markup = DescriptionMarkup.parse(from: updated.summary)
            print("\(updated.name)\(markup.body.isEmpty ? "" : ": \(markup.body)")")
        }
    }

    static func root(_ args: Args) throws {
        try args.requireNoExtras(after: 0)
        print(try CLIContext.make(args).root.path)
    }

    // MARK: - Tickets

    static func ticketList(_ args: Args) throws {
        try args.requireNoExtras(after: 1)
        let context = try CLIContext.make(args)
        let lane = try LaneSelector.resolve(from: args, at: 0, in: context)
        let dto = CLIOutput.lane(lane, context: context, includeRepos: false)
        if args.flag("json") {
            try CLIOutput.emitJSON(dto.tickets)
        } else {
            for ticket in dto.tickets {
                print([ticket.key, ticket.url].compactMap { $0 }.joined(separator: "  "))
            }
        }
    }

    static func ticketLink(_ args: Args) throws {
        try args.requireNoExtras(after: 2)
        let context = try CLIContext.make(args)
        let lane = try LaneSelector.resolve(from: args, at: 0, in: context)
        let key = try args.positional(1, "KEY")
        var override: URL?
        if let raw = args.option("url") {
            guard let url = URL(string: raw) else { throw CLIError.usage("Invalid --url “\(raw)”.") }
            override = url
        }
        let added = try TicketProvider.link(key: key, urlOverride: override,
                                            store: LaneStore(lane: lane))
        print(added ? "Linked \(key)." : "\(key) is already linked.")
    }

    static func ticketUnlink(_ args: Args) throws {
        try args.requireNoExtras(after: 2)
        let context = try CLIContext.make(args)
        let lane = try LaneSelector.resolve(from: args, at: 0, in: context)
        let key = try args.positional(1, "KEY")
        let removed = try TicketProvider.unlink(key: key, store: LaneStore(lane: lane))
        print(removed ? "Unlinked \(key)." : "\(key) was not linked.")
    }

    // MARK: - Scripts

    static func scriptList(_ args: Args) throws {
        try args.requireNoExtras(after: 1)
        let context = try CLIContext.make(args)
        // Actions are root-level config, identical for every lane, so the lane is
        // optional here. When one *is* given it still has to exist: accepting a
        // typo and printing a list anyway reads as confirmation that the lane is
        // fine, and `script run` would then reject the same name.
        try validateOptionalTarget(args, context: context)
        let dir = scriptDir(args, context: context)
        let dtos = ScriptItems.effectiveScripts(in: dir, root: context.root).map(CLIOutput.script)
        if args.flag("json") {
            try CLIOutput.emitJSON(dtos)
        } else if dtos.isEmpty {
            print("No actions configured in \(dir.path).")
        } else {
            let width = dtos.map(\.name.count).max() ?? 0
            for dto in dtos { print("\(CLIOutput.pad(dto.name, to: width))  \(dto.file)") }
        }
    }

    /// Run one configured action. Unlike the panel — which runs scripts silently
    /// and only surfaces stderr in a toast — the CLI inherits stdio so output
    /// streams live, and it exits with the script's own status.
    static func scriptRun(_ args: Args) throws {
        try args.requireNoExtras(after: 2)
        let context = try CLIContext.make(args)
        let (lane, repo) = try resolveTarget(args, context: context)
        let name = try args.positional(1, "name")

        let dir = scriptDir(args, context: context)
        let matches = ScriptItems.matching(name, in: dir, root: context.root)
        guard let script = matches.first else {
            throw CLIError.runtime(
                "No action named “\(name)”. Run `lanes script list \(quoted(lane.name))"
                + (repo == nil ? "" : " --repo …") + "` to see them.")
        }
        guard matches.count == 1 else {
            throw CLIError.usage("“\(name)” matches \(matches.count) actions; use the filename instead.")
        }

        // Same environment the panel builds, via the shared ScriptItems helpers.
        let ticket = TicketProvider.env(store: LaneStore(lane: lane),
                                        baseURL: context.services.ticketBaseURL)
        let cwd = repo ?? lane.url
        let env = repo.map { ScriptItems.repoEnv(for: lane, ticket: ticket, repoURL: $0) }
            ?? ScriptItems.laneEnv(for: lane, ticket: ticket)

        let status = try CLIProcess.runInheritingIO(script.exec.path, cwd: cwd, env: env)
        guard status == 0 else { throw ExitStatus(status: status) }
    }

    // MARK: - Helpers

    /// The script directory a script command refers to: the per-repo one when
    /// `--repo` is present, else the lane-level one.
    private static func scriptDir(_ args: Args, context: CLIContext) -> URL {
        args.option("repo") == nil
            ? LaneFS.scriptDir(in: context.root)
            : LaneFS.repoScriptDir(in: context.root)
    }

    /// The lane, and the repository when `--repo` is given, that a script command
    /// targets — both validated before anything runs.
    private static func resolveTarget(_ args: Args, context: CLIContext) throws -> (lane: Lane, repo: URL?) {
        let lane = try LaneSelector.resolve(from: args, at: 0, in: context)
        let repo = try args.option("repo").map { try resolveRepo(named: $0, in: lane, context: context) }
        return (lane, repo)
    }

    /// `script list` takes an optional lane, because actions are root-level
    /// config and the same for every lane. Validate whatever *was* supplied:
    /// listing happily for a misspelled lane reads as confirmation the lane
    /// exists, and `script run` would then reject the very same name.
    private static func validateOptionalTarget(_ args: Args, context: CLIContext) throws {
        guard args.option("repo") != nil || !args.positionals.isEmpty else { return }
        _ = try resolveTarget(args, context: context)
    }

    /// Match `name` against the lane's discovered repositories, using the same
    /// discovery the panel's repository list is built from.
    private static func resolveRepo(named name: String, in lane: Lane, context: CLIContext) throws -> URL {
        let repos = context.git.discoverRepos(in: lane.url)
        guard let match = repos.first(where: {
            $0.lastPathComponent.compare(name, options: .caseInsensitive) == .orderedSame
        }) else {
            let available = repos.map { "  \($0.lastPathComponent)" }.joined(separator: "\n")
            throw CLIError.runtime(
                "No repository named “\(name)” in \(lane.name)."
                + (repos.isEmpty ? "" : "\nAvailable:\n\(available)"))
        }
        return match
    }

    /// Shell-quote a lane name for the hint text, since most contain spaces.
    private static func quoted(_ name: String) -> String {
        name.contains(" ") ? "\"\(name)\"" : name
    }
}
