#!/usr/bin/env bash
# Compares `ncdu -o` and `mcdu -o` on the fixture tree, and ncdu's export converted by
# `mcdu -f ... -o ...` (SPEC.md §13.3).
# Usage: scripts/parity.sh [scan flags...]     e.g. scripts/parity.sh -e --exclude-caches
# Exit status 0 when the normalized exports are identical.

set -euo pipefail

project_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
mcdu="${MCDU:-${project_dir}/build/mcdu.app/Contents/MacOS/mcdu}"
ncdu="${NCDU:-ncdu}"

work="$(mktemp -d "${TMPDIR:-/tmp}/mcdu-parity.XXXXXX")"
cleanup() { chmod -R u+rwx "$work" 2>/dev/null || true; rm -rf "$work"; }
trap cleanup EXIT

"${project_dir}/scripts/make_fixture.sh" "${work}/tree" >/dev/null
"$ncdu" --ignore-config -0 "$@" -o "${work}/ncdu.json" "${work}/tree"
"$mcdu" --ignore-config -0 "$@" -o "${work}/mcdu.json" "${work}/tree"
"$mcdu" --ignore-config -0 "$@" -f "${work}/ncdu.json" -o "${work}/import.json"

normalize() {
    python3 -I - "$1" <<'PY'
import json, sys
def norm(item):
    if isinstance(item, list):
        head, rest = item[0], [norm(c) for c in item[1:]]
        rest.sort(key=lambda c: (c[0] if isinstance(c, list) else c)["name"])
        return [head] + rest
    return item
data = json.load(open(sys.argv[1], encoding="utf-8"))
data[2] = {}
data[3] = norm(data[3])
print(json.dumps(data, indent=1, sort_keys=True, ensure_ascii=False))
PY
}

status=0
for file in mcdu import; do
    if ! diff <(normalize "${work}/ncdu.json") <(normalize "${work}/${file}.json"); then
        printf '%s\n' "parity FAILED (${file}): $*" >&2
        status=1
    fi
done
[[ $status -eq 0 ]] && printf '%s\n' "parity OK (scan + import): $*"
exit "$status"
