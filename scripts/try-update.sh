#!/usr/bin/env bash
# Builds a packaged app with two files deliberately altered, so PoB's updater has
# something to fix without waiting for a new upstream release.
#
#   scripts/try-update.sh <poe1|poe2> [--read-only]
#
# Then run the printed command and, in the app: bottom-left "Update Ready" -> "Update".
# The app restarts and the altered files are restored from upstream.
#
# --read-only makes the bundle unwritable, like an AppImage/.app: the first start copies
# the files (progress screen) to the user data dir and updates them there.
set -euo pipefail

game="${1:?usage: try-update.sh <poe1|poe2> [--read-only]}"
read_only="${2:-}"
case "$game" in
	poe1) app=PathOfBuildingResking ;;
	poe2) app=PathOfBuildingResking2 ;;
	*) echo "game must be poe1 or poe2" >&2; exit 1 ;;
esac

repo="$(cd "$(dirname "$0")/.." && pwd)"
out="$repo/target/try-update"

cargo build --manifest-path "$repo/Cargo.toml" --bin "$app"
[[ -d "$out/$game" ]] && chmod -R u+w "$out/$game"
rm -rf "$out"
mkdir -p "$out"
"$repo/scripts/bundle.sh" "$game" "$out"
cp "$repo/target/debug/$app" "$out/"

# One program file and one runtime file: exercises both of PoB's update modes.
echo "-- altered by try-update.sh" >> "$out/$game/Modules/Main.lua"
echo "-- altered by try-update.sh" >> "$out/$game/runtime/lua/dkjson.lua"

data_dir="$out/$game"
if [[ "$read_only" == "--read-only" ]]; then
	chmod a-w "$out/$game"
	data_dir="${XDG_DATA_HOME:-$HOME/.local/share}/$app"
	echo "Read-only bundle: files will be copied to $data_dir (delete it to start over)."
fi

cat <<EOF

Run:   (cd "$out" && ./$app)
Then:  bottom-left "Update Ready" -> "Update". The app restarts.
Check: grep -c "altered by" "$data_dir/Modules/Main.lua" "$data_dir/runtime/lua/dkjson.lua"
       (2 x ":1" before the update, 2 x ":0" after)
EOF
