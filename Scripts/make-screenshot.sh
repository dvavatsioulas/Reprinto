#!/bin/zsh
# Renders the history window with made-up prints into Resources/screenshot.png, for the README.
set -euo pipefail
cd "${0:A:h}/.."
OUT=${TMPDIR:-/tmp}/reprinto-screenshot-tool
swiftc -swift-version 6 -parse-as-library -o $OUT Scripts/make-screenshot.swift \
  Sources/Reprinto/{AppState,Archive,ControlFile,Helper,HistoryView,Reprint,Updater}.swift
$OUT Resources/screenshot.png -AppleLocale en_GB -AppleLanguages "(en)" # same text for everyone
