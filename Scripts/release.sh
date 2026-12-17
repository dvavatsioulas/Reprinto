#!/bin/zsh
# Publishes Reprinto <version> as the latest GitHub release: sets the version, runs the tests,
# builds and signs, commits, tags, pushes and uploads the zip. Installed copies find it within a day.
# Usage: Scripts/release.sh <version> [notes.md]    (without notes, GitHub lists the commits)
set -euo pipefail
cd "${0:A:h}/.."
die() { echo "release: $*" >&2; exit 1; }

VERSION=${1:-}
NOTES=${2:-}
[[ $VERSION =~ '^[0-9]+(\.[0-9]+){1,2}$' ]] || die "usage: Scripts/release.sh <version like 0.2> [notes.md]"
[[ -z $NOTES || -f $NOTES ]] || die "no notes file $NOTES"
[[ $(git branch --show-current) == main ]] || die "switch to main first"
[[ -z $(git status --porcelain) ]] || die "commit or stash your changes first"
git fetch -q origin --tags
[[ $(git rev-parse HEAD) == $(git rev-parse origin/main) ]] || die "main and origin/main differ"
git rev-parse -q --verify "refs/tags/v$VERSION" >/dev/null && die "v$VERSION already exists"
CURRENT=$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)
[[ $(printf '%s\n' $CURRENT $VERSION | sort -V | tail -n 1) == $VERSION ]] || die "$VERSION is older than $CURRENT"
[[ -f ~/.reprinto-signing/signing.keychain-db ]] ||
  die "no signing key in ~/.reprinto-signing: restore your backup (a new key would break updates)"

# The root helper is only reinstalled when its revision goes up.
LAST=$(git describe --tags --abbrev=0 2>/dev/null || true)
if [[ -n $LAST ]] && ! git diff --quiet $LAST -- Sources/ReprintoHelper &&
   ! git diff $LAST -- Sources/Reprinto/Helper.swift | grep -q '^+.*static let revision'; then
  die "ReprintoHelper changed since $LAST: bump Helper.revision"
fi

BUILD=$(( $(plutil -extract CFBundleVersion raw Resources/Info.plist) + 1 ))
sed -i '' -e "s|<key>CFBundleShortVersionString</key><string>[^<]*</string>|<key>CFBundleShortVersionString</key><string>$VERSION</string>|" \
  -e "s|<key>CFBundleVersion</key><string>[^<]*</string>|<key>CFBundleVersion</key><string>$BUILD</string>|" Resources/Info.plist
trap '[[ -n $(git status --porcelain Resources/Info.plist) ]] && git checkout -q Resources/Info.plist' EXIT

Tests/run.sh
Scripts/build.sh
SIGNATURE=$(codesign -dvv build/Reprinto.app 2>&1)
[[ $SIGNATURE == *$'\nAuthority=Reprinto Code Signing\n'* ]] || die "build is not signed with the Reprinto key"
ZIP=build/Reprinto-$VERSION.zip
[[ -f $ZIP ]] || die "missing $ZIP"

git commit -q -m "Reprinto $VERSION" Resources/Info.plist
git tag -a "v$VERSION" -m "Reprinto $VERSION"
git push -q origin main "v$VERSION"
if [[ -n $NOTES ]]; then
  gh release create "v$VERSION" $ZIP --title "Reprinto $VERSION" --notes-file $NOTES
else
  gh release create "v$VERSION" $ZIP --title "Reprinto $VERSION" --generate-notes
fi
