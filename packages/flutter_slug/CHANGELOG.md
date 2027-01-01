## 0.1.1

 - **FIX**: resolve pub.dev pana deductions for LICENSE, example, and formatting ([#4](https://github.com/jtmcdole/flutter_slug/issues/4)). ([af054102](https://github.com/jtmcdole/flutter_slug/commit/af0541020176d712b83a74a7cffd8304e4bc0301))

## 0.1.0

* Initial release of `flutter_slug`, a pure-GPU vector typography engine for Flutter based on Eric Lengyel's Slug quadratic Bezier algorithm over `flutter_gpu` (Impeller) on native platforms and zero-PlatformView WebGL2 `OffscreenCanvas` on Web.
* Added `SlugEngine` with incremental `uploadAtlasDelta` dirty-row uploads, `COLRv0`/`COLRv1` gradient and `sbix`/`CBDT` PNG emoji rendering, bounded 4-slot native color ring, single hardware stencil attachment, and 24-entry LRU mesh cache.
* Added closed-form GPU geometric deformers (`SlugDeformer.flat`, `.planar3D`, `.cylinderFold` / `.pageTurn` / `.stickerPeel` / `.scrollUnroll`, `.curvedPanel`, `.wave`) with `LOD1` subdivided meshes and analytical screen-space Jacobians.
* Added orthogonal per-cluster GPU motion (`SlugGlyphMotionModifier.none`, `.clusters`, `.cascade`) with zero steady-state mesh rebuilds.
* Added `SlugText` and multi-layer `SlugScene` widgets featuring ring-isolated retained surface caching (`SlugRenderPolicy.autoRetained`, `.alwaysLiveVector`, `.aggressiveCache`), GPU-deformed ligature selection/caret rendering, deformer-aware `SlugSurfaceHitMapper`, `SlugTelemetryController`, Perfetto `Timeline` spans, and live debug overlays (`.wireframe`, `.bandHeatmap`, `.overdraw`, `.cacheStatus`).
