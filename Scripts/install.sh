#!/bin/sh
# Installs the latest Reprinto release into /Applications (or the folder given as the first argument).
# A download made with curl is not quarantined, so macOS opens the app without the
# "Apple could not verify" warning that browser downloads get.
set -eu

dir="${1:-/Applications}"
url=$(curl -fsSL https://api.github.com/repos/dvavatsioulas/Reprinto/releases/latest |
  sed -n 's/.*"browser_download_url": *"\(https:\/\/github\.com\/dvavatsioulas\/Reprinto\/[^"]*\.zip\)".*/\1/p' | head -n 1)
[ -n "$url" ] || { echo "Could not find the latest Reprinto release." >&2; exit 1; }

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
curl -fsSL "$url" -o "$tmp/Reprinto.zip"
ditto -x -k "$tmp/Reprinto.zip" "$tmp"
# Only install a build signed with the Reprinto developer's certificate.
codesign --verify --strict --deep \
  -R='identifier "app.reprinto.Reprinto" and certificate leaf = H"e7872b0e7c4aced336f7b7f95473c1c2b51d93fa"' \
  "$tmp/Reprinto.app" || { echo "The download is not a genuine Reprinto build." >&2; exit 1; }

if [ -d "$dir/Reprinto.app" ]; then # upgrading: quit the old copy first
  pkill -x Reprinto 2>/dev/null || true
  rm -rf "$dir/Reprinto.app"
fi
ditto "$tmp/Reprinto.app" "$dir/Reprinto.app"
open "$dir/Reprinto.app"
echo "Reprinto is installed in $dir. Click Turn On Reprinto… to start saving your prints."
