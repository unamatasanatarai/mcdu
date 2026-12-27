# Project notes

- Build/test: `make test`, `make build`. Quality gate: `crap check` (CRAP score per function must be <= 6; settings in `.crap.toml`, baseline `.crap/baseline.json`, ratchet with `crap baseline`).
- To fix CRAP failures, run `/decrapify` and follow [tools/crap/DECRAPIFY.md](tools/crap/DECRAPIFY.md).
- [SPEC.md](SPEC.md) is the source of truth for mcdu (a macOS clone of ncdu 2.9.2). For any new or changed feature, update SPEC.md first (section + §14 step + §16 changelog), then implement. Build in the §14 step order.
