# Optional Rapier2D provider

Uses the commit and binding-only patch in `../rapier/VERSION` and
`../rapier/bindings-changes/`. `Cargo.lock` pins the D3-selected dependency graph.
Build with `python3 tools/build_rapier2d.py` from the repository root; `--source`
clones a local source without modifying it. Linux x64 is the verified host.

Generated archives, C headers and notices stay under ignored `prebuilt/`.
Retain the full Rapier license in `../rapier/LICENSE`, dependency notices from
`docs/2d-suite/evidence/d3/THIRD_PARTY_NOTICES.txt` and the Rust runtime notices
collected by the builder. `tools/make_licenses.py` includes them in the engine
and exported game's license aggregate. Rebuild notices when pin, lock or Rust
compiler changes. No solver changes are made.

See `docs/2d-suite/physics-world-integration.md` for the planar boundary,
scene lifetime, host tests and limitations.
