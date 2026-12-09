# Stampede2D (vendored source)

- Upstream base: local Stampede2D checkout at `82fb0210b85c14bec072d034a89a742e42904083` (0.10.0 plus the effector-count skip and `SolverSettings.Balanced`, tree `74186fcaf34621449ed3b5daa3a7f37e94a8425b`; its history differs from origin/main, so there is no GitHub link yet). Replaces f1756aa (before that 94b4d17).
- Copied `src/`, `BeefProj.toml` and `LICENSE` unmodified; the earlier local wasm32 and conformance fixes are now upstream. Source hash `41e738a63f3818aae412b8ed8cbcd3a203c2d5ee0c5ae12ceba63c5f3bbfa74e` is SHA-256 over the sorted file paths under `src/` (written with the `src/` prefix) + NUL + file bytes, and is what Tallow reports.
- MIT, Copyright (c) 2026 LazyAlgorithm. See `LICENSE`.
- Provider state 6, snapshot format 26, checkpoint 7, config fingerprint 6 and replay capture 1. Tallow's adapter keeps live state in memory and does not persist or restore these formats. Stampede checks provider state and checkpoint versions when reading them.

Fix Stampede in its own repository. For an update, replace the three upstream paths from the verified pin, remove vendor files absent upstream, and update this record and the backend's reported source hash.
