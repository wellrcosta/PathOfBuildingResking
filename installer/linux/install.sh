#!/bin/sh
# Installs this release for the current user: copies its folder to ~/.local/opt/<app> and adds
# the app to the application menu. Run it again to reinstall. Builds and settings live in
# ~/Documents and are not touched.
set -eu

source_dir=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
for app in PathOfBuildingResking PathOfBuildingResking2; do
	[ -x "$source_dir/$app" ] && break
done
[ -x "$source_dir/$app" ] || { echo "no app executable next to install.sh" >&2; exit 1; }
case "$app" in
	PathOfBuildingResking2) title="Path of Building Resking (PoE2)" ;;
	*) title="Path of Building Resking" ;;
esac

target="$HOME/.local/opt/$app"
applications="${XDG_DATA_HOME:-$HOME/.local/share}/applications"

# PoB's version in a bundle folder's manifest.xml (PoB rewrites it with attributes in any order).
version_of() {
	sed -n 's/.*<Version[^>]*number="\([^"]*\)".*/\1/p' "$1/manifest.xml" 2>/dev/null | head -1
}

# True when the installed bundle is newer than this release's: PoB updated itself past it.
installed_is_newer() {
	new=$(version_of "$source_dir/$1")
	old=$(version_of "$target/$1")
	[ -n "$old" ] && [ "$new" != "$old" ] && [ "$(printf '%s\n%s\n' "$new" "$old" | sort -V | tail -1)" = "$old" ]
}

if [ "$source_dir" != "$target" ]; then
	mkdir -p "$target"
	for entry in "$source_dir"/*; do
		name=$(basename "$entry")
		if [ -d "$entry" ] && installed_is_newer "$name"; then
			echo "Keeping $name: PoB already updated it past this release"
			continue
		fi
		cp -R "$entry" "$target/"
	done
fi

mkdir -p "$applications"
cat > "$applications/$app.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=$title
Comment=Path of Building with a new interface
Exec="$target/$app"
Icon=$target/icon.png
Path=$target
Terminal=false
Categories=Game;Utility;
EOF

echo "Installed in $target"
echo "Uninstall with: $target/uninstall.sh"
