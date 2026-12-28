# mcdu — Specification

> **mcdu** ("MacOS disk usage") is a native macOS app (Intel + Apple Silicon, one universal binary)
> that reproduces the behaviour of **ncdu 2.9.2**: same scanner, keys, screen layout, flags,
> dialogs, options, config file and JSON export format. It runs in a normal Mac window instead
> of a terminal.

**This document is the source of truth.** Following the build steps in §14 in order, with the
rules in §1–§13, must recreate the whole app from the template repository. When a feature is added
or changed, update this spec **first** (the relevant section, a §14 step, and a §16 changelog
line), then write the code. A behaviour that isn't in this spec is a bug, in the code or in the spec.

- Spec version: **1.18** (2026-12-28)
- Reference implementation: ncdu 2.9.2 (`/opt/local/bin/ncdu`; source tarball at
  `/opt/local/var/macports/distfiles/ncdu/ncdu-2.9.2.tar.gz`, MIT licensed). mcdu copies
  *behaviour*, never code. Every rule below was checked against that source.

---

## 0. Table of contents

1. Identity and naming
2. Platform, toolchain and project rules
3. Architecture and source layout
4. Data model and size accounting
5. Scanner
6. Exclude patterns
7. Options, config file, command line
8. JSON export / import
9. Screen model, rendering primitives, themes
10. Browser screen (layout, sorting, keys)
11. Overlays and dialogs (help, info, quit, message, delete, scan progress, refresh)
12. macOS shell: windows, menus, mouse, launch modes
13. Testing strategy and quality gates
14. Step-by-step build plan (reproducibility)
15. Deviations from ncdu and open decisions
16. Changelog

---

## 1. Identity and naming

