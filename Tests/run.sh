#!/bin/zsh
# Builds the app's model code with Tests/main.swift and runs it against a fake spool.
set -euo pipefail
cd "${0:A:h}/.."
OUT=${TMPDIR:-/tmp}/reprinto-tests
mkdir -p $OUT
swiftc -swift-version 6 -o $OUT/helper Sources/ReprintoHelper/main.swift
swiftc -swift-version 6 -o $OUT/tests Tests/main.swift Sources/Reprinto/{ControlFile,Archive,Helper,Reprint}.swift
$OUT/tests $OUT/helper $OUT/sandbox
