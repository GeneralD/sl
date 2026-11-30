# Changelog

## 0.2.1 — 2026-11-30

Fix release: `sl -v` reports the shipped version again — the hardcoded
`SLVersion.current` was left at 0.1.0 while `VERSION` moved. A new
slChecks parity check keeps the two version strings in sync so they
cannot drift apart on the next release.

## 0.2.0 — 2026-11-30

A real locomotive replaces the procedural one — a bundled CC0 USDZ
model with animated running gear, matte black with gold fittings by
default.

- Bundled `loco.usdz` (tevy.dev, CC0) is now the default locomotive;
  `-<n>` and `--cars` couple the bundled tender and coaches behind it
- Animated drivers, wheelsets and running gear on the model loco
- Matte black + gold default livery with rim light and studio
  environment; `--color <name|deg>` resprays the consist, `factory`
  restores as-built
- Reworked chimney smoke — born bright at the stack, widens and
  accelerates on the climb
- Trackside perspective camera: `--angle <deg>` swings the 3/4 view
  toward the loco's front (default 55); `0` keeps the flat side-on lane
- New flags: `--cars <n>` (0–50) and `--scale <f>`
- Default run now targets the launching terminal's screen
- `-a` screamer windows seat on the coaches, not the consist band
- Headlight beam alpha-blends with a lengthwise fade
- Assets parse once and each atlas resprays once at startup

## 0.1.0 — 2026-11-25

First release. A 3D steam locomotive drives across your desktop, over
your other windows.

- Procedural SceneKit locomotive with animated wheels and drive rods
- Click-through transparent overlay at screen-saver level; smoke
  particles, headlight, ghost steam trail on exit, Dock hop
- Classic flag surface: `-a -c -d -e -F -G -l -w -<n> -v`, plus
  `--all` for every display and `--model` for USDZ/SCN model swaps
- Car/wagon coupling with `-<n>` consist length
- Whistle, chuff, and screams audio (CC0 assets bundled)
- `make install`, man page, GitHub Release tarball, `sl3d` Homebrew
  formula

## Unreleased
