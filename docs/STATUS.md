# flutter_slug Milestone Status

Last updated: 2026-12-31

## Active Milestone

| Step | Scope | Status |
| :--- | :--- | :--- |
| Step 0 | Monorepo bootstrap, spec docs, typed APIs/stubs, test fonts, golden harness, CI | In progress (pending Check-In #0 review) |
| Step 1 | `slug_font`: HarfBuzz FFI/Wasm shaping, variations, features, `SlugAtlasBaker`, `SlugCpuEvaluator` | Pending |
| Step 2 | `flutter_slug`: Native `flutter_gpu` + WebGL2 `OffscreenCanvas` pipeline and flat/planar3D goldens | Pending |
| Step 3 | Geometric deformers (`cylinderFold`, `curvedPanel`, `wave`) and front-to-back stencil passes | Pending |
| Step 4 | `SlugGlyphMotionModifier`, `autoRetained` cache promotion, debug overlays, `SlugText` widget | Pending |
| Step 5 | `apps/gallery_bench`, Perfetto benchmark gates, soak tests, release hardening | Pending |

## Step 0 Deliverables Checklist

- [x] Ground-truth spec docs (`AGENTS.md`, `docs/spec/01_public_api.md`, `docs/spec/02_golden_and_perf_gates.md`, `docs/STATUS.md`)
- [x] Pub workspace at repo root (`packages/slug_font`, `packages/flutter_slug`, `apps/gallery_bench`)
- [x] Strongly-typed configuration, deformer, motion, tuning, and telemetry types plus Step 1 stubs
- [x] Deterministic open-licensed test fonts vendored in `packages/slug_font/test_assets/`
- [x] `SlugGoldenComparator` and cross-platform smoke golden wired for Impeller and Chrome Wasm
- [x] `.github/workflows/ci.yml` targeting `ubuntu-24.04` (Lavapipe Impeller + headless Chrome Wasm)

## Step 1 Entry Criteria

Begin Step 1 only after all items below pass and Check-In #0 is approved:

1. `dart analyze` reports zero issues across all workspace packages.
2. `packages/slug_font` passes `dart test` (including `OpenTypeTag` vs `harfbuzz_ffi`'s `hb_tag_from_string`) and `dart test -p chrome --compiler dart2wasm`.
3. `packages/flutter_slug` passes `flutter test --enable-impeller` and `flutter test --platform chrome --wasm` (Linux/macOS CI due to Flutter 3.50.4 Windows `_localCanvasKitHandler` path-separator bug).
4. `packages/slug_font` maintains zero Flutter SDK dependencies.
5. Every text file in the repository uses Unix `LF` (`\n`) line endings.
