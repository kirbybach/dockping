#!/bin/bash
# Default tests use only synthetic inputs. --native exercises an isolated local
# AppKit window in a logged-in GUI session. No live conversations are read.
set -euo pipefail
cd "$(dirname "$0")"
# Keep app startup, login items, account requests and the real menu out of the harness.
sources=(Sources/Chat{Activity,Attention,Prompts,Sidebar,Usage}.swift
         Sources/{PingMark,Updates,RequestShortcut,PanelGeometry,LiveDockRow,PreferencesModel}.swift)
options=(-swift-version 5 -target "$(uname -m)-apple-macos14.0")
case "${1:-}" in
    '') ;;
    --native)
        sources+=(Sources/{ChatSummary,PanelSurface,PanelElements,GlassStyle}.swift
                  Sources/{PanelController,PanelPreview,Settings,LoginItem,ChatUsageCard}.swift)
        options+=(-D NATIVE_CHECKS)
        ;;
    *) echo "Usage: ./test.sh [--native]" >&2; exit 2 ;;
esac

umask 077
scratch="$(mktemp -d "${TMPDIR:-/tmp}/DockPing-tests.XXXXXXXX")"
trap 'rm -rf "$scratch"' EXIT
xcrun swiftc "${options[@]}" -module-cache-path "$scratch/Modules" \
    "${sources[@]}" Tests/*.swift -o "$scratch/Tests"
TMPDIR="$scratch" "$scratch/Tests"
