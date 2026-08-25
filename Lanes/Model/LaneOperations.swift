//
//  LaneOperations.swift
//  Lanes
//
//  The lane lifecycle operations that are more than a single `LaneFS` call —
//  each one pairs a filesystem mutation with the lifecycle hook that has to run
//  alongside it.
//
//  These exist so the two front ends (the ⌥Space panel via `LaneActions`, and
//  the `lanes` CLI via `Commands`) cannot drift: forgetting the `cleanup` hook
//  before an archive would silently leave the lane's terminal tabs and browser
//  tabs open, and forgetting `apply` after a create would leave a new lane with
//  no ticket link and no description. Ordering is the business rule, so it lives
//  here rather than being repeated at each call site.
//
//  Single-call operations (rename, unarchive, set description) stay direct calls
//  to `LaneFS` — wrapping them here would add indirection without adding a rule.
//

import Foundation

nonisolated enum LaneOperations {
    /// Create a lane and bring it fully to life: `LaneFS.create` mints the folder
    /// and its meta (which also seeds the template), then the lifecycle hooks run
    /// so the new lane arrives with its ticket linked and its description set.
    static func create(name: String, root: URL, hooks: LaneHooks) throws -> Lane {
        let lane = try LaneFS.create(name: name, in: root)
        return hooks.apply(to: lane, root: root)
    }

    /// Archive a lane, running the `cleanup` hook first so a user script can tear
    /// down the lane's windows *while the folder still exists*.
    @discardableResult
    static func archive(_ lane: Lane, root: URL, hooks: LaneHooks) throws -> Lane {
        hooks.cleanup(lane, root: root)
        return try LaneFS.archive(lane, in: root)
    }

    /// Delete a lane permanently, running the `cleanup` hook first (same reason
    /// as `archive`: the hook needs the folder to still be there).
    static func delete(_ lane: Lane, root: URL, hooks: LaneHooks) throws {
        hooks.cleanup(lane, root: root)
        try LaneFS.delete(lane)
    }
}
