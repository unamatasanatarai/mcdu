# Project notes

- Build/test: `make test`, `make build`. Quality gate: `crap check` (CRAP score per function must be <= 6; settings in `.crap.toml`, baseline `.crap/baseline.json`, ratchet with `crap baseline`).
- To fix CRAP failures, run `/decrapify` and follow tools/crap/DECRAPIFY.md.
