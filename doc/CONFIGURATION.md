# Configuring Lanes

Everything Lanes stores or reads for a root lives under a single hidden `.lanes/` folder inside that root.
App-wide preferences, including the browser choice, live in macOS UserDefaults and are managed in Settings.
Drop files in the right place and they take effect immediately, with no restart needed.

```
<root>/
├── my-feature/              ← a lane (any visible folder)
│   └── .lane/lane.json      ← per-lane metadata (id, timestamps, description)
├── another-lane/
└── .lanes/                  ← all Lanes-managed state for this root (hidden)
    ├── archive/             ← archived lanes move here
    │   └── old-lane/
    ├── catalog/             ← subscribed catalogs (shared config git repos)
    │   └── github.com_my-org_lanes-catalog/
    │       ├── catalog.json ← { url, ref, pin, … }
    │       └── checkout/    ← the git clone (a rebuildable cache)
    ├── repos.json           ← known-repos list for the "Clone repo…" action
    └── config/              ← user configuration (everything below is optional)
        ├── template/        ← seeds the contents of every new lane
        ├── template.catalog ← OR point the template at a catalog (pointer wins)
        ├── script/          ← custom actions (named <order>---<icon>---<name>.<ext>)
        │   ├── 10---bolt.fill---deploy.sh         … a local lane-level action
        │   ├── 20---arrow.up---shared deploy.catalog … a catalog action (pointer)
        │   └── repository/                        … per-repository actions
        │       └── 10---arrow.clockwise---fetch.sh
        ├── clone-repo       ← OPTIONAL custom handler for "Clone repo…"
        └── hook/            ← lifecycle hooks (fixed names, run in order)
            ├── extract-ticket          … 1. link a ticket from the folder name
            └── update-lane-description … 2. set the description
```

A lane is just a folder.
Its identity, name, and archived state come from where the folder lives; the only persisted metadata is `.lane/lane.json` (a UUID, timestamps, and the optional description).
Archived lanes live under `.lanes/archive/`.

---

## Browser preference

Choose **Settings → General → Browser → Open web links in → Google Chrome** to open work links in Chrome.
The picker also offers Safari, Firefox, and the system default browser; **Choose another browser...** selects another installed app.
The preference is app-wide, stored alongside the other settings in macOS UserDefaults, and is read each time an action runs, so no restart or refresh is needed.
No config file is required.
It does not change your macOS default browser.

Lanes exports the trimmed value as **`LANES_BROWSER`** to lane and repository action scripts.
The default catalog's **Open GitHub Actions**, **Open repo in browser**, and **Open PR** actions honor it for HTTP/HTTPS links; apply the catalog update in **Settings → Catalogs** to get the updated scripts.
Built-in ticket actions also honor it.
Open PR and ticket actions retain their existing Chrome tab-focus behavior when `Google Chrome` is selected.
An unavailable named browser reports an error instead of silently opening a work link in another browser.

Choosing **Action defaults** preserves existing behavior: GitHub Actions and repository pages use the system default browser, while Open PR and ticket actions use Chrome.
Custom scripts must use `LANES_BROWSER` explicitly, as in the example below; commands that hardcode their own browser are not intercepted.
Folder-opening and application-specific actions are unaffected.

---

## New-lane templates

Anything you put in `.lanes/config/template/` is copied into a lane the first time it becomes a lane — both when you create one with `⌘N` and when Lanes adopts a folder you created outside the app (on the next scan).
Existing files are never overwritten.

Use it for files every lane should start with, e.g. a lane-wide `CLAUDE.md`.

```
.lanes/config/template/
├── CLAUDE.md
└── scratch/
    └── …
```

---

## Custom actions (scripts)

Make a file executable and drop it under `.lanes/config/script/` to add a custom action to the launcher.

- **`.lanes/config/script/*`** — lane-level actions, shown in a **Scripts** section inside every lane.
  Run with the **lane folder** as the working directory.
