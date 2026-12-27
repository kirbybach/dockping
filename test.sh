#!/bin/bash
# Default tests use only synthetic inputs. --native exercises an isolated local
# AppKit window in a logged-in GUI session. Only --live-catalog checks real chat metadata.
set -euo pipefail
cd "$(dirname "$0")"
# Keep app startup, login items, account requests and the real menu out of the harness.
sources=(Sources/Chat{Activity,Attention,Catalog,Prompts,Sidebar,Usage}.swift
         Sources/{PingMark,Updates,RequestShortcut,PanelGeometry,LiveDockRow,PreferencesModel}.swift)
options=(-swift-version 5 -target "$(uname -m)-apple-macos14.0")
case "${1:-}" in
    '') ;;
    --native|--live-catalog)
        sources+=(Sources/{ChatSummary,PanelSurface,PanelElements,GlassStyle}.swift
                  Sources/{PanelController,PanelPreview,Settings,LoginItem,ChatUsageCard}.swift)
        options+=(-D NATIVE_CHECKS)
        ;;
    *) echo "Usage: ./test.sh [--native|--live-catalog]" >&2; exit 2 ;;
esac

umask 077
scratch="$(mktemp -d "${TMPDIR:-/tmp}/DockPing-tests.XXXXXXXX")"
trap 'rm -rf "$scratch"' EXIT
checks=(Tests/*.swift)
if [[ "${1:-}" == --live-catalog ]]; then
    checks=(Tools/CheckLiveCatalog.swift)
fi
xcrun swiftc "${options[@]}" -module-cache-path "$scratch/Modules" \
    "${sources[@]}" "${checks[@]}" -o "$scratch/Tests"
TMPDIR="$scratch" "$scratch/Tests"
