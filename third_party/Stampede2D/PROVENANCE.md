# Stampede2D (vendored source)

- Upstream base [Stampede2D 0.10.0 on main](https://github.com/LazyAlgorithm/Stampede2D/commit/94b4d17ab7a562b2173462999d3187c7caf538f2), tree `488fccf1793850a5a38610eba058a23a162958cf`.
- Copied `src/`, `BeefProj.toml` and `LICENSE` from the Stampede checkout with three wasm32 integer-width fixes and the compound contact filter fix in `BodyStorage.bf`, `BroadphaseTree.bf`, `CollisionDetector.bf` and `ContactRefresh.bf`. Conformance also fixes waking contacts when support is removed and honors separating motion between coincident boxes. The fixes are local and the patched source archive SHA-256 is `391c749110db3122c96fdae747fe77f3116821bec17d0654feff6638d3b3f753`. This hash identifies the source reported by Tallow.
- MIT, Copyright (c) 2026 LazyAlgorithm. See `LICENSE`.
- Provider state 6, snapshot format 26, checkpoint 7, config fingerprint 5 and replay capture 1. Tallow's adapter keeps live state in memory and does not persist or restore these formats. Stampede checks provider state and checkpoint versions when reading them.

Fix Stampede in its own repository. For an update, replace the three upstream paths from the verified pin, remove vendor files absent upstream, and update this record and the backend's reported source hash.
