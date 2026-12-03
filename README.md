# Path of Building Reskin

Cross-platform host for [Path of Building](https://github.com/PathOfBuildingCommunity/PathOfBuilding)
(PoE1) and [Path of Building PoE2](https://github.com/PathOfBuildingCommunity/PathOfBuilding-PoE2).

PoB is written in Lua and talks to its native runtime (SimpleGraphic, C++/Windows) through ~80
functions (`DrawImage`, `DrawString`, `IsKeyDown`, ...). This project reimplements that runtime in
Rust (macroquad + LuaJIT via mlua), so the **unmodified** upstream Lua code runs on Windows and
Linux. Two apps are built from this repo:

| App | Game | Upstream |
|---|---|---|
| `PathOfBuildingResking` | Path of Exile 1 | `upstream/poe1` |
| `PathOfBuildingResking2` | Path of Exile 2 | `upstream/poe2` |

`upstream/*` track PoB's `master` branch (its releases), never `dev`, and are never edited.
They are not part of this repository: `scripts/fetch-upstream.sh <poe1|poe2>` clones (or updates) them.

## Layout

```
src/bin/*.rs     the two app entry points
src/lib.rs       window, Lua boot, frame loop, restart/exit
src/install.rs   where PoB's files run from (repo, in place, or copied to the user data dir)
src/selfupdate.rs the app's own update: downloads a release, applies it on exit
src/api.rs       SimpleGraphic API exposed to Lua
src/prelude.lua  Lua side of the API (callbacks, PCall, module loading)
src/shared.lua   stand-ins for native modules (lcurl, luasocket, lua-utf8), main + sub-scripts
src/subscript.rs LaunchSubScript: background Lua threads
src/http.rs      blocking HTTP behind the lcurl stand-in
src/socket.rs    luasocket subset for the OAuth callback server
src/host.rs      draw command buffer (layers, viewports), images, HiDPI scale
src/dds.rs       PoE2 .dds.zst texture arrays (BC1/BC7 uploaded compressed, CPU fallback)
src/font.rs      port of SimpleGraphic's bitmap font renderer (exact metrics)
src/ttf.rs       TrueType fonts ("UI", "UI BOLD", "UI DISPLAY") for the reskin
reskin/*.lua     the reskin layer, same code for both games:
                   init.lua        hooks PoB's build screen (tabs, input, saving)
                   palette.lua     the theme's colors (graphite surfaces, amber accent, states)
                   metrics.lua     the theme's sizes: type scale, corner radii, control heights
                   ui.lua          shared components (cards, buttons, checks, chips, dropdowns)
                   style.lua       app-wide palette and UI font for PoB's own screens
                   controls.lua    PoB's buttons, fields and dropdowns in the shared look
                   sidebar.lua     section titles in the sidebar stat list
                   overview.lua    Overview tab (damage, defense, what to know, gear)
                   guide.lua       Guide tab: where a guide build's damage/defense comes from
                   trade.lua       "find a similar item" trade search
                   assumptions.lua buffs/conditions a build's numbers depend on
assets/fonts     Inter with tabular digits, built by scripts/gen_ui_fonts.py (SIL Open Font
                 License, see Inter-OFL.txt)
assets/icon      app icons (PoB's icon on the reskin's palette; "2" badge for PoE2), embedded
                 in the Windows executables by build.rs
src/input.rs     miniquad events -> SimpleGraphic key names
upstream/poe1    PathOfBuilding checkout (never edited, not versioned)
upstream/poe2    PathOfBuilding-PoE2 checkout (never edited, not versioned)
scripts/fetch-upstream.sh  clones PoB's latest release into upstream/<game>
scripts/bundle.sh  builds the PoB bundle shipped next to an app executable
scripts/package.sh one game's release executable and its bundle in one folder
installer/windows.iss      Inno Setup script for the Windows setup
installer/linux/*.sh       per-user install / uninstall shipped in the Linux archive
```

## Run

```sh
scripts/fetch-upstream.sh poe1 && scripts/fetch-upstream.sh poe2
cargo run --bin PathOfBuildingResking    # PoE1
cargo run --bin PathOfBuildingResking2   # PoE2
```

Dev aids:

- `POB_SCREENSHOT=out.png` saves frame 120 (override with `POB_SCREENSHOT_FRAME`) and exits.
- `POB_DEV_SCRIPT=file.lua` runs a Lua file after startup (e.g. to call `launch:DownloadPage`).
- `POB_RESKIN=0` runs plain PoB, without the reskin layer.
- `POB_CURSOR=x,y` pins the mouse cursor, to check hover states in screenshots.
- `scripts/try-update.sh <poe1|poe2> [--read-only]` builds a packaged app in `target/try-update`
  with two files altered, to try PoB's updater ("Update Ready" button) end to end.

## Updates

There are two independent update streams:

1. **PoB itself (Lua code and game data)**: PoB's own updater downloads from upstream's GitHub,
   as in the official app. `scripts/bundle.sh` marks the bundled `manifest.xml` with
   `branch="master" platform="win32"` so the updater is on and finds its download sources.
   Runtime-file updates, which PoB applies by launching `runtime/Update.exe`, are applied
   in-process by the host (`SpawnProcess` in `src/api.rs`), followed by a restart.
   Read-only installs and `cargo run` (from `upstream/<game>`) are installed into the user
   data dir first, with a progress screen (`src/install.rs`), e.g.
   `~/.local/share/PathOfBuildingResking`; they are re-installed only when the source is newer
   than what PoB already updated itself to. PoB never runs in its dev mode.
2. **This host (the Rust apps)**: through this repo's releases. CI (`.github/workflows/build.yml`)
   builds Linux and Windows packages on every push; pushing a `v*` tag matching the
   `Cargo.toml` version publishes them as a GitHub release, bundled with PoB's latest release.
   Both go through PoB's own update button (`reskin/release.lua`): the app checks for a newer
   release on start and with "Check for Update", downloads its small update asset (the
   executable only) in the background, and then PoB's "Update Ready" button and popup list it
   above PoB's own changes. Update applies PoB's files, then the app's executable on restart
   (`src/selfupdate.rs`); downloads are checked against the SHA-256 digest GitHub lists.
   - Windows, installed with the setup: `<app>-<tag>-windows-x64-update.exe` runs silently,
     with the same choice of current user or all users.
   - Linux, installed with `install.sh` (or any writable folder):
     `<app>-<tag>-linux-x64-update.tar.gz` replaces the files next to the executable.
   - Windows zip, AppImage or read-only folders: Update opens the release page.

## Packaging

```sh
cargo build --release
scripts/package.sh poe1 dist/poe1   # PathOfBuildingResking + poe1/ bundle
scripts/package.sh poe2 dist/poe2   # PathOfBuildingResking2 + poe2/ bundle
```

Releases ship, per game:

- Windows: `<app>-<tag>-windows-x64-setup.exe` (Inno Setup, built by CI from
  `installer/windows.iss`). It asks to install for the current user (no admin, PoB updates in
  place) or for all users (Program Files; PoB's files are copied to `%APPDATA%` on first
  start). Start menu entry, optional desktop shortcut, uninstall in Windows settings.
  The portable `.zip` is still published.
- Linux: `<app>-<tag>-linux-x64.tar.gz`. Extract it and run `./install.sh`: it installs into
  `~/.local/opt/<app>` with an application menu entry; `uninstall.sh` there removes both.

Any writable folder works too: PoB runs and updates itself in place; from a read-only folder
it is copied to the user data dir first.

Builds and settings live in `Documents/Path of Building/` (PoE2: `Path of Building (PoE2)/`),
shared with the official app.

## Reskin features

Same code for PoE1 and PoE2, on top of unmodified PoB:

- New look everywhere: palette, Atkinson Hyperlegible UI font, rounded buttons.
- New frame around every build tab (`reskin/shell.lua`): a taller top bar with PoB's own
  controls rearranged (build name, point counters, class, level), a row of tabs, and the
  "Your build" panel on the right (main skill and key stats), which can be hidden. PoB's tabs
  are drawn into the space left over. Builds open on the Overview.
- Where numbers come from (`reskin/sources.lua`, `reskin/popover.lua`): hover a number in the
  panel or on the Overview to see the items, passives and gems behind it, read from PoB's own
  calculation. Click a line to go there (passives are centred on the tree).
- **Stats** tab (`reskin/stats.lua`, replaces PoB's Calcs layout): every section and row PoB
  calculates, one section at a time, with search across all of them. Click a number for PoB's
  full breakdown (formula and every table of modifiers, slots and damage types); click a
  modifier to go to its item, passive or gem, marked there for a few seconds (`reskin/focus.lua`). The panel on the right starts collapsed here.
- **Items** tab (`reskin/items.lua`): equipped gear as cards with what each item is worth,
  the selected item's mods and what you lose without it, swaps with your other items, trade
  search. Paste, craft, unique and rare lists and the item editor open PoB's own Items screen
  ("Back to equipped items" returns).
- **Skills** tab (`reskin/skills.lua`): skill groups on the left, under the item they are
  socketed in with its sockets and links (PoE1) or by what they do (PoE2), and PoB's own group
  editor on the right (gem names, level, quality, on/off, slot or weapon set), with what each
  gem is worth next to it (measured by switching it off, one gem per frame). PoB's full screen
  (skill sets, gem options) is one click away.
- **Assumptions** tab (`reskin/assumptions_tab.lua`, PoB's Configuration): PoB's own settings
  screen (bandit, pantheon, skill options, combat, enemy, map mods, config sets) on the left;
  on the right, the buffs, charges and enemy conditions the numbers assume, grouped, each with
  how much it changes damage or defense and quick on/off, then the other changed settings.
  Clicking a name filters PoB's screen to that option.
- **Jewel search** (Items > "Find jewels on trade"; `reskin/jewels.lua`, `reskin/timeless.lua`):
  - Cluster jewels: the enchant, the notables you allocated (often 2 of 3, so the third can be
    anything), the sockets you fill and the passive count, each notable with what it is worth.
  - Timeless jewels (PoE1): what your seed turns each allocated passive in radius into and
    what it is worth; mark each Must, Nice or Any. Every seed is checked with PoB's timeless
    data and the best ones are searched, with your conqueror (or any).
  - Both check prices in the app, open the trade site or copy the link.
- **Import / Export** tab (`reskin/sharing.lua`): copy the build code or share a link (every
  site PoB can upload to), paste a code or link and open it as a new build, over this one or as
  a comparison (through PoB's own import), and PoB's character import one click away.
- **Build list** (`reskin/buildlist.lua`): PoB's first screen as one column with a title,
  bigger controls, and "Import a build" (a new build opened on Import / Export).
- **Loadouts** (`reskin/loadouts.lua`): the top bar picker lists every step a build has (its
  trees, item, skill and config sets, by name), not only the ones PoB can match fully;
  picking one switches every part that has a set by that name.
- **Notes** and **Party** keep PoB's screen inside the new frame, with a header saying what
  they are for (`reskin/framed.lua`).
- **PoE2 layer** (`reskin/poe2.lua`): PoE2 skills aren't socketed in items, so a skill group
  is shown and edited by weapon set (both, I or II) instead of an item slot, in the Skills tab
  and in PoB's own skill editor. PoB's warnings are explained in plain words on the Overview,
  with how serious they are (the weapon set passives difference is information, not a problem).
  Supports added in the game to a skill granted by an item or passive (Svalinn's Cast on Block,
  a passive's Virtuous Barrier) no longer count against the skill gem limit, as in the game;
  the Skills tab labels those groups "Supports for a skill from ...".
- Damage that PoB's calculation returns as infinite (some trigger setups) is shown as such,
  with a hint, instead of breaking percentages and comparisons; the Overview then lists the
  skill groups PoB can calculate (`reskin/mainskill.lua`) with "Use as main skill".
- The host tells Lua which game it runs: `GetGame()` returns "poe1" or "poe2".
- **Overview** tab: damage (with what it assumes and the damage without those buffs), defense
  (biggest hit per type), plain-language warnings, resources, gear with what each item is worth
  (hover a row for PoB's item tooltip). "Copy summary" puts a text summary on the clipboard.
- **Guide** tab (`reskin/guide.lua`, `reskin/guide_compare.lua`): compare with a guide build
  (code, pobb.in / poe.ninja link, a saved build or the Compare tab's build). "Biggest gaps"
  ranks each difference measured on your build; then side by side: every item slot (yours
  and the guide's, with PoB's tooltips and what the guide's item changes), the notables and
  keystones one has and the other doesn't (marked on the tree on request), the guide's skill
  groups gem by gem, and every setting that differs.
- **Trade search** (Overview gear card, or the search button next to each slot on the Items
  tab): mods ranked by what your build loses without them, per-mod minimums, prices checked
  in the app, or open the search on pathofexile.com.

## Status

Works for PoE1 and PoE2: drawing, text, input, HiDPI (including PoB's UI scale option),
PoE2 texture arrays. Not implemented yet:

- `lua-utf8` pattern functions are byte-based (exact for PoB's ASCII patterns)
- Runtime window title, async image decoding
- HTTP ignores PoB's "IP version" and "disable SSL verification" options
