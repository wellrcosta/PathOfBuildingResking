#!/usr/bin/env bash
# Clones (or updates) PoB into upstream/<game>, used by `cargo run` and bundle.sh.
# PoB's master branch only moves on releases, so this is always its latest release.
#
#   scripts/fetch-upstream.sh <poe1|poe2>
set -euo pipefail

game="${1:?usage: fetch-upstream.sh <poe1|poe2>}"
case "$game" in
	poe1) repo="PathOfBuilding" ;;
	poe2) repo="PathOfBuilding-PoE2" ;;
	*) echo "usage: fetch-upstream.sh <poe1|poe2>" >&2; exit 1 ;;
esac
dest="$(cd "$(dirname "$0")/.." && pwd)/upstream/$game"

if [[ -d "$dest/.git" ]]; then
	git -C "$dest" pull --ff-only
else
	git clone --depth 1 --branch master "https://github.com/PathOfBuildingCommunity/$repo.git" "$dest"
fi
