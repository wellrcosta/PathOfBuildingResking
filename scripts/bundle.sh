#!/usr/bin/env bash
# Builds the PoB bundle that ships next to an app executable.
#
#   scripts/bundle.sh <poe1|poe2> <output-dir>
#
# Layout matches an installed PoB, which is what its updater expects:
#   <output-dir>/<game>/            upstream src/ + changelog.txt, help.txt, LICENSE.md, manifest.xml
#   <output-dir>/<game>/runtime/    upstream runtime/ (Lua libraries, fonts; Windows binaries are
#                                   unused but must exist for the updater's integrity check)
#
# manifest.xml gets branch="master" platform="win32": without them PoB stays in dev mode (no
# updates), and win32 is the only platform PoB's manifest has runtime download sources for.
set -euo pipefail

game="${1:?usage: bundle.sh <poe1|poe2> <output-dir>}"
out="${2:?usage: bundle.sh <poe1|poe2> <output-dir>}"
upstream="$(cd "$(dirname "$0")/.." && pwd)/upstream/$game"
target="$out/$game"

[[ -f "$upstream/src/Launch.lua" ]] || { echo "missing $upstream/src/Launch.lua" >&2; exit 1; }

rm -rf "$target"
mkdir -p "$target"
cp -R "$upstream/src/." "$target/"
cp -R "$upstream/runtime" "$target/runtime"
for file in changelog.txt help.txt LICENSE.md; do
	[[ -f "$upstream/$file" ]] && cp "$upstream/$file" "$target/"
done

sed -E 's|<Version number="([^"]+)" */>|<Version number="\1" branch="master" platform="win32" />|' \
	"$upstream/manifest.xml" > "$target/manifest.xml"
grep -q 'branch="master" platform="win32"' "$target/manifest.xml" \
	|| { echo "could not mark manifest.xml for updates" >&2; exit 1; }

echo "bundle ready: $target"
