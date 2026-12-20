<p align="center">
  <img src="docs/images/icon.png" width="128" height="128" alt="Élégante's icon: a fan of dusk colors">
</p>

<h1 align="center">Élégante</h1>

<p align="center">
  A wallpaper picker for macOS, one keyboard shortcut away.<br>
  Six layouts, popular color schemes, and your terminal takes the same colors.<br>
  <b>Heavily based on <a href="https://github.com/liixini/skwd-wall">skwd-wall</a>, rebuilt for the Mac.</b>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-14%2B-lightgrey?logo=apple" alt="macOS 14 or later">
  <img src="https://img.shields.io/badge/Apple%20silicon%20%2B%20Intel-universal-8957e5" alt="Universal build">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-56D364" alt="MIT license"></a>
</p>

<p align="center">
  <a href="../../releases/latest"><b>Download for Mac</b></a> ·
  <a href="#controls">Controls</a> ·
  <a href="#build-from-source">Build</a> ·
  <a href="#skwd-wall-on-mac">skwd-wall on Mac</a>
</p>

<p><img src="docs/images/hero.jpg" width="100%" alt="The fan layout: wallpapers spread as wedges around a numbered hub, with a row of glass controls across the top."></p>

<!-- Showcase video goes here. -->

## skwd-wall on Mac

