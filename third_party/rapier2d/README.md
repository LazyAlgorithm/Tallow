# Optional Rapier2D provider

Uses the commit and binding-only patch in `../rapier/VERSION` and
`../rapier/bindings-changes/`. `Cargo.lock` pins the D3-selected dependency graph.
Build with `python3 tools/build_rapier2d.py` from the repository root; `--source`
clones a local source without modifying it. `--platform linux|windows|macos` picks the
target (default: this machine); Windows can also be built from Linux.

Generated archives, C headers and notices stay under ignored `prebuilt/`.
Retain the full Rapier license in `../rapier/LICENSE`, dependency notices from
`docs/2d-suite/evidence/d3/THIRD_PARTY_NOTICES.txt` and the Rust runtime notices
collected by the builder. `tools/make_licenses.py` includes them in the engine
and exported game's license aggregate. Rebuild notices when pin, lock or Rust
compiler changes.

`provider-changes/0001-invalidate-material-contact-cache.patch` additionally fixes
live material changes for the planar provider. The pin does not mark coefficient
edits as narrow-phase changes, so contact recycling can retain obsolete combined
friction/restitution. The patch adds a material change flag in the provider's
collider setters. Existing narrow-phase maintenance bypasses recycling and wakes
contact peers on the next solve. Unchanged assignments remain no-ops. It changes
contact cache invalidation, not the constraint equations. It applies only in the
isolated `build/rapier2d-source` clone via `build_rapier2d.py`; the shared binding
patches, Rapier3D builder and external source checkouts are unchanged. Recheck
and retire this patch when updating the pin. Native and host coverage lives in
`docs/2d-suite/evidence/d3b/live-materials.md`.

`provider-changes/0002-live-sleep-policy.patch` adds planar-only C accessors for
live automatic sleep policy, absent at this pin. They edit activation thresholds
without replacing a body. Disabling wakes dynamics; enabling restores the
provider defaults, preserving motion and existing sleep; equal assignments keep
the settling timer. The engine adapter refuses explicit sleep while disabled.
The extension is confined to the isolated planar build, leaving Rapier3D and
external sources untouched. Retire/recheck it on pin updates. Coverage and
limitations: `docs/2d-suite/evidence/d3b/live-sleep-policy.md`.

`provider-changes/0003-invalidate-solver-graph-after-detection.patch` fixes
collision-only detection, which the engine runs after every solve to refresh
contacts. At this pin the next contact update discards the detection pass's
changed-pair list, so the solver kept a manifold whose contacts were gone and
panicked (a body jumping off its support was enough). The patch makes detection
force a full solver-graph rebuild on the next solve; constraint equations are
unchanged, and each refreshed step pays that rebuild. Recheck and retire it on
pin updates. Regression: `tests/physics2d/follower-contacts.cpp`.

See `docs/2d-suite/physics-world-integration.md` for the planar boundary,
scene lifetime, host tests and limitations.
