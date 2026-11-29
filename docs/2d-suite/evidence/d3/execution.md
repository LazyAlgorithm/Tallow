# D3 execution record — 2026-11-26

Only D3 was performed. Starting suite commit:
`bb5a2c66c6e901c944705a280a7d619922c9b54a`.

Commands and outcomes:

- Read Desktop roadmap, source `tallow-dev/AGENTS.md`, suite `ARCHITECTURE.md`
  and D2 contract. `git status --short --branch`, `git rev-parse HEAD`,
  `git worktree list --porcelain` confirmed clean registered feature/2d-suite;
  `git merge-base --is-ancestor 5ff2f02326d7a7eefa2e4d76b2f9fffceb408896 HEAD`
  passed. No source worktree setup or modification needed.
- Read `third_party/rapier/{VERSION,README.md,LICENSE}`, the existing binding
  patch, `tools/build_rapier.py`, 3D bridge and pinned Rapier source/C API.
  Source checkout was already dirty with the existing binding patch and
  `tallow-wip/`; preserved it.
- `git clone --no-hardlinks --no-checkout /home/zerker24/rapier-src build/d3-rapier-source`,
  detached checkout of `475caa3ff4646fd9a796b67d14116256f4962bc7`, then
  `git apply` of the existing binding patch: passed, isolated source only.
- CMake configure with dimension 2, static, release, enhanced-determinism,
  parallel OFF, tests/examples OFF, then `cmake --build build/d3-rapier
  --target rapier_cargo_build`: passed. Exact expanded commands and Cargo
  compilation in `configure.txt` / `initial-build.txt`.
- Initial C++ compile failed on spike field names `sensor` and `len`;
  corrected against the pinned header to `isSensor` and `count`.
- Initial runtime failed falling check (tick 30 y=3) with full collision
  detection before first step. Replaced initial full detection with existing
  query-only refresh to preserve new-body changes. Next run passed fall,
  normal trigger and ray but failed follower trigger: enabled the documented
  kinematic/fixed collision mask. Full fixture then passed. No solver changes.
- Committed generated Cargo.lock and used `cargo build --locked` in runner.
  `python3 tools/spike_rapier2d.py --source /home/zerker24/rapier-src`:
  passed strict warning build and fixture (`reproduce.txt`). Warnings are
  upstream unused workspace dependencies/unused optional patches, not errors.
- `/usr/bin/time -v build/d3-rapier/fixture`: exit 0 (`run.txt`), 100 worlds,
  falling/contact/trigger/ray/refresh/local trajectory replay assertions pass;
  0.217 ms first 240-step/query loop, peak RSS 8,652 KiB, elapsed 0.02 s.
- `python3 tools/spike_rapier2d.py --source /home/zerker24/rapier-src --sanitize`:
  GCC sanitizer link unavailable (`cannot find /usr/lib64/libasan.so.8.0.0`).
  `CXX=clang++ python3 tools/spike_rapier2d.py --source /home/zerker24/rapier-src
  --sanitize`: exit 0 (`sanitize.txt`), 100 complete lifetimes, no ASan,
  UBSan or leak report. Rust archive uninstrumented; no exhaustive heap claim.
- `cargo tree --locked --manifest-path build/d3-rapier-source/Cargo.toml
  -p rapier2d-ffi --features enhanced-determinism --prefix none --format '{p} {l}'`:
  passed, `dependencies.txt` records 55 unique packages including build deps.
  Collected registry license/notice files and Apache election for three packages
  whose registry tarballs omit license text in `THIRD_PARTY_NOTICES.txt`.
- `python3 -m py_compile tools/spike_rapier2d.py`, local documentation link
  validation, `git diff --check`, `git diff --cached --check` and staged code,
  lock, docs/evidence review passed before local commit.

Lock SHA-256: `aa644000d9f5278087badbab5edf76c0081a1bc64408c4048dea3481f90ca9fc`.
Built archive SHA-256: `743e2553f105348e20dbd5d27f342942447ed3346aba5adedf4bd6e94dc3540a`.
No full engine rebuild, 3D fixture or export was needed for this isolated spike;
production files/selector untouched. Linux x64 only; every other target and
cross-platform replay remains unverified. Conditional Box2D fallback not needed.

Source preservation: final dev tracked diff hash
`6c80f126a3e49873efa86baa129fd48ca71375e5f552e584e0ecebe045c4af5d`
matches initial and D2 evidence; dev stays dirty, ahead 4 at reviewed pin.
Rapier source status remains the same four patched binding files and untracked
`tallow-wip/`; final tracked diff hash
`ade931c0319f62d1d777ebdf46b79cd2ea746155fbbd6528ea895efc91961ab0`.
No commands wrote to source or compiler checkouts.

The local engine commit ID and final checklist verification are recorded in
the external Desktop roadmap after committing this evidence.