- **`.lanes/config/script/repository/*`** — per-repository actions, shown inside each discovered repo (these are the *only* per-repo actions — Open PR, Open Terminal here, and the editor/CI launchers all ship in the [default catalog](https://github.com/xa17d/lanes-catalog-default)).
  Run once per repo with that **repository's folder** as the working directory.

Alongside your own scripts you can drop a **`.catalog` pointer** here that references a script in a [catalog](#catalogs) — see below.

### Rules

- Only files with the **executable bit** are shown (`chmod +x <file>`).
  The file is executed directly, so its **shebang** picks the interpreter (bash, Python, Node, …).
  Dotfiles and `README*` are ignored.
- The filename follows a three-field format separated by `---`, and the extension is always required:

  ```
  <order>---<icon>---<name>.<ext>
  ```

  - **`order`** — sort key (e.g. `10`); stripped from the display.
  - **`icon`** — an [SF Symbol](https://developer.apple.com/sf-symbols/) name (e.g. `bolt.fill`); an invalid name falls back to the scroll glyph.
  - **`name`** — shown **verbatim** (dashes/spaces kept).

  So `10---bolt.fill---deploy to prod.sh` shows as **deploy to prod** with the `bolt.fill` icon.
  A file not matching the format shows its whole base name with the scroll icon.

  > `icon` comes before `name`, and the extension is mandatory, so a dotted SF Symbol name like `bolt.fill` can never be confused with the file extension.
- Scripts run **silently**: on success the panel closes; a **non-zero exit** surfaces the script's stderr as an error toast.

### Environment

Scripts inherit your environment (so `PATH` etc. are intact) plus:

| Variable      | In lane scripts | In `repository/` scripts |
| ------------- | --------------- | ------------------------ |
| `LANE_DIR`    | ✅ lane folder path | ✅ |
| `LANE_NAME`   | ✅ folder name      | ✅ |
| `LANE_ID`     | ✅ lane UUID        | ✅ |
| `LANES_BROWSER` | ✅ configured browser app name, `default`, or empty | ✅ |
| `TICKET_KEY`  | ✅ primary linked ticket key (e.g. `PROJ-123`) | ✅ |
| `TICKET_URL`  | ✅ that ticket's URL | ✅ |
| `TICKET_KEYS` | ✅ all linked ticket keys, newline-separated | ✅ |
| `TICKET_URLS` | ✅ all linked ticket URLs, newline-separated | ✅ |
| `REPO_DIR`    | —               | ✅ repository folder path |
| `REPO_NAME`   | —               | ✅ repository folder name  |

`TICKET_KEY`/`TICKET_URL` describe the lane's **first** linked ticket and are **unset** when the lane has none (guard with `${TICKET_KEY:-}`).
`TICKET_URL` is empty if the ticket has no explicit URL and no base URL is configured in Settings.
`TICKET_KEYS`/`TICKET_URLS` list **every** linked ticket (primary first), one per line and index-aligned so line N of each matches; they're likewise unset when the lane has no ticket.
Iterate them with `while IFS= read -r key; do …; done <<< "$TICKET_KEYS"`.

### Example

`.lanes/config/script/10---link---open ticket.sh` (shows as **open ticket** with the `link` icon):

```sh
#!/usr/bin/env bash
set -euo pipefail
url="${TICKET_URL:?No ticket linked to this lane}"
if [[ ( "$url" == http://* || "$url" == https://* ) && -n "${LANES_BROWSER:-}" && "$LANES_BROWSER" != default ]]; then
  open -a "$LANES_BROWSER" "$url"
else
  open "$url"
fi
```

`.lanes/config/script/repository/10---arrow.triangle.2.circlepath---fetch.sh` (shows as **fetch** inside each repo):

```sh
#!/usr/bin/env bash
set -euo pipefail
git -C "$REPO_DIR" fetch --all --prune
```

```sh
chmod +x ".lanes/config/script/10---link---open ticket.sh"
chmod +x ".lanes/config/script/repository/10---arrow.triangle.2.circlepath---fetch.sh"
```

---

## Cloning repos

Inside a lane, **Manage lane… → Clone repo…** lets you search a repo you've cloned before and clone it into the current lane - handy when a fresh lane needs the same repos as your other work.

**The search field doubles as a URL field.** Type to filter the repos you already know; if the query matches nothing but looks like a clone URL or path (`git@…`, `https://…`, `/local/path`), pressing Return clones it. There's no separate "add to list" step - the list fills itself from what you actually clone.

**Return clones and returns to the lane; ⇧Return clones without leaving.** Clones run in the background, so ⇧Return lets you queue several repos back-to-back from the clone menu (each one confirmed with a brief toast) instead of reopening the menu for each.

**The list fills itself.** Every repo Lanes discovers in any lane under this root is recorded (by its `origin` URL) in `.lanes/repos.json`, so once you've cloned a repo through Lanes it's a one-tap entry for every future lane.
The ssh and https forms of the same repo collapse into one entry.
Because the list is indexed like everything else, typing a repo name from the lane's top level jumps straight to it (`Manage lane… › Clone repo… › my-service`).

Cloning (whether from the list or a pasted URL) drops the repo into `<lane>/<repo-name>`; an existing folder of that name is an error (Lanes never overwrites).
Clones run **in the background**: you're returned to the lane immediately and the new repo shows a spinner until it's ready, so you can kick off several at once without waiting.

### Custom clone handler (optional)

By default Lanes runs a plain `git clone`.
To control clone flags (shallow, submodules, LFS) or run post-clone setup, drop an executable **`.lanes/config/clone-repo`** (or select a catalog-provided handler from **Settings → Catalogs → Hooks**, which writes a `clone-repo.catalog` pointer that wins over the local file).
Lanes runs it with the **lane folder** as the working directory and these variables exported:

| Variable | Value |
| --- | --- |
| `REPO_URL` | the clone URL (ssh or https, exactly as stored) |
| `REPO_NAME` | the repo slug / destination folder name |
| `LANE_DIR` / `LANE_NAME` / `LANE_ID` | the lane |

A nonzero exit aborts the clone and surfaces stderr as an error toast, so fail loudly.
A ready-made example (submodules + optional post-clone hook) lives at [`doc/examples/clone-repo`](examples/clone-repo):

```sh
cp doc/examples/clone-repo .lanes/config/clone-repo
chmod +x .lanes/config/clone-repo
```

---

## Lane descriptions and directives

Each lane can carry a one-line description, stored in `lane.json`.
In the lane list it's shown **large**, with the folder name smaller beneath it; the search field matches the description as well as the folder name.
Set or edit it from inside a lane (**Manage lane… → Set description…**) or generate it from the `update-lane-description` hook (see below).

A description may embed `{{name:args}}` **directives**.
The first of each kind wins, and every directive is stripped from the displayed (and searched) text.

### `{{badge:color:text}}` — status badge

Renders as a colored pill on the lane row and in the in-lane header.

```
{{badge:green:Ready to ship}} Implements the new auth flow
```

shows a green **Ready to ship** badge with *Implements the new auth flow* as the description.

- **Colors:** `gray`, `blue`, `green`, `yellow`, `orange`, `red`, `purple`, `pink`.
  An unrecognized color falls back to gray.
- Empty text (`{{badge:green:}}` or `{{badge:green}}`) renders as a bare dot.

### `{{refresh:duration}}` — auto-refresh

Marks how often the `update-lane-description` hook should re-run.
When a lane (in the list or open) is shown and that long has passed since the last run, Lanes re-runs the hook in the background and updates the description.
`duration` is `30s` / `30m` / `2h` / `1d` (bare number = seconds).
No-op without the hook; see [Hooks](#hooks).

---

## Hooks

Executable scripts in `.lanes/config/hook/` run at specific moments.
`extract-ticket` and `update-lane-description` fire **when a lane is created** and **whenever you press ⌘R** (at the lane list this refreshes every listed lane; inside a lane, just the open one — folders adopted from outside the app catch up on the next ⌘R).
`update-lane-description` also re-runs on its own when its description sets a [`{{refresh:…}}`](#refreshduration--auto-refresh) interval.
`cleanup` instead fires **just before a lane is archived or deleted**.
Each runs with the **lane folder** as the working directory and the `LANE_DIR` / `LANE_NAME` / `LANE_ID` variables exported.

The create/refresh hooks run in a **fixed order**, so a later hook can build on an earlier one:

1. **`extract-ticket`** — links a ticket to the lane.
2. **`update-lane-description`** — sets the description, and additionally gets `TICKET_KEY` / `TICKET_URL` for the lane's primary ticket (so the description can mention the ticket the first hook just linked).

A hook that's missing, not executable, or prints nothing (after trimming) is a no-op and leaves the existing state untouched.

### `extract-ticket`

Its **stdout** (trimmed) is treated as a ticket key and linked to the lane — the same as typing it into **Link ticket…**.
Linking is idempotent by key, so running on every ⌘R never creates duplicates, and manually linked tickets are left alone.
The linked ticket shows in the lane's **Tickets** section and is exported to scripts as `$TICKET_KEY` / `$TICKET_URL`.

This example links a leading issue key derived from the folder name — 2+ uppercase letters, a dash, then digits (e.g. `ABC-1234-add-login` → `ABC-1234`):

```sh
#!/usr/bin/env bash
set -euo pipefail
if [[ "$LANE_NAME" =~ ^[A-Z]{2,}-[0-9]+ ]]; then
  printf '%s' "$BASH_REMATCH"
fi
```

```sh
chmod +x .lanes/config/hook/extract-ticket
```

### `update-lane-description`

Its **stdout** becomes the lane's description, so it can include any [directive](#lane-descriptions-and-directives) — a `{{badge:…}}` pill and/or a `{{refresh:…}}` interval to keep itself up to date.
It also receives `$TICKET_KEY` / `$TICKET_URL` for the ticket `extract-ticket` linked.

`.lanes/config/hook/update-lane-description`:

```sh
#!/usr/bin/env bash
set -euo pipefail
cd "$LANE_DIR"
branch=$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo "no-git")
if git diff --quiet 2>/dev/null; then
  echo "{{refresh:10m}} {{badge:green:clean}} on $branch"
else
  echo "{{refresh:10m}} {{badge:orange:uncommitted changes}} on $branch"
fi
```

```sh
chmod +x .lanes/config/hook/update-lane-description
```

### `cleanup`

Runs **just before a lane is archived or deleted** — while the lane folder still exists — so it can tear down the windows the lane opened. Closing the lane's **Fork** window first also stops Fork throwing a pop-up per `.git` file as the clone is removed.

It receives `LANE_DIR` / `LANE_NAME` / `LANE_ID` and, when a ticket is linked, `TICKET_KEY` / `TICKET_URL`. Its output is ignored, and any failure (or a missing/non-executable hook) is a no-op — the archive/delete always proceeds. It runs synchronously, so keep it quick and time-box any AppleScript call so a wedged app can't stall the action.

The easiest way to get one is the **default catalog**: enable its **"Close lane windows"** cleanup hook from **Settings → Catalogs → [Hooks](#catalogs)**.
It closes, best-effort:

- **iTerm2 + Claude** — the sessions this lane opened (Lanes tags them with a `user.lane` variable; Claude runs inside them). *Automation permission.*
- **Ghostty + Claude** — the tabs whose terminal is at (or under) the lane dir; Ghostty reports each surface's working directory, so no tagging is needed and only the lane's own tab is closed. *Automation permission.*
- **Chrome tabs** — tabs whose URL contains the lane's `TICKET_KEY`. *Automation permission.*
- **Fork / VS Code** — windows whose title contains the lane or repo folder name. *Needs **Accessibility** permission: System Settings → Privacy & Security → Accessibility → enable Lanes.* Without it, these two are simply skipped; iTerm/Chrome still work.

To roll your own instead, a minimal local example (just the iTerm2 block) lives at [`doc/examples/cleanup`](examples/cleanup):

```sh
cp doc/examples/cleanup .lanes/config/hook/cleanup
chmod +x .lanes/config/hook/cleanup
```

---

## Catalogs

A **catalog** is a git repository of shared config — scripts, hooks, and a template — that you subscribe to so a team can share actions and roll out updates.
Manage catalogs in **Settings**: add a git URL, and Lanes clones it under `.lanes/catalog/<id>/checkout/`.

The split is deliberate:

- the **catalog** (the git repo) holds the shared **content**;
- your **local config** holds thin **`.catalog` pointer** files that select, order, and style which catalog items you actually use.

A catalog repo **must** carry a `lanes-catalog.json` at its root declaring a human-facing name; a repo without one is rejected when you try to add it.
That name is what Settings shows for the catalog (instead of the on-disk folder id).

### Catalog layout

Every catalog **item is a folder** containing its payload (an executable for a script/hook, the files to seed for a template) plus a `lanes-item.json` companion.
Hooks add one more level — `<role>/<variant>/` — so a catalog can offer several implementations of the same hook.

```
lanes-catalog.json                       { "name": "My team's actions" }
script/
  deploy/
    deploy.sh                            ← the executable payload
    lanes-item.json                      ← the companion
script/repository/
  open-pr/
    open-pr.sh
    lanes-item.json
hook/
  update-lane-description/
    git-status/        { describe.sh, lanes-item.json }
    jira-summary/      { describe.sh, lanes-item.json }   ← a second variant
  extract-ticket/
    leading-key/       { extract.sh, lanes-item.json }
  cleanup/
    close-windows/     { cleanup.sh, lanes-item.json }
template/
  default/
    CLAUDE.md                            ← everything except the companion is seeded
    lanes-item.json
```

The payload is *everything in the item folder except `lanes-item.json`*: for a script/hook that's the one executable inside; for a template it's the files copied into a new lane.
(`script/repository` is reserved, so a lane-script item can't be named `repository`.)

The companion `lanes-item.json` gives the item a default name/icon and a description shown in the editor — all fields optional (the folder name and a scroll icon are the fallbacks):

```json
{
  "name": "Open PR",
  "icon": "arrow.triangle.pull",
  "description": "Focus or open this branch's pull request in Chrome."
}
```

### Pointing local config at a catalog item

A `.catalog` file is JSON that locates a catalog **item folder**; its **own filename** supplies the display order/icon/name (exactly like a local script), seeded from the companion when you add it via the editor:

`.lanes/config/script/20---arrow.triangle.pull---Open PR.catalog`

```json
{ "catalog": "github.com_my-org_lanes-catalog", "item": "script/open-pr" }
```

- `catalog` — the catalog id (the `.lanes/catalog/<id>/` folder name).
- `item` — the item folder's path **inside the catalog repo**.

The same mechanism works for singletons:

- **Hooks** — `hook/extract-ticket.catalog` / `hook/update-lane-description.catalog` / `hook/cleanup.catalog` (with `"item": "hook/<role>/<variant>"`).
- **Template** — `config/template.catalog` (with `"item": "template/<variant>"`).

For these singletons the **pointer wins** when both a pointer and a local file exist — delete the pointer to fall back to your local version.
For scripts, local files and pointers simply coexist.

> Removing a catalog in Settings also deletes every `.catalog` pointer that referenced it, so its actions disappear cleanly.
> And a stray pointer whose catalog or item can't be found just shows nothing (for a script) or falls back to local (for a hook/template) — so a missing catalog never breaks the launcher.

### Updating

Lanes **fetches** catalogs in the background (a stale one about once a day) and when you press **Sync Now**, but it never changes what runs on its own.
When a fetch finds new commits, a dot appears on the menu-bar icon and the catalog shows **Update available** in Settings; click **Apply** to advance to the new version.
Each catalog records the **ref** it tracks (a branch, tag, or commit — blank means the default branch) and the exact commit it's pinned to.

> ⚠️ **A catalog runs shared code on your machine.**
> Its scripts, hooks, and template execute with your environment, and applying an update runs newly-fetched code.
> Only subscribe to catalogs from people you trust — Lanes shows this warning once, before your first catalog is added.
