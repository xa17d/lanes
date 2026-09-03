//
//  CLIOutput.swift
//  Lanes
//
//  The CLI's two renderings of the same data: machine-readable JSON (`--json`)
//  and a compact human listing. The DTOs are built from the model types, so the
//  JSON is a projection of what the app itself stores rather than a second
//  source of truth.
//

import Foundation

// MARK: - DTOs

nonisolated struct LaneDTO: Encodable {
    let id: UUID
    let name: String
    let path: String
    let archived: Bool
    let createdAt: Date
    let lastOpenedAt: Date?
    /// The raw description, directives included — what `lanes describe` round-trips.
    let summary: String?
    /// The description with every `{{…}}` directive stripped.
    let description: String?
    let badge: BadgeDTO?
    let tickets: [TicketDTO]
    /// Only populated under `--repos`, which shells out to git per repo.
    let repos: [RepoDTO]?

    struct BadgeDTO: Encodable {
        let color: String
        let text: String
    }

    struct TicketDTO: Encodable {
        let key: String
        let url: String?
    }

    struct RepoDTO: Encodable {
        let name: String
        let path: String
        let branch: String?
        let remote: String?
    }
}

nonisolated struct ScriptDTO: Encodable {
    let name: String
    let file: String
    let exec: String
}

// MARK: - Building

nonisolated enum CLIOutput {
    /// Project a `Lane` into its DTO. `repos` is nil unless the caller asked for
    /// them; discovering and inspecting them costs a `git` invocation per repo.
    static func lane(_ lane: Lane, context: CLIContext, includeRepos: Bool) -> LaneDTO {
        let markup = DescriptionMarkup.parse(from: lane.summary)
        let store = LaneStore(lane: lane)
        // Via the injected closure, not the static, so output and script env
        // resolve ticket URLs through the same configured source.
        let baseURL = context.services.ticketBaseURL()

        let tickets = TicketProvider.links(store: store).map { link in
            LaneDTO.TicketDTO(
                key: link.key,
                url: (link.urlOverride ?? baseURL?.appendingPathComponent(link.key))?.absoluteString)
        }

        var repos: [LaneDTO.RepoDTO]?
        if includeRepos {
            let git = context.git
            repos = git.discoverRepos(in: lane.url).map { url in
                LaneDTO.RepoDTO(name: url.lastPathComponent, path: url.path,
                                branch: git.branch(of: url), remote: git.remoteURL(of: url))
            }
        }

        return LaneDTO(
            id: lane.id,
            name: lane.name,
            path: lane.url.path,
            archived: lane.isArchived,
            createdAt: lane.createdAt,
            lastOpenedAt: lane.lastOpenedAt,
            summary: lane.summary,
            description: markup.body.isEmpty ? nil : markup.body,
            badge: markup.badge.map { .init(color: $0.color.rawValue, text: $0.text) },
            tickets: tickets,
            repos: repos)
    }

    static func script(_ script: EffectiveScript) -> ScriptDTO {
        ScriptDTO(name: ScriptItems.title(for: script.display),
                  file: script.display.lastPathComponent,
                  exec: script.exec.path)
    }

    // MARK: - Emitting

    /// Encode with the same encoder the app writes `lane.json` with, so dates are
    /// ISO8601 and keys are ordered identically on disk and on stdout.
    static func emitJSON(_ value: some Encodable) throws {
        let data = try JSONFile.encoder.encode(value)
        FileHandle.standardOutput.write(data)
        FileHandle.standardOutput.write(Data("\n".utf8))
    }

    // MARK: - Human rendering

    /// Left-align `text` in a `width`-character column.
    ///
    /// Not `String.padding(toLength:)`: that counts UTF-16 units while callers
    /// size their columns with `.count` (grapheme clusters), so any non-BMP
    /// character — an emoji in a script title — makes the string's UTF-16 length
    /// exceed the column and `padding` silently *truncates* it ("🎉 Party" came
    /// out as "🎉 Part"). Appending spaces can only ever pad.
    static func pad(_ text: String, to width: Int) -> String {
        text + String(repeating: " ", count: max(0, width - text.count))
    }

    /// One lane per two lines: the identity line (name · ticket · badge) and, when
    /// there is one, the description indented beneath it. Mirrors how the panel
    /// stacks the description over the folder name.
    static func printLane(_ dto: LaneDTO) {
        var parts = [dto.name]
        if !dto.tickets.isEmpty { parts.append(dto.tickets.map(\.key).joined(separator: ", ")) }
        if let badge = dto.badge, !badge.text.isEmpty { parts.append("[\(badge.text)]") }
        print(parts.joined(separator: "  ·  "))
        if let description = dto.description { print("    \(description)") }
        for repo in dto.repos ?? [] {
            print("    \(repo.name) @ \(repo.branch ?? "?")")
        }
    }

    /// The detail view: aligned `key: value` lines, skipping what isn't set.
    static func printLaneDetail(_ dto: LaneDTO) {
        var rows: [(String, String)] = [
            ("Name", dto.name),
            ("Path", dto.path),
            ("Id", dto.id.uuidString),
            ("Archived", dto.archived ? "yes" : "no"),
        ]
        if let description = dto.description { rows.append(("Description", description)) }
        if let badge = dto.badge { rows.append(("Badge", "\(badge.text) (\(badge.color))")) }
        if let summary = dto.summary { rows.append(("Raw summary", summary)) }
        rows.append(("Created", format(dto.createdAt)))
        rows.append(("Last opened", dto.lastOpenedAt.map(format) ?? "never"))
        for ticket in dto.tickets {
            rows.append(("Ticket", [ticket.key, ticket.url].compactMap { $0 }.joined(separator: "  ")))
        }
        for repo in dto.repos ?? [] {
            rows.append(("Repo", "\(repo.name) @ \(repo.branch ?? "?")"))
        }

        let width = rows.map(\.0.count).max() ?? 0
        for (label, value) in rows { print("\(pad(label, to: width))  \(value)") }
    }

    /// ISO8601, matching how `JSONFile.encoder` writes dates — so the human and
    /// `--json` renderings show the same timestamps. `ISO8601DateFormatter` is
    /// not `Sendable`, so use the value-typed format style instead of a shared
    /// static formatter.
    private static func format(_ date: Date) -> String { date.formatted(.iso8601) }
}
