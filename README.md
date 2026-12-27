# mcdu — MacOS disk usage

<p align="center">
  <img src="Resources/AppIcon.png" width="128" height="128" alt="mcdu icon" />
</p>

![Swift](https://img.shields.io/badge/Swift-5.7+-F05138?logo=swift&logoColor=white)
![Platform](https://img.shields.io/badge/Platform-macOS%2012.7.6+-000000?logo=apple&logoColor=white)
![Framework](https://img.shields.io/badge/Framework-AppKit-0D96F6)
![Architecture](https://img.shields.io/badge/Arch-arm64%20%7C%20x86__64-555555)
![License](https://img.shields.io/badge/License-GPL--2.0-blue.svg)

mcdu is a native macOS app that does exactly what [ncdu 2.9.2](https://dev.yorhel.nl/ncdu) does:
it scans a folder, shows what takes up the space, and lets you browse, refresh and delete. It
uses ncdu's keys, screens, flags, sizes, sorting and JSON format, drawn character for character
in a window instead of a terminal. The colours come from the ClassicCommander themes. It is one
universal binary (Apple Silicon and Intel) with no dependencies.

[SPEC.md](SPEC.md) is the full specification and the source of truth for every behaviour.

## Features

- **The ncdu browser:** size, graph, percent, item count and mtime columns, every sort order
  (`n` `s` `C` `M`, `t` for directories first), apparent size vs disk usage (`a`), hidden
  files (`e`), hard-link shared/unique sizes (`u`), and the info box with its hard-links tab
  (`i`).
- **Scanning** with ncdu's exact rules: exclude patterns (`--exclude`, `-X`), `-x`
  (one file system), `--exclude-caches`, `-L`, hard links counted once, extended data (`-e`).
  `-t N` scans with N threads.
- **Refresh (`r`), delete (`d`) and `--delete-command`**, with ncdu's confirm, progress and
  error boxes.
- **JSON export and import** in ncdu's format. Use `-o` headless from the command line, `-f`
  to browse an export, or the File menu.
- **Mac additions:**
  - a Commander-style button bar (`i Info`, `d Delete`, `r Refresh`) with the disk's total size,
    usage and free space;
  - mouse: click to select, double-click to enter a folder, scroll wheel, clickable buttons and
    About links, and clicks on the boxes (yes/no/… buttons, `y`/`N`, tabs; a click outside a box
    closes it);
  - `Esc` closes the info and delete boxes;
  - several windows at once, Open… / Open Export… / Export…, Copy Path, font size, Dock drop;
  - `b` opens the folder in Terminal, and the window remembers its size.

  Apart from `Esc`, none of these change ncdu's keyboard behaviour.

## Usage

```bash
mcdu ~/Downloads                     # scan a folder in a window
mcdu                                 # from a shell: scan the current folder (like ncdu)
mcdu -f export.json                  # browse an ncdu/mcdu JSON export
mcdu -o export.json -t 4 /           # headless export, no window, 4 threads
mcdu -h                              # every option
```

Started from Finder or the Dock, mcdu asks for a folder. You can also drop a folder on its Dock
icon. Options can be set in `~/.config/mcdu/config` or `/etc/mcdu.conf` (ncdu's format).

Keys are ncdu's. Press `?` in the app for the full list. The most used ones are: arrows / `hjkl`
to move, `Enter` to open, `←` to go back, `n`/`s`/`C`/`M` to sort, `g` for the graph, `i` for
info, `r` to refresh, `d` to delete, `q` to quit.

Deliberate differences from ncdu are listed in SPEC.md §15. The main ones: mcdu runs in a
window, `b` opens Terminal instead of a subshell, there's no binary export or zstd, and the
colours come from ClassicCommander.

## Build and test

Requirements: macOS 12.7.6+, Xcode Command Line Tools (Swift 5.7+), `make`, `bash`. The parity
scripts also need `ncdu` and `tmux`.

| Command | Description |
|---|---|
| `make build` | Universal release build into `build/mcdu.app` (arm64 + x86_64, minimum macOS 12.7.6) |
| `make debug` / `make run` | Fast incremental debug build / build and launch |
| `make test` | The native test suite (no window is ever shown) |
| `crap check` | Quality gate: CRAP score ≤ 6 for every function (the external `crap` tool; settings in `.crap.toml`) |
| `crap baseline` | Accept the current scores as `.crap/baseline.json` |
| `scripts/parity.sh [flags]` | Compare scan and import exports with ncdu's on the fixture tree |
| `scripts/screen_parity.sh` | Compare rendered screens with the real ncdu's (ncdu runs off-screen in tmux) |
| `swiftc -o /tmp/gen scripts/generate_icon.swift && /tmp/gen` | Redraw `Resources/AppIcon.png` (offscreen) |
| `make clean` | Remove build output |

The code is plain AppKit compiled with `swiftc`. There's no Xcode project and no dependencies.
`Sources/App` holds:

- the model, scanner, exclude rules and JSON import/export;
- `Screen` (a curses-like character grid) and `GridView`, which draws it;
- `Browser`, `Session` and `Overlays` (the ncdu screens and keys);
- `WindowController` and `AppDelegate` (the macOS app around them).

## Parity record

Run on 2026-12-27 against ncdu 2.9.2 (MacPorts) on macOS 12.7.6, Intel, with mcdu 0.6.0:

- **Scan and import exports** (`scripts/parity.sh`): identical to ncdu's for the default
  options, `-t 1`, `-t 2`, `-t 4`, `-t 0`, and `-t 4 -e -x`.
- **Screens** (`scripts/screen_parity.sh`): 50 of 50 scenarios are text-identical, apart from
  the version and mcdu's three documented help-text changes. They cover:
  - browsing, every toggle and sort, mtime, graph styles, `--si`, natural sort, hidden files;
  - widths from 20 to 120 columns;
  - help, info (dirs, links, both tabs), quit, message and delete-confirm boxes.
- **Totals with threads:** mcdu's exports for `-t 1/2/4/0` match ncdu's item count, disk usage
  and apparent size exactly:
  - `/usr/share`: 15,521 items;
  - `/opt/local`: 135,790 items. Scan time drops from 2.2 s at `-t 1` to 1.1 s at `-t 4`.

## License

GNU General Public License v2.0, see [LICENSE](LICENSE). mcdu reproduces ncdu's behaviour; it
contains no ncdu code. ncdu is © Yorhel, MIT licensed.
