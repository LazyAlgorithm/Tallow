# Stampede2D (vendored source)

- Upstream base: local Stampede2D checkout at `f1756aa3a5bcc242739c22735a6abe26a03649c9` (0.10.0, tree `3ee74c62245ae2c108054375c3f9bcecfe9f2281`; its history differs from origin/main, so there is no GitHub link yet). Replaces the earlier pin 94b4d17.
- Copied `src/`, `BeefProj.toml` and `LICENSE` unmodified; the earlier local wasm32 and conformance fixes are now upstream. Source hash `9573a125341c3e1cc801b978775e444f43016d5488e49f65b15d01b1bfbb5c5e` is SHA-256 over sorted `src/` relative paths + NUL + file bytes, and is what Tallow reports.
- MIT, Copyright (c) 2026 LazyAlgorithm. See `LICENSE`.
- Provider state 6, snapshot format 26, checkpoint 7, config fingerprint 6 and replay capture 1. Tallow's adapter keeps live state in memory and does not persist or restore these formats. Stampede checks provider state and checkpoint versions when reading them.

Fix Stampede in its own repository. For an update, replace the three upstream paths from the verified pin, remove vendor files absent upstream, and update this record and the backend's reported source hash.
