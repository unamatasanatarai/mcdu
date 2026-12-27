#!/usr/bin/env bash
# Compares mcdu's rendered screens with the real ncdu's, text only (SPEC.md §13.3).
# ncdu runs in a detached tmux session on a private socket (nothing is shown on screen); mcdu's
# screen comes from a small harness built from Sources/App. Both import the same ncdu export of
# the fixture tree and receive the same keys.
#
# Usage: scripts/screen_parity.sh                 run the built-in scenario list
#        scripts/screen_parity.sh ROWS COLS "KEYS" [flags...]   one scenario
# KEYS are tmux key names separated by spaces (Down Up Enter Left Right Home End PgUp PgDn or a
# single character). Exit status 0 when every screen is identical (apart from the version).

set -uo pipefail

project_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
command -v tmux >/dev/null || { echo "screen_parity: tmux is required" >&2; exit 2; }
command -v ncdu >/dev/null || { echo "screen_parity: ncdu is required" >&2; exit 2; }

work="$(mktemp -d "${TMPDIR:-/tmp}/mcdu-screens.XXXXXX")"
socket="mcdu-screens-$$"
cleanup() {
    tmux -L "$socket" kill-server 2>/dev/null
    rm -f "${TMUX_TMPDIR:-/tmp}/tmux-$(id -u)/${socket}"
    chmod -R u+rwx "$work" 2>/dev/null
    rm -rf "$work"
}
trap cleanup EXIT

cat > "${work}/main.swift" <<'EOF'
import Foundation
// harness FILE ROWS COLS KEYS [flags...]: prints mcdu's screen (browser + overlays) after the keys.
let a = CommandLine.arguments
let rows = Int(a[2])!, cols = Int(a[3])!
let inv = try! OptionParser.parse(argv: ["--ignore-config"] + Array(a.dropFirst(5)), environment: .live)
let root = try! JSONImport.load(a[1], extended: inv.options.extended)
var session = Session(browser: Browser(root: root, options: inv.options, imported: true))
let names: [String: Key] = ["Down": .down, "Up": .up, "Enter": .enter, "Left": .left, "Right": .right,
                            "Home": .home, "End": .end, "PgDn": .pageDown, "PgUp": .pageUp]
for k in a[4].split(separator: " ") { _ = session.handle(names[String(k)] ?? .char(k.first!), rows: rows) }
for line in session.render(rows: rows, cols: cols, separator: ",").lines { print(line) }
EOF
sources=()
for f in "${project_dir}"/Sources/App/*.swift; do
    case "$(basename "$f")" in Main.swift|AppDelegate.swift|GridView.swift|WindowController.swift) ;; *) sources+=("$f") ;; esac
done
swiftc -O -o "${work}/harness" "${sources[@]}" "${work}/main.swift" || exit 2

"${project_dir}/scripts/make_fixture.sh" "${work}/tree" >/dev/null
ncdu --ignore-config -e -0 -o "${work}/fixture.json" "${work}/tree"
version="$("${work}/harness" "${work}/fixture.json" 3 80 "" | sed -n '1s/^mcdu \([^ ]*\) .*/\1/p')"

failures=0
compare() {
    local rows=$1 cols=$2 keys=$3
    shift 3
    tmux -L "$socket" kill-server 2>/dev/null
    tmux -L "$socket" new-session -d -x "$cols" -y "$rows" -e LC_ALL=en_US.UTF-8 -e TZ=UTC \
        "ncdu --ignore-config $* -f ${work}/fixture.json"
    sleep 0.6
    local k
    for k in $keys; do tmux -L "$socket" send-keys "$k"; sleep 0.15; done
    sleep 0.3
    # mcdu's deliberate text changes (SPEC.md §11.1) are applied to ncdu's screen first.
    tmux -L "$socket" capture-pane -p | sed -e "s/ *\$//" -e "1s/^ncdu 2\.9\.2/mcdu ${version}/" \
        -e "s/ ncdu help / mcdu help /" -e "s/Quit ncdu/Quit mcdu/" \
        -e "s/Spawn shell in current directory  /Open Terminal in current directory/" > "${work}/ncdu.txt"
    tmux -L "$socket" kill-server
    TZ=UTC "${work}/harness" "${work}/fixture.json" "$rows" "$cols" "$keys" "$@" | sed 's/ *$//' > "${work}/mcdu.txt"
    if diff "${work}/ncdu.txt" "${work}/mcdu.txt" > "${work}/diff.txt"; then
        printf 'SAME  %sx%s [%s] %s\n' "$rows" "$cols" "$keys" "$*"
    else
        printf 'DIFF  %sx%s [%s] %s\n' "$rows" "$cols" "$keys" "$*"
        cat "${work}/diff.txt"
        failures=$((failures + 1))
    fi
}

if [[ $# -ge 3 ]]; then
    compare "$@"
else
    compare 24 80 ""
    compare 24 80 "Down Down Enter"
    compare 24 80 "Down Enter Down Left"
    compare 24 80 "a"
    compare 24 80 "g g g"
    compare 24 80 "c u"
    compare 24 80 "u u"
    compare 24 80 "n n"
    compare 24 80 "C t"
    compare 24 80 "e"
    compare 24 80 "M m c" -e
    compare 30 120 "c g g m" -e --graph-style eighth-block
    compare 24 80 "g" --graph-style half-block
    compare 24 80 "" --si
    compare 24 80 "" --disable-natsort
    compare 24 80 "" --hide-hidden
    compare 10 60 "End"
    compare 12 40 "Down"
    compare 12 20 ""
    compare 24 80 "?"
    compare 24 80 "? j j j j j j j j j j j"
    compare 24 80 "? 2"
    compare 24 80 "? l l h"
    compare 24 80 "? 2 x"
    compare 24 80 "i"
    compare 24 80 "Down Down i" -e
    compare 24 80 "i Down Down"
    compare 24 80 "Down Down Down Enter i"
    compare 24 80 "Down Enter i 2" -e
    compare 24 80 "Down Enter i 2 Down Down"
    compare 24 80 "Down Enter i 2 Enter"
    compare 24 80 "Down Enter i 1 Down"
    compare 24 80 "i n"
    compare 24 80 "i q"
    compare 24 80 "r"
    compare 24 80 "b"
    compare 24 80 "d"
    compare 24 80 "d x"
    compare 24 80 "q" --confirm-quit
    compare 24 80 "q n" --confirm-quit
    compare 10 60 "?"
    # The delete confirm box (never confirmed: "yes" is not selected and Enter is not sent).
    compare 24 80 "d" --enable-delete
    compare 24 80 "Down Down d" --enable-delete
    compare 24 80 "d Left" --enable-delete
    compare 24 80 "d Right Right" --enable-delete
    compare 24 80 "d Right Right Left Left Left Right" --enable-delete
    compare 24 80 "d q" --enable-delete
    compare 24 80 "d x" --enable-delete
    compare 24 80 "d" --enable-delete --delete-command=trash
    compare 10 60 "d" --enable-delete
fi
exit $(( failures > 0 ))