Élégante (also typed Elegante) is heavily based on
[skwd-wall](https://github.com/liixini/skwd-wall), liixini's wallpaper selector
for Linux. If you searched for skwd-wall for Mac, this is a macOS take on its
pickers: the fan, the other layouts and much of the feel come from there. It's
written from scratch in Swift and Metal. It's an independent project, not an
official port, so please report its bugs [here](../../issues) and not to
skwd-wall.

skwd-wall does far more. Élégante handles still pictures and has no video or
Wallpaper Engine wallpapers, online sources, playlists, schedules, search or
per-display choices.

## Install

Download the disk image from [Releases](../../releases/latest), drag Elegante
into Applications and open it.

The build isn't notarized by Apple, so macOS blocks it the first time. Open
**System Settings › Privacy & Security** and click **Open Anyway**.

**macOS 14+ · Apple silicon and Intel · free and open source.**

I've tested it on macOS 27 on Apple silicon. Treat macOS 14 to 26 and Intel Macs
as experimental, and please [report](../../issues) what you find.

## Six layouts

<p><img src="docs/images/layouts.gif" width="100%" alt="The same folder of wallpapers as a fan, a strip, a depth stack, a collection, a wall and a hand of cards."></p>

Press <kbd>/</kbd> to switch. Élégante remembers the one you left on.

| Layout | What it is | Arrows |
| --- | --- | --- |
| Fan | Wedges around a hub you can drag anywhere | toward the wedge |
| Strip | A row of narrow cards, the focused one opened wide | ← → |
| Depth | The focus in front, neighbors receding to each side | ← → |
| Collection | A tipped-back pile, parted around the focus | ↑ ↓ |
| Wall | A grid; scrolling moves a row at a time | ← → ↑ ↓ |
| Cards | A hand of cards | ← → |

The controls are Liquid Glass, dark over a dark picture and light over a light
one, tinted to its hue. Before macOS 26 they are a frosted blur instead. With
Reduce Motion on, things fade instead of flying.

## Popular palettes

<p><img src="docs/images/themes.jpg" width="100%" alt="One wallpaper as a pinwheel of themed versions, with Rosé Pine turned to the top."></p>

Press <kbd>Return</kbd> on the wallpaper that's already up to see it in Rosé
Pine, Catppuccin, Nord, Gruvbox and the rest. Each picture keeps the palette you
gave it.

<p><img src="docs/images/studio.jpg" width="100%" alt="The studio: a slanted before and after split, with swatches and five dials on a glass tray."></p>

Press <kbd>E</kbd> for the studio: compare before and after, turn the dials, and
drop any color from the palette.

## Set up in a minute

<p><img src="docs/images/welcome.jpg" width="100%" alt="The welcome window: a glass card over a fan made of wallpapers."></p>

Choose a folder of pictures, press your shortcut once, and pick a layout. You can
change all of it later in **Settings**, from the menu bar icon or by opening the
app again, which helps if a menu bar manager hides the icon.

## Terminal colors

Choose a terminal in Settings and its colors follow the wallpaper: the palette
you picked, or else the popular scheme closest to the picture. New installs have
this off. kitty is tested; Ghostty, Alacritty, WezTerm and iTerm2 are
experimental.

| Terminal | What changes | Notes |
| --- | --- | --- |
| kitty | `current-theme.conf`, and color lines in `kitty.conf` are commented out | Needs an existing `kitty.conf` |
| Ghostty | an `elegante-colors` file and one `config-file` line | Reloads by itself on 1.2 and later |
| Alacritty | an `elegante.toml` import; your own `[colors]` are commented out | 0.14 or later |
| WezTerm | a scheme in `colors/` and two lines in `wezterm.lua` | The file must end with `return config`; your own `config.colors` still wins |
| iTerm2 | a Dynamic Profile named Élégante | Make it your default profile once |

A config gets a `*.before-elegante` copy the first time it's changed. Choosing
**None** takes the added lines out and uncomments yours. Only kitty has been
tried against the real app; the others follow each terminal's documentation.

## Controls

Press **⌃⌥W** (or your own shortcut) to open the picker on the display under
the pointer.

| Input | Action |
| --- | --- |
| Arrows (see above), scroll wheel, trackpad | Move through wallpapers |
| Drag the number in the fan | Move the fan |
| 1–9, 0 | Show one color, numbered as on the bar, or all |
| F, G | Star the focused wallpaper; show only starred ones |
| R | Turn to a random one of those on show (Return applies it) |
| O | Sort by name, color or newest |
| T | Next apply transition: open, wipe, warp, break up, sand, random (not in the fan) |
| I, or right-click a wallpaper | Details: apply, star, show in Finder |
| B | Blur behind the cards, on or off (not in the fan) |
| Return, or click the focused image | Apply to all displays |
| Click another image | Focus it |
| / or Tab | Next layout |
| Return on the wallpaper that's already up | Open the theme pinwheel |
| ⌥-scroll in the pinwheel | Strength of the focused theme |
| E in the pinwheel | Open the studio |
| Esc, hotkey again, or focus elsewhere | Close |

The fan's hub can go anywhere and catches on edges, halves and thirds (edges
from further out). It opens
toward the screen, becomes a full wheel away from the edges, and stays where
you leave it. When it opens up or down, ← / → move through it too. To put it
back, drag it to the middle of the right edge.

The menu also offers **Set Wallpaper** (with a crossfade), Random, layout,
transition and blur. The folder, shortcut, opening at login and the rest are in
**Settings** (⌘, with the menu open).

## The dock and applying

The dock at the top does the same as those keys, by clicking, and its last line
lists the rest. Only colors that some wallpaper has get a dot. The color filter
starts off each time; sort, transition, favorites and blur are remembered.
Each picture also keeps the palette you last applied to it, and the studio
adjustments made on each palette.
Favorites are kept in the app's settings, so image files are never touched.

In the **fan**, applying sets the wallpaper and then turns the fan off the screen
around its hub, uncovering it. In the other layouts, **Open** grows the picked
image to fill the screen and opens it from the middle; the other transitions
close the picker and change the desktop itself, behind your windows. If the old
wallpaper is dynamic, aerial or a rotating folder, Open is used instead.

<details>
<summary><b>Themes and studio keys in detail</b></summary>

Choosing the current wallpaper opens a pinwheel of recolored versions of it. The
focused one turns to the top and fills most of the screen. Dark schemes come
first (starting with the original), then light ones, which invert the lightness (bright colors such as skies stay
bright):
a plain inversion, then the schemes' light counterparts.

