# flutter_slug Milestone Status

Last updated: 2026-12-31

## Active Milestone

| Step | Scope | Status |
| :--- | :--- | :--- |
| Step 0 | Monorepo bootstrap, spec docs, typed APIs/stubs (multi-face keys, `SlugFontChain`, incremental `SlugAtlasDelta`, color emoji & ligature hit-test contracts), test fonts, golden harness, CI | Ready for Check-In #0 |
| Step 1 | `slug_font`: HarfBuzz FFI/Wasm shaping, `SlugFontChain` fallback, `COLRv0`/`COLRv1`/`sbix`/`CBDT` color emoji decoding, incremental `SlugAtlasAccumulator` (`SlugAtlasDelta`), ligature-aware `SlugTextLayout` hit-testing, `SlugCpuEvaluator` | Pending |
| Step 2 | `flutter_slug`: Native `flutter_gpu` + WebGL2 `OffscreenCanvas` pipeline, incremental `uploadAtlasDelta`, `COLRv0`/`COLRv1` + PNG emoji rendering, flat/planar3D text and emoji goldens | Pending |
| Step 3 | Geometric deformers (`cylinderFold`, `curvedPanel`, `wave`) and front-to-back stencil passes | Pending |
| Step 4 | `SlugGlyphMotionModifier`, `autoRetained` cache promotion, ligature-aware selection/caret UX in `SlugText`, debug overlays | Pending |
| Step 5 | `apps/gallery_bench`, Perfetto benchmark gates, soak tests, release hardening | Pending |

## Step 0 Deliverables Checklist

- [x] Ground-truth spec docs (`AGENTS.md`, `docs/spec/01_public_api.md`, `docs/spec/02_golden_and_perf_gates.md`, `docs/STATUS.md`)
- [x] Pub workspace at repo root (`packages/slug_font`, `packages/flutter_slug`, `apps/gallery_bench`)
- [x] Strongly-typed APIs and Step 1 stubs: `OpenTypeTag`, `SlugGlyphKey`, `SlugFontVariation`, `SlugFontFeatures`, `SlugFontChain`, `SlugAtlasAccumulator` / `SlugAtlasDelta`, `SlugColorGlyph` (`COLRv0`/`COLRv1`/`sbix`/`CBDT`), `SlugTextLayout` (ligature hit-testing), `SlugDeformer`, `SlugGlyphMotionModifier`, `SlugTuning`, `SlugTelemetryController`
- [x] Deterministic open-licensed test fonts vendored in `packages/slug_font/test_assets/`
- [x] `SlugGoldenComparator` and cross-platform smoke golden wired for Impeller and Chrome Wasm
- [x] `.github/workflows/ci.yml` targeting `ubuntu-24.04` (Lavapipe Impeller + headless Chrome Wasm)

## Step 1 Entry Criteria

Begin Step 1 only after all items below pass and Check-In #0 is approved:

1. `dart analyze` reports zero issues across all workspace packages.
2. `packages/slug_font` passes `dart test` (including `OpenTypeTag` vs `harfbuzz_ffi`'s `hb_tag_from_string`, `SlugGlyphKey` 31-bit packing, and `SlugFontChain` fallback tests) and `dart test -p chrome --compiler dart2wasm`.
3. `packages/flutter_slug` passes `flutter test --enable-impeller` and `flutter test --platform chrome --wasm` (Linux/macOS CI due to Flutter 3.50.4 Windows `_localCanvasKitHandler` path-separator bug).
4. `packages/slug_font` maintains zero Flutter SDK dependencies and declares `web: ^1.1.0`.
5. Every text file in the repository uses Unix `LF` (`\n`) line endings.
