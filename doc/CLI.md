# The `lanes` command line

Lanes ships a command-line interface alongside the menu-bar app.
It exists so lanes can be driven by scripts and coding agents: list what you have, judge which lanes are finished, re-run the hooks that keep descriptions current, trigger a lane's actions, and archive the ones that are done.

The CLI and the ⌥Space panel are two front ends over the same code.
Creating a lane seeds the template and runs the lifecycle hooks exactly as the panel does; archiving and deleting run the `cleanup` hook first, so a lane torn down from the terminal closes its windows the same way.

## Installing

`./install.sh` symlinks `~/.local/bin/lanes` at the installed app.

```sh
lanes --version
```

The app binary *is* the CLI — it inspects its own arguments and, when they name a command, runs it and exits without starting the menu-bar app.
There is no separate binary to install or keep in sync.
If `~/.local/bin` is not on your `PATH`, either add it or call the binary directly:

```sh
~/Applications/Lanes.app/Contents/MacOS/Lanes list
```

## Choosing a root

Every command works against one root folder, resolved in this order:

1. `--root <path>`
2. the `LANES_ROOT` environment variable
3. the root configured in the app (Settings → ⌘,)

So with Lanes already set up, no configuration is needed — `lanes list` just works.
The CLI only ever *reads* your preferences; it never writes the root back and never subscribes you to a catalog.

```sh
lanes root                       # print the resolved root
lanes list --root /tmp/scratch   # work against a different one
```

## Naming a lane

Commands that take a `<lane>` accept its folder name, its id, or its path, tried in that order.
Names are matched case-insensitively, and most contain spaces, so quote them.

```sh
lanes show "RMF-1437 review"
lanes show AFC6758C-59A9-44D0-8118-5A74D51F81AA
lanes show ~/lanes/RMF-1437\ review
```

Archived lanes are a separate set, mirroring the panel's either/or archived view.
Pass `--archived` to look there instead.

Lane names must be a single path component: no `/`, not `.` or `..`, and not starting with `.`.
Those are rejected rather than silently creating a directory that never shows up as a lane.

## Values that start with `--`

A description or a lane name may legitimately begin with `--`, which would otherwise be read as an option.
Use a bare `--` to end option parsing; everything after it is a positional value.

```sh
lanes describe "PROJ-123 review" -- "--> blocked on review"
lanes rename --root ~/lanes -- "--old name" "new name"
```

As with any POSIX tool, options must come *before* the `--`, so `--root` goes first.

## Commands

### Lanes

```
lanes list [--archived] [--repos] [--json]
lanes show <lane> [--repos] [--json]
lanes create <name> [--json]
lanes rename <lane> <new-name>
lanes describe <lane> <text>
lanes archive <lane>
lanes unarchive <lane>
lanes delete <lane> --yes
lanes refresh [<lane>]
```

`create` mints the folder, seeds the template into it, and runs the lifecycle hooks — the same sequence as "New lane…" in the panel.