The recoloring follows [lutgen](https://github.com/ozwaldorf/lutgen-rs), and most
palettes are its own: colors take the hue of the nearest palette color and keep
the picture's lightness.

In the pinwheel, ← / ↑ turn one way and → / ↓ the other; scrolling and clicking
work too. Return applies to all displays, Esc goes back.

### Studio

`E` opens the focused theme full screen, split into before and after. Drag the
divider, or hold Space to see the original.

| Input | Action |
| --- | --- |
| ← / → | Choose strength, color, contrast, warmth or softness |
| ↑ / ↓, scroll, or drag a dial | Turn it |
| [ / ] | Previous or next palette (all the popular ones, not only the pinwheel's) |
| S, L, R | Shuffle, switch between light and dark, reset |
| Click a color | Leave it out of the palette, or put it back |
| Return | Apply |
| Esc or E | Back to the pinwheel |

Adjustments are remembered for each picture and palette, whether you apply or
just go back; R resets them. Applying also makes that palette the picture's own:
it shows that way in the picker, and in the pinwheel's Original blade you can
take it back.

</details>

## Good to know

With **Icon & widget style** set to a Tinted option, Élégante can also tint your
icons to match the wallpaper. It uses a private macOS API that a future update
could break.

On macOS 26 and later the controls are Liquid Glass; on earlier versions they're
a frosted blur. With Reduce Motion on, things fade instead of flying.

### Saved files

Recolored copies go in `~/Library/Application Support/Elegante`. Élégante doesn't
delete them on its own, because another Space may still be showing one. Settings
can delete the ones that aren't on a display. Thumbnails are cached in
`~/Library/Caches/elegante`.

### Limitations

- macOS lets an app set the wallpaper of the current Space on each display.
  Other Spaces keep what they had.
- macOS doesn't say when another app already uses a shortcut. If something else
  happens when you press it, pick another in Settings.

### Uninstall

Turn off **Open at login** and set terminal colors to **None**, quit, and delete
the app. To remove its data, delete `~/Library/Application Support/Elegante`
(change any desktop that uses a copy from there first),
`~/Library/Caches/elegante`, and run `defaults delete app.elegante.picker`.

## Build from source

Needs the macOS 26 SDK or later (Xcode 26 or its Command Line Tools), even
though the app runs on macOS 14.

    scripts/bundle.sh && open Elegante.app     # for this Mac
    scripts/release.sh                         # dist/Elegante-1.0.dmg, universal

`release.sh` reads `VERSION`. With an Apple Developer ID it also reads
`SIGN_IDENTITY` and `NOTARY_PROFILE`, and signs and notarizes the image. Set
`SKIP_STYLE=1` to skip styling the installer window, which asks for permission
to control Finder.

Debug environment variables: `ELEGANTE_WELCOME=1` shows the welcome window,
`ELEGANTE_FROST=1` forces the pre-macOS 26 look, `ELEGANTE_OPEN=<layout>` opens
the picker on launch, `ELEGANTE_FRAMESTATS=1` logs slow frames, and
`ELEGANTE_FOLDER`, `ELEGANTE_SUPPORT_DIR`, `ELEGANTE_KITTY_DIR` and
`ELEGANTE_TERMINAL_HOME` point it at other folders.

## Contributing

Bug reports and pull requests are welcome. Say which macOS version and Mac you're
on.

## Acknowledgements

- [liixini](https://github.com/liixini), for
  [skwd-wall](https://github.com/liixini/skwd-wall), which this project is built
  around. Go star it.
- [Kian Blakey](https://github.com/kianblakley/pibble), for Pibble, which
  skwd-wall's depth view is based on.
- [lutgen](https://github.com/ozwaldorf/lutgen-rs), for the recoloring method and
  most palettes.
- The authors of the color schemes, listed in [CREDITS.md](CREDITS.md).

## License

[MIT](LICENSE). [CREDITS.md](CREDITS.md) includes skwd-wall's license notice.
