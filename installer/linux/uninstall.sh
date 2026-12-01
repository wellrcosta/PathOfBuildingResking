#!/bin/sh
# Removes what install.sh added: the app folder in ~/.local/opt and its menu entry.
# Builds and settings in ~/Documents are kept.
set -eu

script_dir=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
for app in PathOfBuildingResking PathOfBuildingResking2; do
	[ -x "$script_dir/$app" ] && break
done
[ -x "$script_dir/$app" ] || { echo "no app executable next to uninstall.sh" >&2; exit 1; }

rm -f "${XDG_DATA_HOME:-$HOME/.local/share}/applications/$app.desktop"
rm -rf "$HOME/.local/opt/$app"
echo "Removed $app"
