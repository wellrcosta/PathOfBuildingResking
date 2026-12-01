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

if [ "$source_dir" != "$target" ]; then
	mkdir -p "$target"
	cp -R "$source_dir/." "$target/"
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
