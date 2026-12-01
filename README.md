# Kafel [![Build](https://github.com/bartoszmagier/kafel/actions/workflows/build.yml/badge.svg?branch=main)](https://github.com/bartoszmagier/kafel/actions/workflows/build.yml)

<img src="./resources/Assets.xcassets/AppIcon.appiconset/icon.png" width="40%" align="right">

Kafel (Polish for "tile") is a tiling window manager for macOS, built on [AeroSpace](https://github.com/nikitabobko/AeroSpace)

Kafel is a fork of AeroSpace by [Nikita Bobko](https://github.com/nikitabobko) and its contributors.
Everything that makes AeroSpace great is theirs: the i3-like tree of containers, its own emulation of workspaces, proper multi-monitor support, and a CLI-first, plain-text configuration.
Kafel adds more ways to arrange windows on top of that, mostly for big and ultrawide monitors.

Docs:
- [AeroSpace Guide](https://nikitabobko.github.io/AeroSpace/guide) and [AeroSpace Commands](https://nikitabobko.github.io/AeroSpace/commands) apply to Kafel, with the `aerospace` command replaced by `kafel`
- Kafel's own commands: [`place`](./docs/aerospace-place.adoc), [`tile`](./docs/aerospace-tile.adoc), [`apply-preset`](./docs/aerospace-apply-preset.adoc), [`focus-app`](./docs/aerospace-focus-app.adoc), [`command-bar`](./docs/aerospace-command-bar.adoc), [`sticky`](./docs/aerospace-sticky.adoc), and computed layouts in [`layout`](./docs/aerospace-layout.adoc)

## Key features

Everything AeroSpace has, plus:

- **Computed layouts**, like in dwm or xmonad: `master-stack`, `centered-master` (made for ultrawide monitors), `dwindle` and `grid`.
  The master's share is a `ratio` that `resize` changes
- **Snap windows to regions**: halves, thirds, quarters or your own `20%,0%,60%,100%`.
  Run `place` again to cycle through regions, like Rectangle.
  A placed window keeps its region when its workspace moves to another monitor, and when the app resizes itself
- **Move windows around a layout without floating them**: `tile left|right|center` puts the window at that spot of the layout, for example the master of `master-stack`
- **Layout presets**: describe a workspace once (layout, app order, ratio, which apps float where), and Kafel arranges it whenever a window opens on it or moves to it
- **One key per app**: `focus-app dev.zed.Zed` jumps to Zed on any visible workspace, and cycles through its windows on repeat
- **Command bar**: switch to any window by typing a few letters of its app, title or workspace. It learns which window you pick for a query
- **Sticky windows** that stay on screen and in front while you switch workspaces, for a video or a calculator
- **Settings window** (⌘,) for the general options and gaps. It edits the config file in place and keeps your comments and formatting
- **Survives its own restarts**: Kafel saves the window arrangement and puts every window back when it starts again, for example after an update
- **Window rules for tricky apps**: match a window by its accessibility identifier, e.g. VLC's video window but not its playlist
- **Native macOS 26 look**, with Liquid Glass and its own accent colour

## Installation

Install via [Homebrew](https://brew.sh/):

```bash
brew trust --cask bartoszmagier/tap/kafel # Homebrew loads casks from third-party taps only once they're trusted
brew install --cask bartoszmagier/tap/kafel
```

Then open Kafel and allow it in System Settings > Privacy & Security > Accessibility.

Kafel has its own bundle ID, CLI (`kafel`), config and IPC socket, so it can be installed next to AeroSpace.
Run only one of them at a time, though: both react to the same keyboard shortcuts.

> [!NOTE]
> Kafel isn't [notarized](https://developer.apple.com/documentation/security/notarizing_macos_software_before_distribution).
> Releases are signed with a self-signed certificate.
> The [Homebrew cask](https://github.com/bartoszmagier/homebrew-tap/blob/main/Casks/kafel.rb) removes the `com.apple.quarantine` attribute after installing, as AeroSpace's cask does, so macOS opens Kafel without warnings.
> Every release is signed with the same certificate, so the Accessibility permission survives updates.

## Configuration

Kafel reads `~/.config/kafel/kafel.toml` or `~/.kafel.toml`.
It never reads or writes the AeroSpace config.
The format is AeroSpace's, with the `config-version = 2` rules, and the [default config](./docs/config-examples/default-config.toml) is a good start.

A taste of what Kafel adds:

```toml
[mode.main.binding]
alt-period = 'layout centered-master master-stack tiles' # Cycle through layouts
alt-backtick = 'command-bar'
ctrl-alt-shift-cmd-z = 'focus-app dev.zed.Zed'           # One key per app
alt-shift-p = 'mode place'

[mode.place.binding]
h = ['place left-half left-third left-two-thirds', 'mode main'] # Press h again to cycle
l = ['place right-half right-third right-two-thirds', 'mode main']
c = ['place center', 'mode main']
t = ['layout tiling', 'mode main']

# Workspace U is for coding: Zed as the master, the terminal next to it, Spotify floating in the right third
[workspace-presets]
U = 'coding'

[layout-presets.coding]
layout = 'master-stack'
ratio = '65%'
order = ['dev.zed.Zed', 'com.googlecode.iterm2']
place = { 'com.spotify.client' = 'right-third' }

# Float a calculator in the middle of the screen whenever it opens
[[on-window-detected]]
if.app-id = 'com.nikolaeu.numi-setapp'
run = 'place 35%,25%,30%,50%'
```

## Project status

Kafel is my personal fork, and I use it as my daily driver.
It's based on AeroSpace v0.21.3-Beta, and its config can drift away from AeroSpace's over time.

Found a bug or have an idea? [Open an issue](https://github.com/bartoszmagier/kafel/issues) here.
Please don't report Kafel's issues to AeroSpace, unless they also happen in AeroSpace itself.

## Development

Build the app with `script/build-kafel-app.sh` (output in `.release/`), and run the tests with `swift test`.
Set `KAFEL_CODESIGN_IDENTITY` to a code signing identity to keep the Accessibility permission across rebuilds.

A `v*` tag builds, signs and publishes a release, and updates the Homebrew cask ([release.yml](./.github/workflows/release.yml)).
AeroSpace's notes on the project setup apply too: [dev-docs/development.md](./dev-docs/development.md)

## macOS compatibility table

* Kafel runs on: macOS 13+
* Building from sources needs: Xcode 26+

## Credits

Kafel wouldn't exist without [AeroSpace](https://github.com/nikitabobko/AeroSpace).
AeroSpace is developed and maintained in its author's free time. If you like what it does, [consider sponsoring Nikita Bobko](https://github.com/sponsors/nikitabobko#sponsors).

## License

MIT, like AeroSpace. See [LICENSE.txt](./LICENSE.txt).

## Related projects

- [AeroSpace](https://github.com/nikitabobko/AeroSpace) - i3-like tiling window manager for macOS, which Kafel is based on
- [Amethyst](https://github.com/ianyh/Amethyst) - tiling window manager à la xmonad
