#!/usr/bin/env bash
# Builds the deterministic fixture tree used for ncdu ↔ mcdu parity checks (SPEC.md §13.3).
# Usage: scripts/make_fixture.sh DIR      (DIR must not exist or be empty)
# Remove it later with: chmod -R u+rwx DIR && rm -rf DIR

set -euo pipefail

dir="${1:?usage: $0 DIR}"
if [[ -e "$dir" && -n "$(ls -A "$dir" 2>/dev/null)" ]]; then
    printf '%s\n' "Error: ${dir} exists and is not empty" >&2
    exit 1
fi
mkdir -p "$dir"
cd "$dir"

bytes() { head -c "$2" /dev/zero >"$1"; }

mkdir -p sizes nested/a/b/c links/inside links/other empty locked cache unicode
bytes sizes/one-byte 1
bytes sizes/999-bytes 999
bytes sizes/1000-bytes 1000
bytes sizes/4kib 4096
bytes sizes/1mib 1048576
dd if=/dev/zero of=sizes/sparse-10mib bs=1 count=0 seek=10485760 2>/dev/null

bytes nested/a/b/c/deep 12345
bytes nested/a/b/mid 2000
bytes nested/a/top 3000

bytes links/inside/original 50000
ln links/inside/original links/inside/same-dir-link
bytes links/other/shared 70000
ln links/other/shared links/inside/cross-dir-link

ln -s ../sizes/4kib links/symlink-to-file
ln -s ../nested links/symlink-to-dir

bytes locked/hidden-content 5000
chmod 000 locked

printf 'Signature: 8a477f597d28d172789f06886806bc55\n' >cache/CACHEDIR.TAG
bytes cache/cached-blob 8192

bytes .dotfile 100
bytes backup~ 200
bytes "name with spaces" 300
bytes "unicode/zażółć gęślą jaźń" 400
bytes "unicode/日本語ファイル" 500

printf '%s\n' "Fixture created in ${dir}"
