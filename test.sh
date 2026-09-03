#!/usr/bin/env bash
set -euo pipefail

# Run the logic tests in Tests/.
#
# There is no XCTest target (see CLAUDE.md): the tests are a plain executable
# compiled against the real sources with swiftc, asserting against real fixtures
# in a temp directory. That keeps them runnable without Xcode and without any
# project.pbxproj surgery.
#
# Build INTO ./.build, not /tmp: under the command sandbox the linker cannot
# write outside the repo. `-parse-as-library` is deliberately NOT passed — the
# test file is top-level code and is its own entry point.
#
# The UI, AppKit, and SwiftUI layers are excluded; everything compiled here is
# `nonisolated` and Foundation-only, which is what makes this possible.

cd "$(dirname "$0")"
mkdir -p ./.build

swiftc -enable-bare-slash-regex -o ./.build/tests \
  Lanes/Model/*.swift \
  Lanes/Services/*.swift \
  Lanes/Providers/*.swift \
  Lanes/Design/Icons.swift \
  Lanes/App/AppInfo.swift \
  Lanes/CLI/*.swift \
  Tests/*.swift

./.build/tests
