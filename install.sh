#!/usr/bin/env bash
set -euo pipefail

# Build a Release Lanes.app and install it. Defaults to ~/Applications (no admin
# password needed); pass a directory to override, e.g. `./install.sh /Applications`.
# (Lanes is a menu-bar accessory app — copying the .app is the whole "install".)
cd "$(dirname "$0")"

APP="./.build/Build/Products/Release/Lanes.app"
DEST_DIR="${1:-$HOME/Applications}"
DEST="$DEST_DIR/Lanes.app"

# Build (Release, optimized — unlike build-and-run.sh which builds Debug).
xcodebuild -project Lanes.xcodeproj -scheme Lanes -configuration Release \
  -derivedDataPath ./.build build

# Quit a running copy so the overwrite is clean.
osascript -e 'tell application "Lanes" to quit' >/dev/null 2>&1 || true
pkill -x Lanes 2>/dev/null || true
sleep 1

# Install
mkdir -p "$DEST_DIR"
rm -rf "$DEST"
cp -R "$APP" "$DEST"

# Install the `lanes` CLI as a symlink into the bundle. The app binary is also
# the CLI — it dispatches on its arguments (see Lanes/App/main.swift) — so there
# is nothing extra to build or keep in sync, and the link always points at the
# copy that was just installed.
CLI_DIR="$HOME/.local/bin"
mkdir -p "$CLI_DIR"
# -n so an existing symlink is replaced rather than followed (without it, a
# link that already points at a directory would get the new link created inside).
ln -sfn "$DEST/Contents/MacOS/Lanes" "$CLI_DIR/lanes"
echo "Installed CLI at $CLI_DIR/lanes"
case ":$PATH:" in
  *":$CLI_DIR:"*) ;;
  *) echo "  note: $CLI_DIR is not on your PATH — add it to use \`lanes\` directly." ;;
esac

# Launch the installed copy.
open "$DEST"
echo "Installed and launched $DEST"
