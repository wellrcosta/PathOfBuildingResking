#!/usr/bin/env bash
# Puts both release executables and their PoB bundles in <output-dir>, ready to archive.
# Run after `cargo build --release` and scripts/fetch-upstream.sh.
#
#   scripts/package.sh <output-dir>
set -euo pipefail

out="${1:?usage: package.sh <output-dir>}"
root="$(cd "$(dirname "$0")/.." && pwd)"

mkdir -p "$out"
for app in PathOfBuildingResking PathOfBuildingResking2; do
	for exe in "$root/target/release/$app" "$root/target/release/$app.exe"; do
		if [[ -f "$exe" ]]; then
			cp "$exe" "$out/"
		fi
	done
done
"$root/scripts/bundle.sh" poe1 "$out"
"$root/scripts/bundle.sh" poe2 "$out"
