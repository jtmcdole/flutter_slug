## 0.1.2

 - **FIX**(flutter_slug): upgrade opaque sheet stencils from 8-bit bitmask to 255 monotonic layer IDs ([#12](https://github.com/jtmcdole/flutter_slug/issues/12)). ([b934fe84](https://github.com/jtmcdole/flutter_slug/commit/b934fe84648b66f54acb152f4cd29511d221e40f))
 - **FIX**: render gallery_bench natively via SlugCamera and harden flutter_slug against ancestor scaling & sub-pixel aliasing ([#13](https://github.com/jtmcdole/flutter_slug/issues/13)). ([ab21723a](https://github.com/jtmcdole/flutter_slug/commit/ab21723a64c949c0c4de1d26e269f747217e76a7))
 - **FEAT**(examples): add visor_hud, card_hand, and DartPad 4-step codelab ([#17](https://github.com/jtmcdole/flutter_slug/issues/17)). ([c026f46d](https://github.com/jtmcdole/flutter_slug/commit/c026f46df5f041273b7c00a7a1de7933c3745e96))
 - **DOCS**: add mental model, codelab, and API architecture guides ([#16](https://github.com/jtmcdole/flutter_slug/issues/16)). ([0694cf4a](https://github.com/jtmcdole/flutter_slug/commit/0694cf4a82a74c9cc4cbb0e5a43e6c2938492302))

## 0.1.1

 - **FIX**: resolve pub.dev pana deductions for LICENSE, example, and formatting ([#4](https://github.com/jtmcdole/flutter_slug/issues/4)). ([af054102](https://github.com/jtmcdole/flutter_slug/commit/af0541020176d712b83a74a7cffd8304e4bc0301))

## 0.1.0

* Initial release of `flutter_slug`, a pure-GPU vector typography engine for Flutter based on Eric Lengyel's Slug quadratic Bezier algorithm over `flutter_gpu` (Impeller) on native platforms and zero-PlatformView WebGL2 `OffscreenCanvas` on Web.
* Added `SlugEngine` with incremental `uploadAtlasDelta` dirty-row uploads, `COLRv0`/`COLRv1` gradient and `sbix`/`CBDT` PNG emoji rendering, bounded 4-slot native color ring, single hardware stencil attachment, and 24-entry LRU mesh cache.
* Added closed-form GPU geometric deformers (`SlugDeformer.flat`, `.planar3D`, `.cylinderFold` / `.pageTurn` / `.stickerPeel` / `.scrollUnroll`, `.curvedPanel`, `.wave`) with `LOD1` subdivided meshes and analytical screen-space Jacobians.
* Added orthogonal per-cluster GPU motion (`SlugGlyphMotionModifier.none`, `.clusters`, `.cascade`) with zero steady-state mesh rebuilds.
* Added `SlugText` and multi-layer `SlugScene` widgets featuring ring-isolated retained surface caching (`SlugRenderPolicy.autoRetained`, `.alwaysLiveVector`, `.aggressiveCache`), GPU-deformed ligature selection/caret rendering, deformer-aware `SlugSurfaceHitMapper`, `SlugTelemetryController`, Perfetto `Timeline` spans, and live debug overlays (`.wireframe`, `.bandHeatmap`, `.overdraw`, `.cacheStatus`).