`describe` sets the raw description, so the `{{badge:color:text}}` and `{{refresh:duration}}` directives work here too.
See [CONFIGURATION.md](CONFIGURATION.md#lane-descriptions-and-directives) for the syntax.

`refresh` is ⌘R for the terminal: it re-runs `extract-ticket` and then `update-lane-description`.
With no lane it refreshes every lane in the root, printing each as it finishes — those hooks usually call a ticket tracker, so a whole root takes a while.

`delete` requires `--yes`.
The panel makes you pick "Delete permanently" from a confirmation level, and the CLI will not infer that for you.

`--repos` adds each lane's discovered repositories with their current branch and origin.
It costs a `git` invocation per repo, so it is opt-in rather than always on.

### Tickets

```
lanes ticket list <lane> [--json]
lanes ticket link <lane> <KEY> [--url <url>]
lanes ticket unlink <lane> <KEY>
```

`link` is idempotent — linking a key that is already linked changes nothing.
Ticket URLs come from the base URL configured in Settings unless `--url` overrides one.

### Scripts

```
lanes script list [<lane>] [--repo <name>]
lanes script run <lane> <name> [--repo <name>]
```

These are the custom actions under `<root>/.lanes/config/script/`, including the ones a catalog contributes through `.catalog` pointers.
`--repo` selects the per-repository actions in `script/repository/` and runs them in that repo's folder.

An action is named by its display title or by its filename, so both of these run the same script:

```sh
lanes script run "RMF-1437 review" Claude
lanes script run "RMF-1437 review" "20---sparkles---Claude.sh"
```

Scripts get the same environment as in the panel: `LANE_DIR`, `LANE_NAME`, `LANE_ID`, the lane's `TICKET_KEY`/`TICKET_URL` (plus `TICKET_KEYS`/`TICKET_URLS`), and `REPO_DIR`/`REPO_NAME` for repo actions.

Unlike the panel, which runs scripts silently and only shows stderr in a toast, the CLI attaches your terminal to the script.
Output streams as it happens, and `lanes` exits with the script's own status.

## Output

Human-readable by default; `--json` where a command has structured output.
JSON uses the same encoder the app writes `lane.json` with, so dates are ISO8601 and keys are sorted.

```sh
lanes list --json | jq -r '.[] | select(.badge.text == "In Code Review") | .name'
lanes list --repos --json | jq -r '.[] | .repos[]? | "\(.name) \(.branch)"'
```

A lane object:

```json
{
  "archived": false,
  "badge": { "color": "blue", "text": "Ready for Feature Branch Testing" },
  "createdAt": "2026-08-25T06:28:33Z",
  "description": "RMF-1437 ios_workflow: support App Store Connect API keys for App Store uploads",
  "id": "AFC6758C-59A9-44D0-8118-5A74D51F81AA",
  "lastOpenedAt": "2026-08-25T09:19:54Z",
  "name": "RMF-1437 review",
  "path": "/Users/you/lanes/RMF-1437 review",
  "repos": [
    { "branch": "feature/RMF-1437", "name": "rmf-ci-workflows", "path": "…", "remote": "git@github.com:…" }
  ],
  "summary": "{{refresh:10m}} {{badge:blue:Ready for Feature Branch Testing}} RMF-1437 ios_workflow: …",
  "tickets": [{ "key": "RMF-1437", "url": "https://example.atlassian.net/browse/RMF-1437" }]
}
```

`summary` is the raw description with its directives intact — what `lanes describe` round-trips.
`description` and `badge` are what those directives parse to.
`repos` is present only under `--repos`.

## Exit codes

| Code | Meaning |
| --- | --- |
| 0 | Success. |
| 1 | The command ran but failed — no such lane, no such action, no root configured. |
| 2 | Bad arguments: unknown command or option, a missing argument, `delete` without `--yes`. |
| other | `script run` exits with the script's own status. |

Errors go to stderr prefixed with `lanes:`; command output goes to stdout, so a failure never pollutes a pipeline.

## Two things worth knowing

**Automation permissions differ from the panel's.**
The catalog's Ghostty, Chrome, and editor scripts drive other apps through Apple Events.
Launched from the panel they are children of Lanes, so they inherit *its* Automation grant.
Run through `lanes script run` they are children of your terminal instead, so macOS checks the terminal's grant — and the first run may prompt separately, or fail with a `-1743` "not authorized" error until you allow it under System Settings → Privacy & Security → Automation.

**A panel that is already open will not notice a CLI change.**
The app re-scans the root each time the panel is shown, so a lane created, renamed, or archived from the terminal appears the next time you press ⌥Space.
A panel left on screen keeps showing the list it loaded.

## Example: finding lanes that are finished

The CLI gives you the lane side; `gh` and your tracker give you the rest.

```sh
lanes list --repos --json | jq -r '
  .[] | select(.tickets | length > 0) |
  "\(.name)\t\(.tickets[0].key)\t\(.badge.text // "-")"'
```

Feed the ticket keys to your tracker and the branches to `gh pr list --head <branch> --state all`, then archive what has landed:

```sh
lanes archive "RMF-911 review"
```

Archiving runs the `cleanup` hook first, so the lane's terminal tabs and browser tabs close before the folder moves.
