#!/usr/bin/env bash
# Puts one game's release executable and its PoB bundle in <output-dir>, ready to archive.
# The Linux package also gets install.sh / uninstall.sh (installer/linux) and icon.png.
# Run after `cargo build --release` and scripts/fetch-upstream.sh.
#
#   scripts/package.sh <poe1|poe2> <output-dir>
set -euo pipefail

game="${1:?usage: package.sh <poe1|poe2> <output-dir>}"
out="${2:?usage: package.sh <poe1|poe2> <output-dir>}"
case "$game" in
	poe1) app="PathOfBuildingResking" ;;
	poe2) app="PathOfBuildingResking2" ;;
	*) echo "usage: package.sh <poe1|poe2> <output-dir>" >&2; exit 1 ;;
esac
root="$(cd "$(dirname "$0")/.." && pwd)"

mkdir -p "$out"
# resking-browser: the browser window for guides the app can't download (Mobalytics).
for exe in "$root/target/release/$app" "$root/target/release/$app.exe" \
	"$root/target/release/resking-browser" "$root/target/release/resking-browser.exe"; do
	if [[ -f "$exe" ]]; then
		cp "$exe" "$out/"
	fi
done
if [[ -f "$root/target/release/$app" ]]; then
	cp "$root/installer/linux/install.sh" "$root/installer/linux/uninstall.sh" "$out/"
	cp "$root/assets/icon/$game.png" "$out/icon.png"
fi
"$root/scripts/bundle.sh" "$game" "$out"