| Item | Value |
|---|---|
| Product / executable name | `mcdu` |
| App bundle | `build/mcdu.app` (Finder shows **MacOS disk usage**, see below) |
| Bundle identifier | `com.unamatasanatarai.mcdu` |
| `CFBundleName` | `mcdu` |
| `CFBundleDisplayName` | `MacOS disk usage` (Dock, Cmd-Tab, AltTab, Finder) |
| Window title | `MacOS disk usage` (so AltTab's window list shows the same name) |
| Process name (`ProcessInfo.processName`) | `mcdu` |
| In-app product string (header line, help, About menu) | `mcdu` |
| Config dir | `$XDG_CONFIG_HOME/mcdu/config`, else `~/.config/mcdu/config`; system file `/etc/mcdu.conf` |
| Version source | `VERSION` file (semver). Reset to `0.1.0` in step S0; `1.0.0` = ncdu parity reached |

## 2. Platform, toolchain and project rules

- **Minimum macOS 12.7.6.** Must build with **Swift 5.7** (Xcode 14.2; the development Mac is
  macOS 12.7.6 Intel). So: no Swift 5.8+ features (no macros, no `if`/`switch` expressions, no
  `consume`, no Observation, no `#Preview`). Use **AppKit only**, no SwiftUI.
- **Zero third-party dependencies.** Darwin/Foundation/AppKit only.
- **Build system:** the template's `swiftc` + shell scripts (`scripts/*.sh`, `Makefile`).
  `Package.swift` is kept only for editor support.
  - `make build`: release build, **always universal** (`arm64 x86_64`), signed, then checked with
    `lipo -info`.
  - `make debug` / `make run`: incremental single-architecture debug build.
  - `make test`: custom test runner (`Tests/AppTests/TestMain.swift`).
  - `crap check` (the external `crap` tool, configured by `.crap.toml`, baseline
    `.crap/baseline.json`): coverage + CRAP gate. **Every function must have CRAP ≤ 6**, so keep
    functions small and well tested.
  - Releases are made with the external `ggrel` tool, configured by the `.release.sh` hook
    (tests, `make dmg`, the DMG as the release asset). There is no `make release`. The hook
    commits the incremented `BUILD_NUMBER` as its own commit and never amends.
- **Tests never open on-screen windows or Finder windows** and never call `makeKeyAndOrderFront`,
  `NSApp.run` or `NSWorkspace.open`. All logic is pure and testable without a window (§13).
- **KISS:** no extra abstraction layers, protocols-for-testing or config systems beyond what this
  spec names. Plain structs, enums, final classes and free functions.
- **Git:** commit directly to `master`. Write a verbose commit message per completed step (summary
  line plus a body covering what, why, how, files, trade-offs and testing). Suggest a semver bump
  after each step.
- `.gitignore` must stay macOS-aware (it already is; keep `.DS_Store`, `build/`, `.build/`, etc.).
- **Error reasons:** every `<reason>` in a message is ncdu's wording for the errno
  (`Format.errorString`): EACCES/EPERM `Access denied`, ENOENT `No such file or directory`,
  ENOTDIR `Not a directory`, EISDIR `Is a directory`, ENAMETOOLONG `Filename too long`, ELOOP
  `Symlink loop`, EIO `I/O error`, ENOMEM `Out of memory`, ENOSPC `No space left on device`,
  EDQUOT `Disk quota exceeded`, EBUSY/ETXTBSY `File is busy`, ENOTEMPTY `Directory not empty`,
  EFBIG `File too big`, EROFS `Read-only filesystem`, EMFILE `Process file descriptor limit
  exceeded`, ENFILE `System file descriptor limit exceeded`; any other errno → `strerror(3)`.

## 3. Architecture and source layout

Data flows in one direction. Pure logic produces a `Screen`, a character grid of styled cells,
and a single AppKit view draws it. Key presses become a `Key` value and go to a pure
`handle(key)` on the session state, which returns an `Effect` that the controller carries out
(scan, delete, open Terminal, close the window).

```
Sources/App/
  Main.swift            @main: parse args → headless export path OR start NSApplication
  AppConfig.swift       bundle metadata (exists; extended in S0)
  AppDelegate.swift     app lifecycle, menus, open panel, window list, Dock-drop
  Options.swift         Options struct, defaults, arg parser, config-file loader, help/version text
  Model.swift           Node, EType, Ext, InodeKey; totals/hardlink accounting (§4)
  Format.swift          size / number / percent / mtime / mode formatting, natsort, shorten, wcwidth
  Exclude.swift         exclude-pattern parsing and matching (§6)
  Scanner.swift         filesystem walk (single- and multi-threaded), progress counters, cancel
  JSONExport.swift      model → ncdu JSON writer
  Headless.swift        `-o` without GUI: scan/import → export, console progress (§12.1 step 3)
  JSONImport.swift      streaming ncdu JSON reader → model
  Screen.swift          Screen grid, Cell, Style, Box/tab helpers, Theme palettes
  Browser.swift         BrowserState: listing, sorting, cursor, views; renderBrowser()
  Overlays.swift        help/info/quit/message/delete/scan/refresh rendering + key handling
  Session.swift         per-window state machine: Mode, handle(Key) -> Effect, deletion engine
  GridView.swift        NSView: draws a Screen, converts NSEvent → Key, mouse niceties
  WindowController.swift owns Session + GridView, runs effects, timers, background work
Tests/AppTests/
  TestMain.swift        runner (discovers suites listed in it)
  TestSupport.swift     expect(), fixtures (temp dir trees), in-memory tree builders
  <Area>Tests.swift     one file per source file above
scripts/make_fixture.sh deterministic on-disk fixture tree for parity checks (§13.3)
scripts/parity.sh       runs the §13.3 diff: `scripts/parity.sh [scan flags]`, exit 0 = identical
scripts/screen_parity.sh compares rendered screens with ncdu's (ncdu in a detached tmux session)
scripts/generate_icon.swift draws Resources/AppIcon.png (§12.8); `swiftc` it and run it offscreen
```

Threading: the scanner and deleter run on a background `Thread`. They report progress through
`os_unfair_lock`-protected counters. The UI samples those counters on a `Timer` (100 ms, or 2 s
with `-q`) and re-renders. The model is mutated only by the scan thread while scanning, and only
on the main thread otherwise.

## 4. Data model and size accounting

### 4.1 Node

```swift
enum EType { case dir, reg, nonreg, link, err, pattern, otherfs, kernfs }
// link   = non-directory with st_nlink > 1 (a hard-linked file)
// nonreg = not a regular file and not a dir (symlink, socket, fifo, device)
// err    = lstat failed or name too long (entry recorded, no stats)
// pattern/otherfs/kernfs = excluded "special" entries (no stats, never descended)
// isDirectory(t) := t ∈ {dir, otherfs, kernfs}

struct Ext { var mtime: UInt64?; var uid: UInt32?; var gid: UInt32?; var mode: UInt16? }

final class Node {
  var name: String            // one path component; the root holds the absolute path
  weak var parent: Node?
  var etype: EType
  var children: [Node]        // only for .dir; kept in readdir order
  var ownBlocks: UInt64       // st_blocks (512-byte units) of the entry itself
  var ownSize: UInt64         // st_size of the entry itself
  var blocks: UInt64          // cumulative, see 4.2 (== own for non-dirs)
  var size: UInt64            // cumulative apparent size
  var sharedBlocks: UInt64, sharedSize: UInt64   // dirs only
  var items: UInt64           // dirs: number of descendants (saturating)
  var err: Bool, suberr: Bool // dirs: read error here / below
  var dev: UInt64             // dirs: st_dev
  var ino: UInt64, nlink: UInt32                 // links only
  var ext: Ext?               // own values, only when extended mode (-e) recorded them
  var latestMtime: UInt64?    // own mtime, or for dirs the latest in the subtree (display/sort)
}
```

- Disk usage in bytes = `blocks * 512` (saturating). Apparent size = `size`.
- All sums saturate at `UInt64.max` (ncdu clips; we saturate, see §15).

### 4.2 Totals (`recomputeTotals(root)`, which is also run after delete/refresh/import)

ncdu 2 semantics, re-implemented as one post-order pass plus a hard-link pass:

1. For every dir `d`: `d.blocks = d.ownBlocks + Σ child contributions`, and likewise for `size`.
   - `dir`, `reg`, `nonreg` children contribute their cumulative `blocks`/`size`.
   - `link` children contribute **0** here (added in step 3).
   - `err`, `pattern`, `otherfs`, `kernfs` contribute **0**.
2. `d.items = Σ over children (1 + child.items)` (specials and links count as 1).
   `d.suberr = any child (dir with err||suberr, or etype == .err)`.
   Extended mode: `d.latestMtime = max(own mtime, every child's latestMtime)` (recursive). `ext`
   keeps the entry's own values, which are what JSON export writes.
3. **Hard links.** Group all `link` nodes by `InodeKey(dev of parent dir, ino)`. For each group:
   - `count` = number of nodes in the group.
   - `nl` = `nlink` if every node in the group has the same nlink and `nlink ≥ count`, else `count`.
   - For every ancestor dir `d` of any node in the group (walking `parent` up to the root), let
     `c_d` = how many of the group's nodes are under `d`. Add the inode's `ownBlocks`/`ownSize`
     **once** to `d.blocks`/`d.size`. If `c_d < nl`, also add them to `d.sharedBlocks`/`sharedSize`.
4. A `link` node's own `blocks`/`size` stay its own values (shown in its row).

Unique size (for the `u` column and the info box) = `max(0, total − shared)`.

### 4.3 Flag character (column 0 of a row), first rule that applies

| Condition | Flag |
|---|---|
| `dir` with `err` | `!` |
| `dir` with `suberr` | `.` |
| `dir` with no children | `e` |
| `link` | `H` |
| `pattern` | `<` |
| `otherfs` | `>` |
| `kernfs` | `^` |
| `nonreg` | `@` |
| anything else (incl. `err` files) | blank |

## 5. Scanner

Input: the root path after `realpath(3)` (fall back to the given string if realpath fails), plus
`Options`. Output: the root `Node`. Then `recomputeTotals` runs (during that phase the UI shows a
"Finalizing / Counting hardlinks..." box).

Root: `stat` (following symlinks). If it fails or isn't a directory →
`Error opening directory: <reason>.`. Root `dev` = its `st_dev`.

For each directory, open it with `open(O_RDONLY|O_DIRECTORY|O_NOFOLLOW)`, read **all** names with
`readdir` (skipping `.`/`..`), keep the fd while processing entries, close it after. Process each
name in readdir order exactly like this:

1. If the name is longer than 4095 bytes → add `err` special.
2. Exclude-pattern match (§6). A "match regardless of type" result → add `pattern` special
   **without** calling `stat`.
3. `fstatat(dirfd, name, AT_SYMLINK_NOFOLLOW)`. On failure → add `err` special.
4. With `-L` and the entry is a symlink: `fstatat` again following links. If that works and the
   target **is not a directory**, use the followed stat. If that makes it a `link` on a different
   dev than the current dir, treat it as `reg` with nlink 1.
5. With `-x` and `st_dev != current dir's dev` → add `otherfs` special.
6. Classify: `S_ISDIR` → dir; else `nlink > 1` → link; else `!S_ISREG` → nonreg; else reg.
   A non-dir becomes a node with its stats. Done.
7. Dir that matched a dir-only pattern → `pattern` special.
8. Open the subdirectory. If that fails → dir node with `err = true` (its own stats still count),
   not descended.
9. `--exclude-caches` and the dir has a `CACHEDIR.TAG` whose first 43 bytes are exactly
   `Signature: 8a477f597d28d172789f06886806bc55` → `pattern` special.
10. Otherwise add a dir node and descend (depth-first; recursion depth = path depth).

`readdir` failing part-way → the current dir gets `err = true`.
Extended mode (`-e`): store `mtime` (seconds), `uid`, `gid` and `mode & 0xFFFF` in `Ext` for every
stat'ed node.

**Progress counters** (lock-protected, read by the UI): `files` (entries seen, including
specials), `bytes` (running sum of `blocks*512`, divided by `nlink` for links),
`currentPath` per thread, `lastError` (path of the last unreadable directory).
**Cancel:** an atomic flag checked before each entry. A cancelled scan returns nothing (the window
closes, or a refresh keeps its old data).

**Threads (`-t N`, `0` = CPU count, default 1):** N workers share a bounded stack of 16 pending
directories. A worker pushes a newly found subdirectory to the shared stack when there's room,
otherwise scans it itself (depth first). A queued directory carries its open file descriptor,
so it isn't looked up again by path. Each directory is read by exactly one worker, which alone
appends to its children, so the tree needs no lock; child *order* may differ from readdir order
when N > 1 (ncdu behaves the same), totals never do. The progress shows one line per worker
(`(waiting)` when idle). Cancelling stops every worker at its next entry and closes the queued
descriptors. N is ncdu's u8 (0–255); `0` means one worker per CPU.

**macOS specifics:** firmlinks and directory hard links are not detected (same as ncdu 2: they are
scanned and counted again). Paths that need Full Disk Access fail with `EPERM` and get the `!`
flag. `--exclude-kernfs` is rejected (§7).

## 6. Exclude patterns

Sources: every `--exclude PATTERN`, and every line of every `-X FILE` (one pattern per line, empty
lines ignored). Semantics are ncdu ≥ 2.2 (rsync-like):

- Split the pattern on `/` into components; leading `/`s are removed.
- **Leading `/` → anchored** to the filesystem root, matched against the absolute path one
  component per directory level. **No leading `/` → unanchored**: tried at every directory
  level, and a multi-component pattern like `sub*/bar` can match starting at any depth.
- **Trailing `/` → directory only**: it excludes only directories.
- A component matches a name with `fnmatch(3)` (flags 0) and never crosses a `/`. A component
  with none of `[`, `*`, `?`, `\` is a literal (exact string compare).
- `match(name)` at a level returns: `nil` (no match), `dirOnly` (excluded only if it's a dir), or
  `always` (excluded). `always` wins over `dirOnly`.
- Entering directory `name` builds the next level's pattern set: anchored patterns whose current
  component matches `name` advance to their next component, and all unanchored patterns are
  tried again from their first component.
- The starting level for a scan root `/a/b` = the root level advanced through `a`, then `b`.

Required test vectors (patterns `/foo/bar`, `/foo/qoo/`, `/foo/qoo`, `/f??/xyz`, `/f??/xyz/`,
`/*o/somefile`, `/a??/okay`, `/roo?`, `/root/`, `excluded`, `somefile/`, `o*y/not[o]kay`):

| Level (absolute path) | name → result |
|---|---|
| `/` | `a`→nil, `excluded`→always, `somefile`→dirOnly, `root`→always |
| `/foo` (and `/foo/`) | `root`→nil, `bar`→always, `qoo`→always, `xyz`→always, `okay`→nil, `somefile`→always |
| `/foo/okay` | `bar`→nil, `xyz`→nil, `notokay`→always |
| `/somedir/somewhere` | `a`→nil, `excluded`→always, `root`→nil, `okay`→nil |
| `/somedir/somewhere/okay` | `excluded`→always, `okay`→nil, `notokay`→always |

## 7. Options, config file, command line

### 7.1 Sources and precedence

1. Defaults (table below).
2. Unless `--ignore-config` appears anywhere on the command line: `/etc/mcdu.conf`, then
   `$XDG_CONFIG_HOME/mcdu/config` (or `~/.config/mcdu/config` if `XDG_CONFIG_HOME` is unset).
   A missing file is silently skipped. A file that exists but can't be read is fatal:
   `Error opening <path>: <reason>\nRun with --ignore-config to skip reading config files.`
3. Command-line arguments.

**Config file format:** one option per line (an option and its value may share the line,
separated by whitespace or `=`). Lines are trimmed; empty lines and lines starting with `#` are
ignored. A leading `@` suppresses errors for that line. `~/` at the start of a value is expanded.
An unknown option is fatal:
`Unrecognized option in config file '<path>': <opt>.\nRun with --ignore-config to skip reading config files.`

**Arg syntax:** getopt_long style. Short flags can be grouped (`-xe`, `-rr`, `-1xo file`), a
short flag's value can be attached (`-ofile`) or separate, long options take `--opt value` or
`--opt=value`. `--` ends option parsing. At most one positional directory. Arguments starting
with `-psn_` (old Finder launch noise) are ignored.

### 7.2 Option table (defaults as in ncdu 2.9.2 source)

| Option(s) | Effect | Default |
|---|---|---|
| `-h`, `-?`, `--help` | print help to stdout, exit 0 (headless) | |
| `-v`, `-V`, `--version` | print `mcdu <version>`, exit 0 | |
| `-f FILE` | import JSON (`-` = stdin); once only | |
| `-o FILE` | export JSON instead of browsing (`-` = stdout); once only | |
| `-O FILE`, `-c`/`--compress`/`--no-compress`, `--compress-level N`, `--export-block-size N` | **not supported**: fatal `mcdu: <opt> is not supported (binary/zstd export).` | |
| `-e`/`--extended`, `--no-extended` | record uid/gid/mode/mtime | off |
| `--ignore-config` | skip config files | |
| `-x`/`--one-file-system`, `--cross-file-system` | stay on the root's filesystem | cross |
| `--exclude PATTERN` | add pattern (repeatable) | |
| `-X`/`--exclude-from FILE` | add patterns from file | |
| `--exclude-caches`, `--include-caches` | skip CACHEDIR.TAG dirs | include |
| `-L`/`--follow-symlinks`, `--no-follow-symlinks` | §5 step 4 | off |
| `--exclude-kernfs` | fatal: `The --exclude-kernfs flag is currently only supported on Linux.` | |
| `--include-kernfs` | accepted, no-op | |
| `-t`/`--threads N` | scan threads (0 = CPU count) | 1 |
| `-0`, `-1`, `-2` | scan feedback in headless export (§12.4); `-2` treated as `-1` | auto |
| `-q`/`--slow-ui-updates`, `--fast-ui-updates` | UI refresh 2 s / 100 ms | 100 ms |
| `--enable-shell`/`--disable-shell` | `b` key | on (off when imported) |
| `--enable-delete`/`--disable-delete` | `d` key | on (off when imported) |
| `--enable-refresh`/`--disable-refresh` | `r` key | on (off when imported) |
| `-r` | once: disable delete; given again (while delete is already disabled): also disable shell | |
| `--si`, `--no-si` | base-10 units | off |
| `--disk-usage`, `--apparent-size` | size shown | disk usage |
| `--show-hidden`, `--hide-hidden` | show dotfiles / `~` files / excluded | show |
| `--show-itemcount`, `--hide-itemcount` | item count column | hide |
| `--show-mtime`, `--hide-mtime` | mtime column (only with `-e`) | hide |
| `--show-graph`, `--hide-graph` | bar | **show** |
| `--show-percent`, `--hide-percent` | percent | **hide** |
| `--graph-style hash\|half-block\|eighth-block` (also `eigth-block`) | bar glyphs | hash |
| `--shared-column off\|shared\|unique` | shared column | shared |
| `--sort COL[-asc\|-desc]`, COL ∈ `disk-usage, name, apparent-size, itemcount, mtime` | default sort; without a suffix: name→asc, mtime→asc, others→desc | disk-usage desc |
| `--enable-natsort`, `--disable-natsort` | natural name sort | on |
| `--group-directories-first`, `--no-group-directories-first` | dirs first | off |
| `--confirm-quit`, `--no-confirm-quit` | ask before quitting | off |
| `--confirm-delete`, `--no-confirm-delete` | ask before deleting | on |
| `--delete-command CMD` | run `/bin/sh -c 'CMD "$NCDU_DELETE_PATH"'` instead of the built-in delete (§11.6) | empty |
| `--color classic-blue-cyan\|classic-blue\|total-commander\|dark-mode` | colour theme from ClassicCommander (§9.4). ncdu's `off`/`dark`/`dark-bg` are accepted (so ncdu-style configs still load) and select the default | classic-blue-cyan |
| *mcdu-only* `--terminal-app NAME` | app opened by `b` (§12.3) | `Terminal` |

Errors: `Unrecognized option '<opt>'.`, `Multiple directories given, see mcdu -h for help.`,
`The -o flag can only be given once.`, `The -f flag can only be given once.`,
`Unknown --sort option: <v>.` (likewise `Unknown --graph-style option: <v>.`,
`Unknown --shared-column option: <v>.`, `Unknown --color option: <v>.`),
`Invalid number of --threads: <v>.` (the value must fit ncdu's u8: 0–255), `Option '<opt>' requires an argument.`,
`Option '<opt>' does not take an argument.` (for `--flag=value`), and for `-X`:
`Error reading excludes from <file>: <reason>.` Options valid only on the command line (`-h -v -f -o`) are
`Unrecognized option` in a config file. If `-h`/`-v` appears, parsing stops there and the action
wins over any later error.
Launched from a terminal, errors go to stderr with exit code 1. Launched from the GUI, the same
text appears in an `NSAlert`, then the app quits (or, for an Open… failure, the window closes).

`--help` output: the same groups and wording as `ncdu --help` (Mode selection / Scan options /
Interface options), with `ncdu` replaced by `mcdu`, unsupported options left out, and
`--terminal-app` added. Pin it with a golden test.

## 8. JSON export / import (ncdu format 1.2)

### 8.1 Export (model → file)

mcdu always scans into memory first, then writes (ncdu streams). Format, byte-for-byte in this
key order:

```
[1,2,{"progname":"mcdu","progver":"<VERSION>","timestamp":<unix secs>},
[{"name":"<root abs path>","asize":N,"dsize":N,"dev":N}<children>]]\n
```

- Every child is written on its own line: `,\n` + item. A dir is `[{info}<children>]`, any other
  entry is `{info}`.
- Info keys in order, each written **only when it applies**:
  - `name`
  - `asize` if ownSize > 0
  - `dsize` (= ownBlocks*512) if > 0
  - `dev` for dirs whose dev differs from the parent's (always for the root)
  - `ino`,`hlnkc`:true,`nlink` for links
  - `notreg`:true for nonreg
  - extended only: `uid`,`gid`,`mode`,`mtime`
- `read_error`:true is appended to a dir's info object when `err` is set.
- Specials: `err` → `{"name":"x","read_error":true}`; `pattern`/`otherfs`/`kernfs` →
  `{"name":"x","excluded":"pattern|otherfs|kernfs"}`. An excluded *directory* (`otherfs`,
  `kernfs`) is wrapped: `[{"name":"x","excluded":"otherfs"}]`.
- String escaping: bytes ≥ 0x20 except `"`, `\`, 0x7F are written raw. `\n \r \b \t \f \\ \"`
  use short escapes; any other control byte is written as `\u00XX` (lowercase hex).
- Written through a 64 KiB buffered `FileHandle`. A write error is fatal:
  `Error writing to file: <reason>.`.

### 8.2 Import (file → model)

A port of ncdu's own parser (`json_import.zig`), so the same files are accepted and rejected with
the same messages:

- **Opening** (`-f FILE`, `-` = stdin): open failure → `Error reading file '<f>': <reason>.`. The
  first 8 bytes are read up front; fewer → `... : Unexpected end of file.`. A binary export
  (signature `\xBFncduEX1`) or a zstd stream (`28 B5 2F FD`) → `... : binary and zstd-compressed
  exports are not supported.` (§15 deviation 2).
- **Streaming byte parser** (128 KiB buffer, no `JSONSerialization`): any whitespace, any key
  order, unknown keys and values of any kind skipped. Strings: all JSON escapes incl. `\uXXXX` and
  surrogate pairs; raw bytes ≥ 0x20 (also 0x7F) taken as they are; keys are cut at 32 bytes,
  `excluded` values at 32 bytes, names at 32 KiB.
- **Document:** `[major, minor, {metadata}, root, ...]`. Major must be 1, minor is ignored,
  metadata is skipped, extra elements after the root are skipped, then only whitespace may follow.
- **Items:** a directory is `[{info}, children...]`, anything else `{info}`; the root must be a
  directory. Keys are applied in file order on a state that starts as dir/reg with the parent's
  `dev`:
  `asize` → ownSize; `dsize` → ownBlocks = dsize >> 9 (rounded down); `dev`; `ino`;
  `hlnkc: true` → link; `nlink` (≤ 2³¹−1) → nlink, and a non-dir with nlink > 1 becomes a link;
  `notreg: true` → nonreg; `read_error: true` → `err` on a dir, `err` special otherwise;
  `excluded`: `otherfs`/`othfs` → otherfs, `kernfs` → kernfs, anything else (incl. old
  `frmlnk`) → pattern; `uid`/`gid` (u32), `mode` (u16), `mtime` (u64, a fractional part is
  dropped). A link without `nlink` keeps 0 (the totals then use the number of links found, §4.2).
  Extended fields are kept only with `-e` and only when at least one was present.
- An excluded/special item written as an array must not have children.
- Then `recomputeTotals`. Imported sessions: header tag `[imported]`, and delete/refresh/shell
  are disabled unless explicitly enabled (§7.2).
- **Parse errors:** `Error importing file on line L:C: <reason>.` where L counts newlines between
  tokens and C is the number of bytes read on that line + 1 (ncdu's counters). Reasons:
  `expected array`, `expected number`, `incompatible major format version`,
  `expected array element`, `expected object`, `expected object or array`,
  `parent item must be a directory`, `missing "name" field`, `duplicate key`,
  `too long file name`, `trailing garbage`, `unexpected contents in an excluded directory`,
  `integer out of range`, `expected boolean`, `expected string`, `invalid JSON`,
  `invalid escape sequence`, `invalid hex digit`, `invalid character in string`,
  `Unexpected low surrogate`, `Invalid low surrogate`, `not a file` (read hits a directory),
  `I/O error`.

## 9. Screen model, rendering primitives, themes

### 9.1 Screen

`struct Screen { rows, cols: Int; cells: [Cell] }` with `struct Cell { text: String; style: Style; wide: Bool }`.
`text` is one grapheme cluster, `""` for the right half of a wide character.
Writes follow curses' `waddch` rules, because ncdu's narrow screens depend on them: a character
that doesn't fit on its row continues at column 0 of the next row. The **bottom row** can't wrap:
once a character fills its last cell the cursor stays there and the rest of that write call is
dropped, so each later call overwrites the last cell with its first character (ncdu's footer at
60 columns ends in `I<first digit of the item count>`). `hline` clips and doesn't move the cursor. A `move` outside the screen is refused and the cursor
stays where it was (curses' `wmove` returns ERR), so a box too big for the screen draws its
title and text in the odd places ncdu does.
Every renderer is a pure function `(state, rows, cols) -> Screen`.
`Screen.lines` (plain text, trailing spaces kept) is what golden tests compare.

Primitives (same names as ncdu's so the tables below map 1:1): `move(r,c)`, `addstr`, `addch`,
`hline(ch, n)`, `style(s)`, `addsize(bg, v)`, `addnum(bg, v)`, `box(height, width, title)`,
`box.tab(col, selected, num, label)`, `box.move(r,c)`.

- **Box:** top-left = `(rows/2 − h/2, cols/2 − w/2)` (integer division, clamped at 0). Borders use
  `┌ ┐ └ ┘ ─ │` in style `border`, the inside is filled with spaces, and ` <title> ` (style `box_title`) is written
  at box column 3 of the top border. A box with width < 6 or height < 3 draws nothing.
- **Tab:** at `(0, col)` writes digit `num` (style key), `:`, and the label. A selected tab uses
  the header background (`key_hd`/`hd`).
- **Width:** each Unicode scalar takes `wcwidth()` columns (negative counts as 0). Call
  `setlocale(LC_CTYPE, "UTF-8")` once at startup. Control bytes 0x00–0x1F/0x7F in names are
  shown as `\xHH`.
- **`shorten(s, maxWidth)`:** ncdu's middle-ellipsis. If `maxWidth < 4` → `...`. If `s` fits,
  return it unchanged. Otherwise keep a prefix of width ≤ `(maxWidth−1)/2 − 1`, then `...`, then
  the shortest suffix such that `prefix + 3 + suffix ≤ maxWidth`. Required vectors:
  `("abcde",3)→"..."`, `("abcde",5)→"abcde"`, `("abcde",4)→"...e"`,
  `("abcdefgh",6)→"a...gh"`, `("abcdefgh",7)→"ab...gh"`,
  `("ＡＢＣＤＥＦＧＨ",16)→same`, `(…,7)→"Ａ...Ｈ"`, `(…,8)→"Ａ...Ｈ"`, `(…,9)→"Ａ...ＧＨ"`,
  `(…,15)→"ＡＢＣ...ＦＧＨ"`.

### 9.2 Number formatting

- **`fmt5dec(n)`** (0 ≤ n ≤ 9999, tenths) → 5 chars `"%3d.%1d"` right-aligned
  (`0→"  0.0"`, `9999→"999.9"`).
- **`fmtSize(v)`** → 5-char number + unit. The thresholds come from ncdu and apply rounding:

  | base 2 (default) | | base 10 (`--si`) | |
  |---|---|---|---|
  | v < 1000 | `fmt5dec(v*10)` + `"   B"` | v < 1000 | `fmt5dec(v*10)` + `"  B"` |
  | v < 1023949 | `/1024` → `" KiB"` | v < 999950 | `/1000` → `" kB"` |
  | v < 1048523572 | `/2^20` → `" MiB"` | v < 999950000 | `" MB"` |
  | v < 1073688136909 | `" GiB"` | v < 999950000000 | `" GB"` |
  | v < 1099456652194612 | `" TiB"` | v < 999950000000000 | `" TB"` |
  | v < 1125843611847281869 | `" PiB"` | v < 999950000000000000 | `" PB"` |
  | else | `" EiB"` | else | `" EB"` |

  Each value is computed as `fmt5dec((v*10 + div/2) / div)`, using 128-bit or overflow-safe
  arithmetic. Required vectors (base 2): `0→"  0.0   B"`, `999→"999.0   B"`, `1000→"  1.0 KiB"`,
  `1024→"  1.0 KiB"`, `102400→"100.0 KiB"`, `1023898→"999.9 KiB"`, `1023949→"  1.0 MiB"`,
  `1048523571→"999.9 MiB"`, `1048523572→"  1.0 GiB"`, `UInt64.max→" 16.0 EiB"`.
  (Base 10): `0→"  0.0  B"`, `1049→"  1.0 kB"`, `1050→"  1.1 kB"`, `999949→"999.9 kB"`,
  `999950→"  1.0 MB"`, `999999999→"  1.0 GB"`, `UInt64.max→" 18.4 EB"`.
  Width: 9 characters (base 2) or 8 (SI).
- **`addnum(v)`**: decimal with a thousands separator every 3 digits. The separator comes from
  `Locale.current.groupingSeparator` (`,` if empty). Tests inject `,`.
- **Percent:** `fmt5dec(min(1000, (num*1000 + den/2) / max(1, den)))` + `%`. If `num > 2^54`,
  shift both right by 10 first.
- **mtime:** `strftime("%Y-%m-%d %H:%M:%S %z", localtime)` (25 chars). If the item has no
  mtime → `"                 no mtime"`.
- **Mode:** 10 chars like `ls -l`: the type char (`d - l p s c b ?`), `rwx` triplets, `s` for
  setuid/setgid with x (ncdu shows `s` even without x), and `t`/`T` for sticky (`t` on dirs).

### 9.3 Styles

ncdu's 17 styles: `default, bold, bold_hd, box_title, hd, sel, num, num_hd, num_sel, key,
key_hd, dir, dir_sel, flag, flag_sel, graph, graph_sel`, plus the mcdu style `border`, used for a
box's border glyphs (ncdu draws them in `default`). A *background context* `Bg ∈ {default,
hd, sel}` maps a foreground role to a style: on `hd`, default→hd, key→key_hd, num→num_hd; on
`sel`, default→sel, num→num_sel, dir→dir_sel, flag→flag_sel, graph→graph_sel.

### 9.4 Themes (`--color`), taken from ClassicCommander

mcdu's colours come from **ClassicCommander** (`~/dev/ClassicCommander`). The reference is
`Sources/App/Core/Theme.swift` and `docs/themes/*.json` in that repo. The default is
ClassicCommander's default scheme, **Classic Blue (cyan cursor)** (`Theme.standard` =
`classicBlueCyan`). ncdu's own colour schemes (`off` / `dark` / `dark-bg`) are not used.

**Theme slots** (the subset of ClassicCommander's `ThemeSlot`s that mcdu uses) and the four
built-in presets, copied verbatim:

| slot | classic-blue-cyan (default) | classic-blue | total-commander | dark-mode |
|---|---|---|---|---|
| text | `#FFFFFF` | `#FFFFFF` | `#000000` | `#E6E6E6` |
| directoryText | `#FFFFFF` | `#FFFFFF` | `#000000` | `#8CC4FF` |
| background | `#0000A8` | `#0000A8` | `#FFFFFF` | `#1C1C1E` |
| cursorBackground | `#00A8A8` | `#FFFFFF` | `#D6D7DC` | `#0A63E0` |
| cursorText | `#000000` | `#000000` | `#071C95` | `#FFFFFF` |
| chrome | `#F4F4F4` | `#F4F4F4` | `#F4F4F4` | `#242426` |
| chromeText | `#000000` | `#000000` | `#000000` | `#E0E0E0` |
| lines | `#E5E5E5` | `#9E9E9E` | `#AAABBC` | `#3C3C40` |
| markText | `#FFFF55` | `#FFFF55` | `#FF0000` | `#FFC94D` |
| markOnCursorText | `#FFFF55` | `#FFFF55`* | `#FF0000` | `#FFF0B0` |
| accent | `#0A63E0` | `#0A63E0` | `#0A63E0` | `#0A63E0` |

\* classic-blue has no explicit markOnCursorText. As in ClassicCommander's `Theme.make`, it is
`markText.readable(on: cursorBackground)`, so it is computed, not hard-coded.

**`readable(on:minimum:)`** is ported exactly from ClassicCommander's `RGBColor`, together with
its WCAG `luminance` and `contrast`. While the contrast is below `minimum` (3), mix the colour
5 % more toward black (if the background's luminance > 0.5) or white (otherwise), up to 100 %.

**Mapping ncdu styles → theme slots.** Attributes (bold) stay as in ncdu's `dark` scheme; the
colours come from the theme:

| ncdu style | fg | bg | bold |
|---|---|---|---|
| default | text | background | |
| bold | text | background | ✓ |
| box_title | text | background | ✓ |
| border *(mcdu: box-drawing glyphs of boxes)* | lines | background | |
| hd | chromeText | chrome | |
| bold_hd | chromeText | chrome | ✓ |
| num_hd | chromeText | chrome | ✓ |
| key_hd | accent.readable(on: chrome) | chrome | ✓ |
| sel | cursorText | cursorBackground | ✓ |
| num_sel | cursorText | cursorBackground | ✓ |
| dir_sel | cursorText | cursorBackground | ✓ |
| graph_sel | cursorText | cursorBackground | |
| flag_sel | markOnCursorText | cursorBackground | |
| num | text | background | ✓ |
| key | markText | background | ✓ |
| dir | directoryText | background | ✓ |
| flag | markText | background | |
| graph | lines | background | |

Resolved default (classic-blue-cyan), used by the theme golden test:
default `#FFFFFF/#0000A8`; header and footer `#000000/#F4F4F4`, with `?` and `*` labels
`#0A63E0`; cursor row `#000000/#00A8A8` bold, with flags on it `#FFFF55`; dirs white bold; keys
and flags `#FFFF55`; graph and box borders `#E5E5E5`.

Rules:
- The window background (including any area outside the cell grid) is filled with `background`.
- Light or dark comes from the theme, not from macOS (same rule as ClassicCommander): the window
  appearance is `.aqua` when `chrome` luminance > 0.4, else `.darkAqua`. It is set on the window
  so the title bar, alerts and panels match the theme.
- Bold = bold font weight only (no "bright colour" substitution).
- Font: `NSFont.monospacedSystemFont(ofSize: 13)`, resizable (§12.2).

## 10. Browser screen

### 10.1 Layout (rows × cols)

- **Row 0** (style hd, filled with spaces):
  `mcdu <VERSION> ~ Use the arrow keys to navigate, press ? for help`, with `?` in key_hd.
  Right-aligned at `cols−10`: `[imported]` if imported, else `[readonly]` if delete is disabled.
- **Row 1:** `cols` × `-`, then at column 3: space, the current dir's path shortened to
  `cols−5` (style dir), space. Example: `--- /Users/me/Downloads ------------`.
- **Rows 2 … rows−2:** the listing (`numrows = rows − 3`).
- **Row rows−1** (style hd, filled with spaces):
  `M` + `Total disk usage: ` + size + `  ` + `N` + `Apparent size: ` + size + `   Items: ` +
  addnum(items), all for the **current** directory. `M` is `*` when disk usage is the displayed
  size, else space. `N` is `*` when apparent size is displayed, else space. The active label uses
  bold_hd.
- In the app window one more row follows below: the button bar with the disk line (§12.7). The
  ncdu screen above uses `rows − 1` rows, so everything in §10 and §11 applies to that
  height (overlays are centred in it).

### 10.2 Listing contents

- The first item is the **parent row `/..`** whenever the current dir isn't the root.
- Then the current dir's children, except, when hidden files are hidden, those that are
  `pattern`/`otherfs`/`kernfs` **or** whose name starts with `.` **or** ends with `~`.
- `maxBlocks`/`maxSize` = the largest child value (over *all* children, including hidden ones),
  minimum 1. `hasShared` = some visible dir child has `sharedBlocks > 0 || sharedSize > 0`.

### 10.3 Row anatomy (column `c` starts at 0)

| Part | Rule |
|---|---|
| flag | flag char (§4.3) at `c` in flag style; `c += 2` |
| size | width `w = si ? 9 : 10`; if `hasShared && sharedColumn != off`, `w += 2 + w`. Write `addsize(displayed)`. Then, if hasShared, shared > 0 and the column is on, write ` S ` (shared) or ` U ` (unique) in flag style, followed by addsize(shared or unique). `c += w`. Parent row: blank. |
| graph/percent | only if (graph or percent) and `c + 20 ≤ cols`. `bar = max(cols/7, 10)`. Write `[`, then `fmt5dec`-percent + `%` if percent (relative to the **current dir's** total), a space if both, the bar if graph, then `]`. `c += 3 + (graph ? bar : 0) + (percent ? 6 : 0) + (both ? 1 : 0)`. Parent row: blank but still advances. |
| bar | `max = maxBlocks` (disk usage shown; values in 512-byte blocks) or `maxSize` (apparent), `num = the item's value` in the same unit. If `max < bar`, multiply both by `bar`. `per = max / bar` (floor). For each of the `bar` cells: `frac = min(8, num*8/per)`, glyph = hash `[' '×8,'#']`, half-block `[' '×4,'▌'×4,'█']`, eighth-block `[' ','▏','▎','▍','▌','▋','▊','▉','█']` indexed by frac; then `num −= per` (saturating). Style graph. |
| items | only if shown and `c + 10 ≤ cols`, dirs only (others: blank but advance). n<1000: `"  %4d"`; <10 000: space + addnum; <100 000: addnum; <999 950: fmt5dec((n+50)/100)+`k`; <999 950 000: fmt5dec((n+50 000)/100 000)+`M`; else `  > 1G`. `c += 7` |
| mtime | only if shown and `c + 37 ≤ cols`: at `c+1` the mtime (§9.2; the parent row uses the current dir's mtime). `c += 27` |
| name | `/` + shortened name for isDirectory types, else space + shortened name, width `cols − c − 1`. Style dir only for `dir`. Parent row: `/..` in dir style. |

The selected row is filled with spaces in `sel` and drawn with `Bg = sel`.

**Golden example** (80×24, defaults: disk usage, graph only, hash style). In-memory tree: root
`/tmp/demo` (own sizes 0) holds dir `big` (own 0) containing file `x.bin` (4096 blocks = 2 MiB,
asize 2 MiB), file `a.bin` (2048 blocks, asize 1 MiB) and the empty dir `empty` (own 0).
Cursor on row 2.

Derivation: `bar = max(80/7, 10) = 11`. Graph values are in blocks: `max = 4096`,
`per = 4096/11 = 372`.
- `big`: before cell k, num = 4096 − 372k ≥ 372 for every k ≤ 10 → 11 × `#`.
- `a.bin`: 2048 − 372k ≥ 372 for k ≤ 4 → 5 × `#`. Cell 5 has num 188 → frac = 188·8/372 = 4 → a
  space in hash style (`▌` in half-block). The remaining cells are spaces.
- `empty`: all spaces, flag `e`.

Columns: flag at 0, size at 2–10, `[` at 12, `]` at 24; the graph advances the column by
3 + 11 = 14 to 26, so the name (its `/` or space) starts at 26.
Items = big(1 + 1) + a.bin(1) + empty(1) = 4.

```
mcdu <VERSION> ~ Use the arrow keys to navigate, press ? for help
--- /tmp/demo -----------------------------------------------------------------
    2.0 MiB [###########] /big
    1.0 MiB [#####      ]  a.bin
e   0.0   B [           ] /empty
```
Last row: `*Total disk usage:   3.0 MiB   Apparent size:   3.0 MiB   Items: 4`.
This exact screen (all 24 lines) is the first golden in `BrowserTests`. Every other golden must
be derived with the rules above and the derivation written in a comment next to it.

### 10.4 Sorting

The parent row is never sorted. The comparator, in order:
1. If dirs-first: `isDirectory(a) != isDirectory(b)` → the directory comes first.
2. By column (descending reverses the comparison, ties fall through):
   `blocks`: blocks, then size. `size`: size, then blocks.
   `items`: items (non-dirs = 0), then blocks, then size.
   `mtime`: an item **with** extended data sorts first (whatever the order), then by mtime.
   Directories use the latest mtime in their subtree (ncdu propagates it while loading), and
   the mtime column shows that value too.
   The sort is stable (ties keep scan order).
3. By name. In descending order compare (b, a). Natural sort = a port of `strnatcmp`
   (sourcefrog/natsort: skips whitespace, compares digit runs left-aligned when one starts with
   `0`, otherwise right-aligned). Without natsort: bytewise compare of the UTF-8 bytes. The
   natsort test list from ncdu's `util.zig` must come out in that order.

Sort keys: `n` (name, default asc), `s` (blocks or size depending on `a`, default desc), `C`
(items, desc), `M` (mtime, desc, only with `-e`). Pressing the active key again flips the order;
switching to another column uses that column's default. `a` switches between disk usage and
apparent size, and switches the sort column between `blocks` and `size` when sorting by size.

### 10.5 Cursor and views

- Each directory path remembers a *view*: `top` row and the selected entry's name (none for the
  parent row). Like ncdu, the current view is saved after **every** browser key. Loading a
  listing (entering a dir, going back, re-sorting, toggling hidden items) restores that dir's
  saved view: the cursor goes to the saved name if it's listed, else to index 0. Going back
  therefore lands on the directory you came from.
- Scrolling: if `cursor < top`, set `top = cursor`. If `cursor ≥ top + numrows`, set
  `top = cursor − numrows + 1`.

### 10.6 Keys (browser mode)

| Key | Action |
|---|---|
| `↑` `k` / `↓` `j` | move cursor (clamped) |
| `Home` / `End` | first / last item |
| `PgUp` / `PgDn` | move by `rows − 3` (clamped) |
| `→` `l` `Enter` | open the selected dir (`dir` only, not otherfs/kernfs). On `/..`, go to the parent. Other entries: nothing |
| `←` `h` `<` `Backspace` | go to the parent (if not at the root) |
| `n` `s` `C` `M` `t` | sort (§10.4); `t` toggles dirs-first |
| `a` | disk usage ⇄ apparent size |
| `g` | cycle graph-only → percent-only → both → none → graph-only |
| `u` | shared column off → shared → unique → off |
| `c` | toggle item counts |
| `m` | toggle mtime column (only with `-e`; otherwise ignored) |
| `e` | toggle hidden/excluded items (reloads the listing) |
| `i` | info overlay for the selected item (nothing on `/..` or an empty list) |
| `r` | refresh the current dir (§11.7), or a message if disabled |
| `b` | open Terminal here (§12.3), or a message if disabled |
| `d` | delete the selected item (§11.6). Empty list: nothing. If deletion is disabled the message shows (also on `/..`); otherwise nothing on `/..`. The cursor afterwards goes to the next row, else the previous one |
| `?` | help overlay |
| `q` | close this window (with confirm-quit: the quit dialog first) |

Disabled-feature messages (message box, §11.4):
- refresh: `Refresh feature disabled.` / `Re-run with --enable-refresh to enable this option.`
  (imported), else `Directory refresh feature disabled.`
- shell: `Shell feature disabled.` / `Re-run with --enable-shell to enable this option.`
- delete: `File deletion is disabled.` / `Re-run with --enable-delete to enable this option.`
  (imported), else `File deletion is disabled.`

## 11. Overlays and dialogs

Overlays draw on top of the browser screen. Key routing: **message box** (any key closes it) →
quit / help / info handler → browser keys.

### 11.1 Help (`?`): box 15×60, title `mcdu help`

Tabs `1:Keys` at column 30, `2:Format` at 39, `3:About` at 50. `Press q to close` at (13,42),
with `q` in key style.
- **Keys:** 10 visible lines from this list (key right-aligned so it ends at column 12, in key
  style, then a space and the description); `-- more --` at (12,25) while it can scroll further:
  `up, k` Move cursor up · `down, j` Move cursor down · `right/enter` Open selected directory ·
  `left, <, h` Open parent directory · `n` Sort by name (ascending/descending) · `s` Sort by size
  (ascending/descending) · `C` Sort by items (ascending/descending) · `M` Sort by mtime (-e flag)
  · `d` Delete selected file or directory · `t` Toggle dirs before files when sorting · `g` Show
  percentage and/or graph · `u` Show/hide hard link shared sizes · `a` Toggle between apparent
  size and disk usage · `c` Toggle display of child item counts · `m` Toggle display of latest
  mtime (-e flag) · `e` Show/hide hidden or excluded files · `i` Show information about selected
  item · `r` Recalculate the current directory · `b` Open Terminal in current directory · `q`
  Quit mcdu.
- **Format:** (2,3) bold `X  [size] [graph] [file or directory]`; (3,4) `The X is only present in
  the following cases:`; from row 5 at column 4, the flag (flag style) + description:
  `!` An error occurred while reading this directory · `.` An error occurred while reading a
  subdirectory · `<` File or directory is excluded from the statistics · `e` Empty directory ·
  `>` Directory was on another filesystem · `@` This is not a file nor a dir (symlink, socket,
  ...) · `^` Excluded Linux pseudo-filesystem · `H` Same file was already counted (hard link).
- **About:** a 5×28 logo at (3..7, 12), where `#` cells use the `sel` style and `.` cells are
  spaces:
  ```
  #######.#####.....##..##..##
  ##.#.##.##........##..##..##
  ##.#.##.##.....######.##..##
  ##.#.##.##.....##..##.##..##
  ##.#.##.#####..######.######
  ```
  (letters m c d u.) At column 43: `MacOS` (row 3), `Disk` (4), `Usage` (5), version in num style
  (7). At (9,11): `Behaviour cloned from ncdu by Yorhel`. At (10,16): `https://dev.yorhel.nl/ncdu`.
  At (11,10): the mcdu repository, `https://github.com/unamatasanatarai/mcdu`. Clicking either
  link opens it in the browser (§12.5).
- Keys: `1` `2` `3` choose a tab. `h`/`←` go to the previous tab, `l`/`→` to the next.
  `j`/space/`↓`/`PgDn` scroll down (Keys tab only, to at most 20−10). `k`/`↑`/`PgUp` scroll up.
  Any other key closes the help. Switching tabs or closing resets the scroll.

### 11.2 Info (`i`): box `rows_i × 60`, title `Item info`

`rows_i = 5 + (links tab ? 8 : 4 + ext?1 + link?1 + (dir ? 1 + (sharedSize>0 ? 2 : 0) + (sharedBlocks>0 ? 2 : 0) : 0))`.
- Link items get tabs `1:Info` at column 41 and `2:Links` at column 50.
- **Info tab**, from row 2, column 3:
  - bold `Name: ` + name shortened to 49 columns.
  - With ext: `Mode: <mode>  UID: <uid, left-aligned 6> GID: <gid, left-aligned 6>`. Without ext:
    `Type: Directory|Other|File|Excluded`.
  - With mtime: `Last modified: <ts>`.
  - `   Disk usage: <size> (<addnum bytes>)`, followed by `     > shared: ` / `     > unique: `
    rows when shared > 0.
  - `Apparent size: …`, same pattern.
  - Dirs: `    Sub items: <addnum>`.
  - Links: `   Link count: <n>`, plus at column 23 `  Inode: <ino>`.
- **Links tab:** every node with the same InodeKey, sorted by path (root excluded from the path),
  `*` marking the current one, a selection highlight, the list scrolling inside `rows_i − 4`, and
  `NNN/total` at (rows_i−2, 4). Keys: ↑↓/j/k/Home/End/PgUp/PgDn (page 5) move the selection;
  `Enter` jumps to that link's directory with the link selected.
- Footer `Press i to close this window` at (rows_i−2, 30), with `i` in key style.
- The timestamp is in `num` style (`            invalid mtime` in default style).
- Keys: `1`/`h`/`←` and `2`/`l`/`→` switch tabs (links only; on other entries these keys
  go to the browser, so `h`/`←` opens the parent). Cursor keys move the **browser**
  cursor (page `rows − 3`) and the info box follows the new selection (closing on `/..`).
  `i`/`q`/`Esc` close (`Esc` is an mcdu addition). Any other key is passed on to the browser handler; the box closes when that
  changes the directory or the hidden filter (`e`), or leaves the cursor on `/..`.

### 11.3 Quit confirm: box 4×22, title `Confirm quit`

At (2,2): `Really quit? (y/N)` with `y` and `N` in key style. `y`/`Y` closes the window; any other
key cancels.

### 11.4 Message: box `(lines+5) × 60`, title `Message`

The text lines from (2,2). `Press any key to continue` at (lines+3, 33). The key that closes it
does nothing else.

### 11.4a Session (step S8)
`Session` holds the browser, the open overlay (`Mode`: browser, help, info, quit) and an optional
message box; `handle(key, rows) -> Effect?` routes as above and saves the browser view after
every key. `Effect` is `close`, `refresh(dir)`, `shell(path)` or `delete(node, next:)`; the window
controller carries them out (S8 only `close`; the rest arrive in S9/S10). `q` closes the window at
once unless `--confirm-quit`. Until S9's progress screen, the window's tree is loaded before the
window opens (a `-f` import or a synchronous scan of the given directory; errors print to stderr
and exit 1 like ncdu); with no directory the S6 sample screen stays.

### 11.5 Scan progress (initial scan and refresh)

The whole window shows an empty screen (default style) with the box on top. Box `(8 + T) ×
(cols−5)`, title `Scanning...`, where `T = min(threads, max(1, rows−10))`.
- (2,2) `Total items: ` + addnum(files). If width > 48: (2,30) `size: ` + addsize(bytes).
- Rows 3…3+T−1 at column 4: each thread's current path shortened to width−6, or `(waiting)`.
- After an error, at (4+T,2): bold `Warning: ` + `error scanning ` + path shortened to width−28;
  at (5+T,3): `some directory sizes may not be correct.`
- At (6+T, width−18): `Press q to abort`. With confirm-quit, after the first `q`, at
  (6+T, width−20): `Press y to confirm`.
- Animation (only when the refresh interval is < 1 s and width > 40): at (6+T,2), "Scanning..."
  types itself out one character per frame over 11 frames, then erases from the end over the next
  11 frames.
- The animation frame starts at 1 (ncdu advances it before its first draw) and cycles 0…21.
- Keys: `q` quits — in mcdu it closes the window (§15 deviation 10), during the first scan and
  during a refresh, exactly where ncdu quits. With confirm-quit, `q` toggles the confirm prompt
  and `y`/`Y` confirms. Any other key clears the prompt.
- Finalizing phase: box 4×(cols−5) titled `Finalizing` with `Counting hardlinks... ` (mcdu
  counts hard links in one pass, so ncdu's `<done> / <total>` counter isn't shown).
- Scan error: box 6×(cols−5) titled `Scan error`, showing `Unable to open directory:` at (2,2),
  the path shortened to width−10 at (3,4), and `Press any key to continue` at (4, width−27).
  After a refresh any key goes back to the browser with the old tree. After a failed first scan
  (ncdu prints the error and exits) any key closes the window.
- The scan runs on a background thread. The window redraws the progress every refresh interval
  (`--update-delay`), and closing the window cancels the scan.

### 11.6 Delete (`d`)

- Confirm box 6×60 titled `Confirm delete` (skipped with `--no-confirm-delete`):
  - (1,2): `Are you sure you want to delete "<name shortened to 21>"`, followed by `?` for a
    non-dir. For a dir, (2,18) adds `and all of its contents?`.
  - With `--delete-command`: `Are you sure you want to run "<cmd shortened to 25>"` and, at (2,4),
    `on "<name shortened to 50>"`.
  - Buttons at row 4: `yes` (column 15), `no` (25), `don't ask me again` (31). The selected one
    uses sel style. **The initial selection is `no`.**
  - Keys: `h`/`←` select the previous button, `l`/`→` the next. `Enter` activates: yes →
    delete; no → cancel; don't ask → turn confirm-delete off for this session and delete. `q`
    cancels, and so does `Esc` (mcdu addition). Other keys do nothing.
- Progress box 6×60 titled `Deleting...` on an empty screen: ncdu's path (the parent without the
  root, `/`, the name: `/big` for a child of the root, `big/x.bin` below it) shortened to 56 at
  (2,2), and `Press q to abort` at (4,41). `q` stops after the current item.
- Deletion runs on a background thread. While it runs only the deletion boxes are drawn (the
  browser isn't touched), and the worker waits for the user's answer to an error box.
- Built-in deletion, depth-first: open each dir, delete its children, then `rmdir`; files use
  `unlink`. After each success, remove the node and subtract its stats from all ancestors.
  A directory that can't be opened is an error (ncdu opens it before deleting its children).
  An `rmdir` that fails with `ENOTEMPTY` when some children could not be deleted is **not** an
  error (it's expected).
- Error box 6×60 titled `Error`: `Error deleting <path shortened to 41>` at (1,2), the reason at
  (2,4), and buttons `abort` (14), `ignore` (23), `ignore all` (33). Initial selection `abort`.
  Keys as in the confirm box (`q` and `Esc` = abort). "ignore all" suppresses error boxes for the rest
  of the window's life, like ncdu's session-wide flag. The error box is drawn on an empty
  screen.
- `--delete-command CMD`: set `NCDU_DELETE_PATH=<abs path>` in the environment and run
  `/bin/sh -c "CMD \"$NCDU_DELETE_PATH\""` with no window, waiting for it to finish.
  Afterwards `lstat` the path: if it's gone, remove the node. If it's still there, replace the
  node with fresh stats (only when the old or the new item isn't a directory), and if it's a
  directory, refresh it (§11.7). A non-zero exit shows a message box:
  `Command returned with error code <n>.` (`signal code <n>` when it was killed;
  `Error running command: <reason>` when it couldn't start). ncdu prints these in the terminal.
- Afterwards: `recomputeTotals`, reload the listing, and select the item that followed the
  deleted one (or the one before it if it was last). If deletion failed, keep the selection on it.

### 11.7 Refresh (`r`)

Rescan the current directory's absolute path into a *new* subtree, using the progress UI from
§11.5. On success, move the new subtree's children and own stats into the old directory node
(so the browser's path stays valid), then `recomputeTotals` and reload the listing with the
saved view. On error, keep the old subtree.

## 12. macOS shell

### 12.1 Launch modes (`Main.swift`)

1. Run `setlocale(LC_CTYPE, "UTF-8")`, then parse options (config + argv).
2. `-h` / `-v` → print and exit (no NSApplication).
3. **Headless export:** if `-o` is given → open/truncate the export file first (an error there
   is reported before any scanning: `Error opening export file: <reason>.`) → scan the directory
   (or import with `-f`) → write the JSON → exit 0. Any error → message + newline on stderr,
   exit 1. Nothing touches `NSApplication`, so no Dock icon appears. Feedback on stderr:
   `-0` silent. `-1` (the default when exporting to a file on a TTY) rewrites, every refresh
   interval, a progress line `<files> files / <size>` plus one `  #<n>: <path shortened to 73>`
   line per thread (`(waiting)` for an idle thread), using ANSI line erase (`ESC[1F ESC[2K` per
   previous line) when stderr is a TTY. `-0` is the default for
   `-o -` or a non-TTY stdout.
4. Otherwise start the GUI: `NSApplication`, activation policy `.regular`, open a window for the
   positional dir, for `-f` (import, read before the window opens), or — when neither was given —
   scan the current directory like ncdu when started from a shell, or show an `NSOpenPanel`
   (directories only, prompt `Scan`) when started from Finder, the Dock or `open` (the parent
   process is launchd, pid 1). Cancel quits the app. A folder dropped on the Dock icon at launch
   opens instead of the panel.
5. Errors before any window (bad options or config, a broken `-f` file) go to stderr with exit 1
   like ncdu when started from a shell; when started from Finder they're shown in an alert, then
   mcdu exits 1.

### 12.2 Window

- One `WindowController` per session. Several windows may be open at once, each a separate scan.
- Title `MacOS disk usage`. Default size 100×30 cells, minimum 60×10 cells. The frame is
  remembered with `setFrameAutosaveName("mcdu.main")`.
- `GridView`: cell width = advance of `M` in the current font; cell height =
  `ceil(ascent + descent + leading)`. `cols = floor(width / cw)`, `rows = floor(height / ch)`.
  Any resize re-renders.
- Drawing, per row, in two passes. (1) Backgrounds: merge neighbouring cells of the same style
  and fill each stretch once. Cell edges are pixel-aligned (`x = round(col * cw)`), so there are
  no anti-aliased seams between neighbours. (2) Glyphs: ASCII text of one style is drawn as one
  string at its first cell. Every other glyph is drawn on its own at its exact cell position, so
  fallback fonts can't shift the columns:
  - box drawing `─ │ ┌ ┐ └ ┘ ├ ┤ ┬ ┴ ┼` is drawn as rectangles (a centre bar of thickness
    `max(1, round(fontSize/13))` reaching each connected cell edge), so lines always join
    (font glyphs leave gaps);
  - block elements `▏ ▎ ▍ ▌ ▋ ▊ ▉ █` are drawn as left-aligned rectangles of n/8 of the cell
    width;
  - any other non-ASCII glyph is centred in its 1- or 2-cell span.
- Font size: View menu Bigger (⌘+), Smaller (⌘−), Actual Size (⌘0). Range 9–28 pt, stored in
  `UserDefaults` key `fontSize`, applied to every open window. The window keeps its size; the
  grid gains or loses rows and columns.
- Only the first window uses the frame autosave name; later windows cascade from the frontmost.
- Closing the window (⌘W, red button, `q`, quit dialog) cancels any running scan or delete
  first. Deletion stops after the current item.
- `applicationShouldTerminateAfterLastWindowClosed` → `true`.

### 12.3 Shell key `b`

Instead of a subshell (a window has no TTY), open the current directory in the terminal app:
`/usr/bin/open -a <terminal-app> <dir>`, default `Terminal`. If that fails, show a message box:
`Unable to open <app>: <reason>`, where the reason is `open exited with code <n>`,
`open was stopped by signal <n>`, or the error from starting it. Disabled by `-rr`, `--disable-shell`, or when imported.

### 12.4 Key translation (`GridView.keyDown`)

Events with ⌘ go to the menu. Events with ⌃ or ⌥ are ignored (ncdu doesn't use them).
Mapping: arrows → up/down/left/right; Return/keypad Enter → `enter`; Delete (backspace) →
`backspace`; Escape → `escape` (closes help, quit and message boxes like any "other key", and also the
info box and the delete confirm/error boxes; no-op in the browser);
PageUp/PageDown/Home/End → page/home/end; otherwise the first character of `characters`.

### 12.5 Mouse (mcdu additions; keyboard behaviour unchanged)

With no overlay open: a single click on a listing row selects it, a double click acts like
`Enter`, and the scroll wheel moves the cursor one row per line of scroll delta. The scroll wheel
is ignored while an overlay, task screen or message box is shown. Clicks on an open box
(positions as drawn, the box centred in the ncdu screen's rows):
- confirm delete and delete error: a click on a button label selects it and acts like `Enter`;
- confirm quit: a click on `y` or `N` acts like that key;
- help and item info: a click on a tab (`<num>:<label>` on the top border) acts like its number;
- anywhere else inside a box does nothing; a click outside the box acts like `Esc` (closing help,
  info, quit and the confirm box), except in the delete error box, where it does nothing;
- a message box closes on any click; the scan and deleting screens ignore clicks. A click saves the view like a
key does, so a double click that enters a directory comes back to the clicked row. A trackpad's
point deltas count in cell heights, with the remainder carried to the next event.
A click on a button-bar button acts like its key (§12.7), with nothing open on top. In the help's
About tab, a click on a URL opens it in the default browser (`NSWorkspace.open`).

### 12.7 Button bar and disk line (mcdu addition)

The window's last row, below ncdu's footer, is a Midnight/Total Commander style bar in `hd`
style (filled with spaces):
- From column 0, one button per key: the key in `key_hd`, then ` <label> ` in `sel` style, then
  one `hd` space: `i Info `, `d Delete `, `r Refresh `. Clicking a button does what the key does
  (including the "feature disabled" messages).
- Right-aligned, ending one column before the edge:
  `Disk size: <size>   Used: <used> (<p>%)   Free: <free>` for the volume holding the scanned
  directory: `statfs` total = `f_blocks × f_bsize`, free = `f_bavail × f_bsize` (what a user can
  still write), used = total − free, p = used × 100 / total rounded. Sizes follow `--si`.
  When that doesn't fit after the buttons (with 2 columns to spare) the shorter
  `Used: <used> (<p>%)   Free: <free>` is shown; when neither fits, or `statfs` fails (an import
  from another machine), the disk line is left out. It's read when the window opens and
  again after every scan, refresh and deletion.
- Tests and `scripts/screen_parity.sh` render the session without the bar, so ncdu's screens
  still compare 1:1.

### 12.8 App icon

`Resources/AppIcon.png` (1024×1024) is drawn by `scripts/generate_icon.swift` with Core
Graphics, offscreen. It's deliberately minimal: a navy rounded square (Apple's 824-on-1024 grid,
top-to-bottom gradient, soft shadow) holding a Commander panel, drawn as a cyan double-line frame,
with four left-aligned usage bars of falling length (100%, 68%, 44%, 24%). The top bar is solid
cyan like the cursor row; the others are cyan at 55% opacity. No text, so it reads at 16 px.
The build turns it into `AppIcon.icns` (app bundle, `CFBundleIconFile`). `make dmg` uses the
same `.icns` as the mounted volume's icon (`.VolumeIcon.icns`) and sets it as the `.dmg` file's
own Finder icon (`NSWorkspace.setIcon`, offscreen).

### 12.6 Menus

- **mcdu:** About mcdu (standard panel), Hide mcdu ⌘H, Hide Others ⌥⌘H, Show All, Quit mcdu ⌘Q.
- **File:** Open… ⌘O (new scan window), Open Export… ⇧⌘O (`-f`), Export… ⇧⌘E (save panel → JSON
  of this window's tree, §8.1; enabled once the scan has finished and while no task runs; write
  errors in a sheet), Close Window ⌘W. Import errors from Open Export… show in an alert.
- **Edit:** Copy Path ⌘C (absolute path of the selected item to the pasteboard; enabled only when
  the browser shows with nothing on top and a real item, not `/..`, is selected).
- **View:** Bigger ⌘+, Smaller ⌘−, Actual Size ⌘0.
- **Window:** Minimize ⌘M, Zoom.
- **Help:** mcdu Help ⌘? (opens the `?` overlay; enabled when the browser shows with nothing on
  top).
- Dropping a folder on the Dock icon, or Open With → `application(_:open:)` → new scan window.
  Any other file is opened as an export (like Open Export…). The Info.plist declares
  `public.folder` and `public.json` as Viewer document types (rank Alternate) so Finder offers
  mcdu for both.
- Window menu actions reach the key window's controller through the responder chain (the
  window's delegate); app actions (Open, Open Export, font size) go to the app delegate.

## 13. Testing strategy and quality gates

### 13.1 Rules

- Runner: `TestMain.swift` calls `XxxTests.run(t)` for every suite. Helpers: `expect(_ cond:,
  _ msg:) throws`, `expectEqual(a, b)` (prints both values on failure). A thrown failure marks
  that test failed; the runner exits 1 if anything failed.
- `scripts/test.sh` and `scripts/coverage.sh` compile **every** `Tests/AppTests/*.swift` (glob,
  not a hard-coded list).
- Filesystem tests build fixtures under `FileManager.default.temporaryDirectory/mcdu-tests-<UUID>`
  and delete them in `defer`, restoring permissions with `chmod 755` before removal.
- UI tests render `Screen`s and compare `lines`. `GridView` is tested off-screen only: create the
  view without a window and check `cols`/`rows` math, key translation from synthesized
  `NSEvent.keyEvent`, and draw into an `NSBitmapImageRep` (no window).
- **No test opens a window, panel or alert, or launches an app.** Effects (`openTerminal`,
  `runDeleteCommand`, `closeWindow`) are returned as `Effect` values and asserted, never executed.

### 13.2 Required coverage per area (minimum cases)

- **Format:** every fmtSize/shorten/natsort vector in this spec, percent, addnum, mode, mtime.
- **Theme:** the four preset tables match ClassicCommander's `Theme.swift` values; `readable()`
  vectors (classic-blue markOnCursorText; dark-mode `key_hd` accent lightened on `#242426`);
  the style → colour golden for the default theme; appearance choice (chrome luminance > 0.4);
  `--color` aliases.
- **Options:** every option in §7.2, grouped short flags, `-rr`, `=` syntax, config file with
  comments / `@` / unknown option / `~` expansion, precedence, every error message, the help
  golden.
- **Exclude:** the §6 vector table plus a fixture scan.
- **Scanner** (on-disk fixtures):
  - regular files (`asize`; `dsize` from st_blocks)
  - a sparse file (truncate to 10 MiB → asize 10 MiB, dsize small)
  - an empty dir → `e`
  - an unreadable dir (`chmod 000`) → `!` and its parent → `.`
  - a symlink → `@`, and `-L` to a file and to a dir
  - hard links (`link(2)`): `H`; parent counted once; shared when a link lives outside the dir
  - `CACHEDIR.TAG` with and without `--exclude-caches`
  - dotfiles and `~` files hidden with `--hide-hidden`
  - `-x` decision function with an injected dev; `-t 4` gives the same totals as `-t 1`
  - cancel
- **Model:** recomputeTotals on hand-built trees (hard-link groups across dirs, nlink
  inconsistent), delete subtracting, items/suberr/mtime propagation.
- **JSON:** export golden for an in-memory tree; export → import round trip equal; import of an
  ncdu-produced file (`Tests/AppTests/Fixtures/ncdu-2.9.2.json`, made with the real ncdu from
  `scripts/make_fixture.sh`); escapes; errors with line/column.
- **Browser:** goldens at 80×24 and 50×12 for: defaults, percent, both, none, half and eighth
  blocks, items, mtime, shared S/U, SI, hidden toggle, dirs-first, every sort order, the parent
  row, long and wide names, selection, scrolling, the `[imported]`/`[readonly]` tags.
- **Overlays:** goldens for each box (help on all 3 tabs, including scrolled; info with and
  without ext; links tab; quit; message; delete confirm in all 3 selections; deleting; error;
  scan progress with T=1 and T=3; finalizing; scan error) and their key transitions.
- **Session:** key → Effect sequences (delete flow with an injected filesystem error, refresh,
  quit with and without confirm, disabled features → messages).

### 13.3 Parity check against the real ncdu (manual, also run at the end of each step)

`scripts/make_fixture.sh DIR` builds a deterministic tree: nested dirs, files of fixed sizes
(1 B, 999 B, 1000 B, 4 KiB, 1 MiB), a 10 MiB sparse file, a hard-link pair inside one dir and
another across dirs, a symlink to a file and one to a dir, an empty dir, a `chmod 000` dir, a
`CACHEDIR.TAG` dir, dotfiles, a `name~` file, a name with spaces, and a name with Unicode/wide
characters. Then:

```
ncdu  -0 -o /tmp/a.json DIR   &&  build/mcdu.app/Contents/MacOS/mcdu -0 -o /tmp/b.json DIR
jq -S 'walk(if type=="array" then (if (.[0]|type)=="object" and (.[0]|has("name")) then [.[0]] + (.[1:]|sort_by(if type=="array" then .[0].name else .name end)) else . end) else . end) | .[2]={}' /tmp/a.json > /tmp/a.n
(same for b) ; diff /tmp/a.n /tmp/b.n   # must be empty
```
`scripts/parity.sh [flags]` does all of this in a temp dir (normalizing with `python3`, so `jq`
is not needed), also diffs `mcdu -f a.json -o c.json` against ncdu's file (import parity, from
S5 on), and cleans up after itself.

**Screen parity (from S7 on):** `scripts/screen_parity.sh` runs the real ncdu in a detached tmux
session on a private socket (nothing is shown), imports the fixture's export, sends keys, captures
the screen as text, and diffs it with mcdu's render of the same state (built into a small harness
from `Sources/App`). Its built-in scenarios cover navigation, every display toggle and sort key,
`-e`/mtime, all graph styles, `--si`, natsort, hidden files and widths from 20 to 120 columns.
Every screen must be identical apart from the version. From S8 on the scenarios also cover the
help tabs and scrolling, the info box (dirs, links, both tabs, Enter on a link, following the
cursor), quit confirm and message boxes, with mcdu's three deliberate help texts (`mcdu help`,
`Quit mcdu`, `Open Terminal in current directory`) substituted into ncdu's screen first. Needs
`tmux` and `ncdu`. From S9 on it also compares the delete confirm box (`--enable-delete` on the
import, with and without `--delete-command`; never confirmed).
Repeat with `-e`, `-x`, `--exclude-caches`, `--exclude '*.bin'` and `-L`. Visual parity: run
`ncdu DIR` in Terminal next to the mcdu window at the same rows×cols. Every screen must match
character for character (colours per §9.4).

### 13.4 Gates per step

`make test` green → `crap check` green (no function > 6) → `make build` succeeds →
`lipo -info build/mcdu.app/Contents/MacOS/mcdu` reports **x86_64 arm64** → `plutil -p
build/mcdu.app/Contents/Info.plist` shows the §1 values → the parity check (from S4 on) → commit.

## 14. Step-by-step build plan

Each step ends with the §13.4 gates and one commit (verbose message, version bump suggestion).
Steps must be done in order. "Done when" lists the observable acceptance criteria.

### S0 — Rebrand the template and fix the tooling
1. `scripts/config.sh`: `APP_NAME=mcdu`, `APP_DISPLAY_NAME="MacOS disk usage"`,
   `BUNDLE_ID=com.unamatasanatarai.mcdu`, `APP_MODE=dock`, `MIN_MACOS_VERSION=12.7.6`,
   `RELEASE_ARCHS="arm64 x86_64"`.
2. `scripts/build.sh` and `scripts/build_dmg.sh`: the bundle path uses `APP_NAME`
   (`build/mcdu.app`); Info.plist `CFBundleName=mcdu` and `CFBundleDisplayName="MacOS disk usage"`;
   `en.lproj/InfoPlist.strings` the same. `make build` uses `ARCHS="$RELEASE_ARCHS"` (universal).
   `make debug` stays `host`.
3. `Makefile`: `APP_BUNDLE := build/$(APP_NAME).app`.
4. `Package.swift`: product/target named `mcdu`.
5. `scripts/test.sh` and `scripts/coverage.sh`: glob the `Tests/AppTests/*.swift` files.
6. Delete `StatusBarController.swift` and its tests (the template's status-bar mode isn't used).
   Rewrite `AppTests.swift` to match the real `AppDelegate`: the current tests reference
   `isQuitShortcut`/quit-HUD functions that don't exist, and the window test opens a window,
   which is forbidden.
7. `AppConfig`: `appName` = `CFBundleName` (`mcdu`), `displayName` = `CFBundleDisplayName`,
   `repositoryURL` = `https://github.com/unamatasanatarai/mcdu`
   (repo `git@github.com:unamatasanatarai/mcdu.git`).
8. `Main.swift`: `processName = "mcdu"`.
9. `VERSION` = `0.1.0`, `BUILD_NUMBER` = `0`.
10. Add `TestSupport.swift` (`expect`, `expectEqual`, temp-dir fixture helpers).
11. Add `scripts/make_fixture.sh` (§13.3).
**Done when:** the gates pass, an empty window titled "MacOS disk usage" opens with `make run`,
Cmd-Tab shows "MacOS disk usage", and `lipo` shows both architectures.

### S1 — Format.swift
fmt5dec, fmtSize (both bases), addnum string, percent, mtime, mode, wcwidth-based width,
`toDisplay` (control-byte escaping), `shorten`, strnatcmp. **Done when:** all §13.2 Format
vectors pass.

### S2 — Options.swift
The Options struct with §7.2 defaults, the argv parser, the config loader, help/version text and
error messages. A pure function `parse(argv:, configFiles: [(path, contents?)]) -> Result<Options, OptionError>`,
so tests need no disk access. **Done when:** §13.2 Options cases pass.

### S3 — Model.swift + Exclude.swift
Node/EType/Ext, recomputeTotals with hard-link accounting, flag char, delete-subtract helpers,
in-memory tree builders for tests. Exclude parser and matcher. **Done when:** Model and Exclude
cases pass.

### S4 — Scanner.swift (single-threaded) + JSONExport.swift + headless `-o`
The scanner from §5 with `threads = 1`, progress counters and cancel. The JSON writer.
`Main.swift` headless path with `-0`/`-1`. **Done when:** the scanner fixtures pass and the
§13.3 parity diff is empty for all listed flag combinations.

### S5 — JSONImport.swift + `-f` (headless `-f X -o Y` conversion)
**Done when:** round trip, the ncdu fixture import and the error tests pass, and
`mcdu -f a.json -o b.json` followed by the normalized diff shows no differences.

### S6 — Screen.swift + GridView.swift
The Screen grid, styles, the ClassicCommander themes (§9.4: presets, mapping, `readable`,
appearance), box/tab, and GridView drawing, sizing and key translation. The
window shows a static test screen. **Done when:** Screen/box goldens and off-screen GridView tests
pass, and box-drawing characters join without gaps at three font sizes (automated off-screen
snapshot test; rendered PNGs reviewed while building).

### S7 — Browser.swift
Listing, hidden filter, sorting, views/cursor, row anatomy, header/footer, `renderBrowser`.
**Done when:** every Browser golden passes.

### S8 — Session.swift + overlays (help, info, quit, message)
The state machine, key routing, every browser key except `d`/`r`/`b` effects, and the
help/info/quit/message overlays. **Done when:** overlay goldens and session key tests pass, and
the app can browse a real scan with full keyboard parity.

### S9 — Scan progress, refresh, delete, delete-command, shell
§11.5–§11.7, §12.3, plus the deletion engine with injectable filesystem calls for tests.
**Done when:** session/delete tests pass, and manually: delete, refresh, abort and `b` work on a
fixture copy.

### S10 — App shell
Launch modes, open panel, multiple windows, Dock drop, menus (Open, Open Export, Export, Copy
Path, font size), mouse, autosave, alerts for option errors. **Done when:** everything in §12
can be demonstrated by hand, and the tests for the pure parts (menu → effect mapping, mouse row
hit-testing) pass.

### S11 — Multi-threaded scan (`-t`)
**Done when:** `-t 1/2/4/0` give identical totals on the fixture and on `~/Library`, and the
progress box shows T thread lines.

### S13 — mcdu additions (built before S12)
The app icon (§12.8), the button bar and disk line (§12.7), `Esc` for the info and delete
boxes (§11.2, §11.6), the repository link in the help's About tab and clickable links (§11.1,
§12.5). **Done when:** tests cover the bar layout and clicks, the disk line, `Esc`, and links;
screen parity still passes; the icon is generated and in the build.

### S14 — Clickable boxes
Clicks on the boxes' buttons, `y`/`N` and tabs, and outside a box (§12.5). **Done when:** tests
cover each box's targets, inside-but-empty and outside clicks at 80×24 with the bar on.

### S15 — Free space on the bar
`Free: <free>` on the disk line, with the shorter fallback (§12.7). **Done when:** tests cover the
full line at 100 columns, the fallback at 80, and neither at 60.

### S16 — Minimal icon, DMG icon, external CRAP tool
The minimal icon (§12.8), used for the app and the DMG (volume and file); the CRAP gate moves
from `make crap` to the external `crap check` (§2). **Done when:** the bundle's `AppIcon.icns`
is the new icon, the DMG icon step works offscreen, `crap check` passes against
`.crap/baseline.json`.

### S17 — Releases through ggrel
`make release` and `scripts/release.sh` are removed; releases go through the external `ggrel`
tool and its `.release.sh` hook (§2). **Done when:** `make help` lists no `release` target and
`make test` still passes.

### S12 — Release packaging
`make dmg` produces a universal, signed DMG. README rewritten for mcdu. The §13.3 parity run is
recorded in README. `VERSION` = `1.0.0`. **Done when:** all gates pass and the DMG installs and
runs on both an Intel and an Apple Silicon Mac.

## 15. Deviations from ncdu and open decisions

Deliberate deviations (keep this list complete):
1. **Runs in a macOS window, not a terminal.** The screen is drawn by mcdu itself, character for
   character.
2. **No binary export (`-O`) and no zstd (`-c`)**: macOS has no zstd library and the project
   takes no dependencies. These options are rejected with a clear message.
3. **`b` opens Terminal** (configurable with `--terminal-app`) instead of a subshell.
   `NCDU_SHELL`/`NCDU_LEVEL` don't apply.
4. **JSON export always scans into memory first** (ncdu streams in single-thread mode). This
   uses more memory on huge trees.
5. **`progname` is `"mcdu"`** in exports. ncdu can import them (it ignores progname).
6. **Sums saturate at UInt64.max** (ncdu: signed 63-bit clip). This only matters above 8 EiB.
7. **Truncated number at end of input:** ncdu crashes on e.g. `[1,0,{"a":1` (it feeds back a
   byte past the end of its buffer); mcdu reports `invalid JSON` at that position.
8. **mcdu additions:** mouse support, the menus in §12.6, font size, multiple windows, Copy Path,
   the button bar and disk line (§12.7), the repository link in the help's About tab, and `Esc`
   closing the info and delete boxes. Apart from `Esc` (a no-op there in ncdu), none of them
   changes any keyboard behaviour.
9. Config path is `~/.config/mcdu/config` / `/etc/mcdu.conf` (mcdu does not read ncdu's config).
10. `q` closes the *window*. The app quits when the last window closes.
11. **Colours come from ClassicCommander, not ncdu** (§9.4). `--color` takes ClassicCommander's
    preset names. ncdu's scheme names are accepted but select the default. mcdu adds a `border`
    style (box border glyphs in the theme's `lines` colour).

Open decisions (defaults chosen; change them here if the user decides otherwise):
- **D1 — Rendering:** a character-grid window that looks exactly like ncdu (chosen), rather than
  native NSTableView columns.
- **D2 — Delete:** permanent delete, exactly like ncdu (chosen). Moving items to the Trash can be
  done with `--delete-command`. A future `--trash` option is possible if requested.
- **D3 — Repository URL:** decided: `git@github.com:unamatasanatarai/mcdu.git`
  (About panel link `https://github.com/unamatasanatarai/mcdu`).
- **D4 — Overlay colours:** decided: overlay boxes use the panel colours (`default` style on the
  theme's panel background, `border` in `lines`), like ncdu, where boxes share the browser's
  colours. ClassicCommander's light dialog surface (`#F4F4F4`) is used only for the header and
  footer chrome.

## 16. Changelog

- **1.0 — 2026-12-27:** Initial spec. Reference behaviour: ncdu 2.9.2 source.
- **1.1 — 2026-12-27:** Colours now come from ClassicCommander (§9.4): four presets, default
  Classic Blue (cyan cursor), a style → slot mapping, ported `readable()`, theme-driven window
  appearance. `--color` takes the preset names. New `border` style. Steps S6 and §13.2 updated.
  Repository URL decided (D3).
- **1.2 — 2026-12-27:** §7.2: exact error messages for invalid values, missing or unexpected
  option values, and -X file errors (pinned during S2).
- **1.3 — 2026-12-27:** §4.1/§4.2: item counts are UInt64 (saturating); a separate
  `latestMtime` holds the subtree's latest mtime so `ext` keeps own values (S3).
- **1.4 — 2026-12-27:** §3: `Headless.swift` and `scripts/parity.sh`; §12.1: the export file is
  opened before scanning, error/exit rules and the progress-line erase sequence (S4).
- **1.5 — 2026-12-27:** §8.2 rewritten from ncdu's parser source (S5): `dsize` rounds down,
  `frmlnk` → pattern, `othfs` accepted, nlink > 1 makes a link, missing nlink stays 0, ncdu's exact
  `Error importing file on line L:C: <reason>.` messages, binary/zstd detection. §2: ncdu's errno
  wording for every `<reason>`. §7.2: `-X` error is `Error reading excludes from <file>: ...`.
  §15: deviation 7 (truncated number at end of input); later deviations renumbered.
- **1.6 — 2026-12-27:** D4 decided (overlays keep panel colours); VERSION 0.2.0 after S5
  (headless scan/export/import usable).
- **1.7 — 2026-12-27:** §12.2 drawing rules (S6): two-pass, pixel-aligned backgrounds;
  box-drawing and block glyphs drawn as rectangles; other non-ASCII glyphs centred. The S6
  "aligned at three font sizes" check is automated: off-screen sRGB snapshots check that box
  lines have no gaps at 10, 13 and 24 pt.
- **1.18 — 2026-12-27:** S17 (owner request): `make release` and `scripts/release.sh` removed;
  releases use the external `ggrel` tool with the `.release.sh` hook (§2).
- **1.17 — 2026-12-27:** S16 (owner request): the icon redesigned to be minimal (§12.8) and used
  for the DMG file as well as its volume; `make crap`/`make crap-baseline` and `tools/crap/`'s
  scorer removed in favour of the external `crap` tool (`crap check`, `crap baseline`,
  `.crap.toml` with threshold 6).
- **1.16 — 2026-12-27:** S15 (owner request): free space on the disk line, with a shorter
  `Used … Free …` fallback for narrow windows (§12.7).
- **1.15 — 2026-12-27:** S14 (owner request): mouse clicks on the boxes: buttons, `y`/`N`, tabs,
  and outside a box as `Esc` (§12.5).
- **1.14 — 2026-12-27:** S13 (owner request): the app icon (§12.8), the button bar with `i`/`d`/
  `r` buttons and the disk size/usage line (§12.7, §10.1), `Esc` closes the info box and the
  delete confirm/error boxes (§11.2, §11.6, §12.4), the mcdu repository link in the help's
  About tab and clickable links there (§11.1, §12.5), deviation 8 extended, the new step S13.
- **1.13 — 2026-12-27:** README rewritten for mcdu with the parity record (S12's documentation
  part). The owner asked not to release yet, so the DMG, signing and VERSION 1.0.0 parts of
  S12 are still open.
- **1.12 — 2026-12-27:** S11: §5 threads detail (queued directories keep their descriptor,
  no tree lock needed, per-worker progress lines, cancellation); §4 the `-t` error is ncdu's
  `Invalid number of --threads: <v>.` with ncdu's 0–255 range. Checked: `-t 1/2/4/0` give
  ncdu's exact totals on the fixture (parity.sh), `/usr/share` and `/opt/local`.
  `~/Library` was not scanned because macOS privacy prompts would open windows.
- **1.11 — 2026-12-27:** S10: §12.1 a shell launch without a folder scans `.`, Finder launches
  are detected by the launchd parent and get the panel and alerts; §12.2 font size applies to
  all windows, only the first window autosaves its frame; §12.5 click/scroll details; §12.6
  menu enabling, ⌘? for Help, other dropped files import, Info.plist document types. The S6
  sample screen is gone.
- **1.10 — 2026-12-27:** S9, from ncdu's sink.zig, delete.zig and main.zig: §11.5 `q`
  closes the window during scans (as ncdu quits), the animation's first frame, Finalizing
  without counts, the scan error box's layout and what a key does after it, background
  scanning; §11.6 the shown path format, empty-screen boxes, background deletion, the
  open-directory error, "ignore all" lasting for the window, the command result messages;
  §11.7 the refresh keeps the directory node; §12.3 the open failure reasons; §13.3
  delete-confirm scenarios.
- **1.9 — 2026-12-27:** Minimum macOS raised from 12.0 to 12.7.6 (the owner's rule: the
  development Mac's version), in §1, the build config, Package.swift and the README. S8: §9.1 refused `move` outside the screen (curses wmove); §11.2
  timestamp style and which keys close the info box; §11.4 the closing key is swallowed; §11.4a
  the Session/Effect contract and how S8 loads the tree; §13.3 overlay scenarios.
- **1.8 — 2026-12-27:** S7, checked against ncdu's browser.zig and real ncdu screens: §9.1 curses
  write rules (wrapping, the bottom-row overflow quirk); §10.3 the name starts at column 26 in
  the golden; §10.4 mtime sort puts entries *with* extended data first, dirs use the subtree's
  latest mtime, and the sort is stable; §10.5 views are saved after every key; §10.6 `d`/`i` on
  `/..`, Enter only opens `dir`s; §13.3 `scripts/screen_parity.sh`.
- **1.18 — 2026-12-28:** §2: the `.release.sh` hook commits `BUILD_NUMBER` separately instead
  of `git commit --amend`, which rewrote an already-pushed commit when VERSION was already at the
  target version (no bump commit), diverging master from origin and failing the push.
