import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_slug/flutter_slug.dart';
import 'package:flutter_slug/src/slug_mesh_builder.dart';
import 'package:flutter_slug/src/slug_paint_table.dart';
import 'package:flutter_slug/src/slug_render_plan.dart';
import 'package:flutter_slug/src/slug_sprite_atlas.dart';
import 'package:flutter_slug/src/slug_uniforms.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slug_font/slug_font.dart';

import 'test_font_loader.dart';

const bool _isWeb = bool.fromEnvironment('dart.library.js_interop');

void main() {
  group('Step 3 LOD1 Mesh Builder & Interior Seam Continuity', () {
    testWidgets(
      'emits exact LOD0 (1x1), LOD1 (4x1), and LOD1 (4x2) vertex/triangle '
      'counts with zero interior seam dilation and zero self-intersections',
      (tester) async {
        final ebBytes = await tester.runAsync(
          () => loadSlugTestFontBytes('EBGaramond.ttf'),
        );
        final notoV1Bytes = await tester.runAsync(
          () => loadSlugTestFontBytes('NotoColorEmoji-COLRv1-subset.ttf'),
        );
        final cbdtBytes = await tester.runAsync(
          () => loadSlugTestFontBytes('NotoColorEmoji-CBDT-subset.ttf'),
        );

        final eb = await tester.runAsync(
          () => SlugFontFace.loadFromBytes(ebBytes!),
        );
        final notoV1 = await tester.runAsync(
          () => SlugFontFace.loadFromBytes(notoV1Bytes!),
        );
        final cbdt = await tester.runAsync(
          () => SlugFontFace.loadFromBytes(cbdtBytes!),
        );

        addTearDown(() {
          eb!.dispose();
          notoV1!.dispose();
          cbdt!.dispose();
        });

        // Layout mixing monochrome serif + affine-transformed COLRv1 (🎫) + CBDT PNG (🔥).
        final chain = SlugFontChain(primary: eb!, fallbacks: [notoV1!, cbdt!]);
        final layout = SlugTextLayout.layout(
          text: 'A🎫',
          fontChain: chain,
          fontSize: 40.0,
        );
        final cbdtLayout = SlugTextLayout.layout(
          text: '🔥',
          fontChain: SlugFontChain.single(cbdt),
          fontSize: 40.0,
        );

        final acc = SlugAtlasAccumulator();
        acc.append(eb, [
          for (final g in layout.glyphs)
            if (g.face.faceId == eb.faceId) g.glyphId,
        ]);
        acc.append(notoV1, [
          for (final g in layout.glyphs)
            if (g.face.faceId == notoV1.faceId) g.glyphId,
        ]);
        final atlas = acc.snapshot();

        for (final lod in SlugMeshLod.values) {
          final paintTable = SlugPaintTable();
          final spriteAtlas = SlugSpriteAtlas();

          final vecMesh = SlugMeshBuilder.build(
            lod: lod,
            layout: layout,
            atlas: atlas,
            paintTable: paintTable,
            spriteAtlas: spriteAtlas,
            inkColor: const ui.Color(0xFF1E1A16),
            colorPaletteIndex: 0,
          );

          expect(vecMesh.lod, equals(lod));
          expect(vecMesh.vectorQuadCount, greaterThan(1));
          expect(
            vecMesh.vectorVertexCount,
            equals(vecMesh.vectorQuadCount * lod.vertexCount),
          );
          expect(
            vecMesh.vectorTriangleCount,
            equals(vecMesh.vectorQuadCount * lod.triangleCount),
          );

          final cols = lod.columns;
          final rows = lod.rows;
          final vertsPerQuad = lod.vertexCount;
          const stride = SlugBuiltMesh.vectorFloatsPerVertex;
          final v = vecMesh.vectorVertices;
          final idx = vecMesh.vectorIndices;

          // Verify EVERY quad obeys the Critical Dilation Seam Rule and
          // maintains seam continuity + consistent triangle winding without
          // gaps or self-intersections.
          for (var q = 0; q < vecMesh.vectorQuadCount; q++) {
            final baseVert = q * vertsPerQuad;
            for (var r = 0; r <= rows; r++) {
              final expectedDilateY = r == 0 ? 1.0 : (r == rows ? -1.0 : 0.0);
              for (var c = 0; c <= cols; c++) {
                final expectedDilateX = c == 0
                    ? -1.0
                    : (c == cols ? 1.0 : 0.0);
                final vi = baseVert + r * (cols + 1) + c;
                final f = vi * stride;
                final dilateX = v[f + 4];
                final dilateY = v[f + 5];
                expect(
                  dilateX,
                  equals(expectedDilateX),
                  reason: 'LOD $lod quad $q (r=$r,c=$c) dilateX mismatch',
                );
                expect(
                  dilateY,
                  equals(expectedDilateY),
                  reason: 'LOD $lod quad $q (r=$r,c=$c) dilateY mismatch',
                );

                // Verify interior seams are strictly monotonic in emCoord.
                if (c > 0) {
                  final prevF = (vi - 1) * stride;
                  expect(v[f + 2], greaterThan(v[prevF + 2]));
                  expect(v[f + 3], closeTo(v[prevF + 3], 1e-5));
                }
                if (r > 0) {
                  final aboveF = (vi - (cols + 1)) * stride;
                  expect(v[f + 2], closeTo(v[aboveF + 2], 1e-5));
                  expect(v[f + 3], lessThan(v[aboveF + 3]));
                }
              }
            }

            // Verify adjacent cells across every interior column/row share the
            // exact same vertex indices (zero seam gaps) and have consistent
            // non-degenerate signed area in local space (zero self-intersections).
            final baseIdx = q * lod.triangleCount * 3;
            final cellStride = cols + 1;
            double? refAreaSign;
            for (var r = 0; r < rows; r++) {
              for (var c = 0; c < cols; c++) {
                final cellTriIdx = baseIdx + (r * cols + c) * 6;
                final tl = baseVert + r * cellStride + c;
                final tr = tl + 1;
                final bl = tl + cellStride;
                final br = bl + 1;
                expect(idx[cellTriIdx + 0], equals(tl));
                expect(idx[cellTriIdx + 1], equals(bl));
                expect(idx[cellTriIdx + 2], equals(tr));
                expect(idx[cellTriIdx + 3], equals(tr));
                expect(idx[cellTriIdx + 4], equals(bl));
                expect(idx[cellTriIdx + 5], equals(br));

                for (final tri in [
                  (tl, bl, tr),
                  (tr, bl, br),
                ]) {
                  final ax = v[tri.$1 * stride];
                  final ay = v[tri.$1 * stride + 1];
                  final bx = v[tri.$2 * stride];
                  final by = v[tri.$2 * stride + 1];
                  final cx = v[tri.$3 * stride];
                  final cy = v[tri.$3 * stride + 1];
                  final cross = (bx - ax) * (cy - ay) - (by - ay) * (cx - ax);
                  expect(cross.abs(), greaterThan(1e-6));
                  refAreaSign ??= cross.sign;
                  expect(
                    cross.sign,
                    equals(refAreaSign),
                    reason:
                        'Inverted winding / self-intersection in LOD $lod '
                        'quad $q cell ($r,$c)',
                  );
                }
              }
            }

            // Simulate outward 0.75px vertex dilation on the first quad (plain
            // monochrome glyph 'A') and verify affine slope continuity across
            // outer and interior cells!
            if (q == 0 && cols > 1) {
              const deltaEm = 0.02;
              double dilatedX(int col) {
                final vi = baseVert + col;
                final f = vi * stride;
                final localX = v[f + 0];
                final dilX = v[f + 4];
                final uLocalX = v[f + 6];
                return localX + uLocalX * (dilX * deltaEm);
              }

              double dilatedEmX(int col) {
                final vi = baseVert + col;
                final f = vi * stride;
                return v[f + 2] + v[f + 4] * deltaEm;
              }

              final baseSlope =
                  (dilatedEmX(2) - dilatedEmX(1)) /
                  (dilatedX(2) - dilatedX(1));
              for (var c = 0; c < cols; c++) {
                final cellSlope =
                    (dilatedEmX(c + 1) - dilatedEmX(c)) /
                    (dilatedX(c + 1) - dilatedX(c));
                expect(cellSlope, closeTo(baseSlope, 1e-5));
              }
            }
          }

          // Also verify CBDT PNG sprite quads subdivide cleanly at every LOD.
          final spriteMesh = SlugMeshBuilder.build(
            lod: lod,
            layout: cbdtLayout,
            atlas: atlas,
            paintTable: paintTable,
            spriteAtlas: spriteAtlas,
            inkColor: const ui.Color(0xFF1E1A16),
            colorPaletteIndex: 0,
          );
          expect(spriteMesh.spriteQuadCount, equals(1));
          expect(spriteMesh.spriteVertexCount, equals(lod.vertexCount));
          expect(spriteMesh.spriteTriangleCount, equals(lod.triangleCount));
        }
      },
    );
  });

  group('Step 3 Render Plan & Front-to-Back Stencil Ordering', () {
    test(
      'orders opaque cylinderFold flap -> front -> background with disjoint '
      'stencil masks and cast drop-shadow propagation',
      () {
        const size = ui.Size(600, 400);
        const pageRect = ui.Rect.fromLTWH(40, 20, 520, 360);
        final plan = SlugRenderPlan.build(
          logicalSize: size,
          layers: [
            const SlugLayer(
              deformer: SlugDeformer.flat(),
              sheetColor: ui.Color(0xFFFAF6EE),
              sheetRect: pageRect,
            ),
            SlugLayer(
              deformer: SlugDeformer.pageTurn(
                progress: 0.42,
                radius: 44.0,
                tiltDegrees: 12.0,
              ),
              sheetColor: const ui.Color(0xFFFAF6EE),
              backSheetColor: const ui.Color(0xFFF3ECE0),
              sheetRect: pageRect,
            ),
          ],
        );

        expect(plan.usesStencil, isTrue);
        expect(plan.subPasses, hasLength(3));

        // Sub-pass 0: Overturned flap (bit 0x01, readMask 0x00).
        final flap = plan.subPasses[0];
        expect(flap.layerMode, equals(2.0));
        expect(flap.curlActive, equals(1.0));
        expect(flap.sheetStencil.mode, equals(SlugStencilMode.stampOpaqueSheet));
        expect(flap.sheetStencil.reference, equals(0x01));
        expect(flap.sheetStencil.readMask, equals(0x00));
        expect(flap.sheetStencil.writeMask, equals(0x01));
        expect(flap.inkStencil.mode, equals(SlugStencilMode.matchSheetBit));
        expect(flap.inkStencil.reference, equals(0x01));
        expect(flap.inkStencil.readMask, equals(0x01));

        // Sub-pass 1: Curling front face (bit 0x02, rejects 0x01).
        final front = plan.subPasses[1];
        expect(front.layerMode, equals(1.0));
        expect(front.curlActive, equals(1.0));
        expect(front.sheetStencil.reference, equals(0x02));
        expect(front.sheetStencil.readMask, equals(0x01));
        expect(front.sheetStencil.writeMask, equals(0x02));
        expect(front.inkStencil.reference, equals(0x02));
        expect(front.inkStencil.readMask, equals(0x03));

        // Sub-pass 2: Flat background page (bit 0x04, rejects 0x03, receives drop shadow).
        final bg = plan.subPasses[2];
        expect(bg.layerMode, equals(0.0));
        expect(bg.curlActive, equals(0.0));
        expect(bg.curlShadow, isNotNull);
        expect(bg.curlShadow!.isActive, isTrue);
        expect(bg.sheetStencil.reference, equals(0x04));
        expect(bg.sheetStencil.readMask, equals(0x03));
        expect(bg.sheetStencil.writeMask, equals(0x04));
        expect(bg.inkStencil.reference, equals(0x04));
        expect(bg.inkStencil.readMask, equals(0x07));
      },
    );

    test(
      'culls overturned ink on single-sided stickerPeel while preserving '
      'backing sheet stencil mask and honors explicit foldOrigin',
      () {
        const size = ui.Size(500, 300);
        const rect = ui.Rect.fromLTWH(50, 30, 400, 240);
        final peelPlan = SlugRenderPlan.build(
          logicalSize: size,
          layers: [
            SlugLayer(
              deformer: SlugDeformer.stickerPeel(progress: 0.38, radius: 28.0),
              sheetColor: const ui.Color(0xFFFFF4D6),
              backSheetColor: const ui.Color(0xFFE5DFD5),
              sheetRect: rect,
            ),
          ],
        );

        expect(peelPlan.subPasses, hasLength(2));
        expect(peelPlan.subPasses[0].layerMode, equals(2.0));
        expect(peelPlan.subPasses[0].sheetColor, equals(const ui.Color(0xFFE5DFD5)));
        expect(peelPlan.subPasses[0].inkLayout, isNull);
        expect(peelPlan.subPasses[1].layerMode, equals(1.0));

        // Explicit foldOrigin override.
        final explicitFold = SlugUniformPacking.resolveCylinderFold(
          const SlugDeformer.cylinderFold(
                progress: 0.0,
                radius: 40.0,
                angleRadians: 0.0,
                foldOrigin: ui.Offset(300.0, 150.0),
              )
              as SlugCylinderFoldDeformer,
          rect,
        );
        expect(explicitFold.foldOriginX, equals(300.0));
        expect(explicitFold.foldOriginY, equals(150.0));
        expect(explicitFold.isActive, isTrue);
        expect(explicitFold.maxCurlS, closeTo(150.0, 1e-6));
      },
    );
  });

  group('Step 3 GPU Telemetry LOD Counts, Stencil Occlusion & Resize Safety', () {
    testWidgets(
      'records exact LOD triangle counts across all 5 deformers and tracks '
      'stencil buffer resizing without leaking textures',
      (tester) async {
        final ebBytes = await tester.runAsync(
          () => loadSlugTestFontBytes('EBGaramond.ttf'),
        );
        final eb = await tester.runAsync(
          () => SlugFontFace.loadFromBytes(ebBytes!),
        );
        const tuning = SlugTuning(
          colorRingSlots: 4,
          maxCachedMeshes: 16,
          bandCount: 16,
        );
        final engine = await tester.runAsync(
          () => SlugEngine.create(tuning: tuning),
        );
        final telemetry = SlugTelemetryController(capacity: 64)..startCapture();

        addTearDown(() {
          telemetry.dispose();
          engine!.dispose();
          eb!.dispose();
        });

        expect(engine!.stencilTextureCount, equals(0));
        expect(engine.colorRingTextureCount, equals(0));

        // "office" shapes to 4 visible monochrome glyphs: 'o', 'ffi', 'c', 'e'.
        final layout = SlugTextLayout.layout(
          text: 'office',
          fontChain: SlugFontChain.single(eb!),
          fontSize: 32.0,
        );
        engine.ensureLayoutBaked(layout);

        // 1. Flat -> LOD0 1x1 -> 2 tris/quad (4 * 2 = 8 tris).
        final flatImg = engine.renderFrame(
          logicalSize: const Size(240, 80),
          devicePixelRatio: 1.0,
          deformer: const SlugDeformer.flat(),
          layout: layout,
          telemetry: telemetry,
        );
        expect(flatImg, isNotNull);
        flatImg!.dispose();
        expect(telemetry.latest!.glyphCount, equals(4));
        expect(telemetry.latest!.triangleCount, equals(8));
        expect(telemetry.latest!.drawCallCount, equals(1));

        // 2. Planar3D -> LOD0 1x1 -> 2 tris/quad (4 * 2 = 8 tris).
        final planarImg = engine.renderFrame(
          logicalSize: const Size(240, 80),
          devicePixelRatio: 1.0,
          deformer: SlugDeformer.planar3D(
            transform: Matrix4.identity()..rotateY(0.2),
            specularIntensity: 0.25,
          ),
          layout: layout,
          telemetry: telemetry,
        );
        expect(planarImg, isNotNull);
        planarImg!.dispose();
        expect(telemetry.latest!.glyphCount, equals(4));
        expect(telemetry.latest!.triangleCount, equals(8));
        expect(telemetry.latest!.drawCallCount, equals(1));

        // 3. CylinderFold (single-sided stickerPeel) -> LOD1 4x1 -> 8 tris/quad (4 * 8 = 32 tris).
        final peelImg = engine.renderFrame(
          logicalSize: const Size(240, 80),
          devicePixelRatio: 1.0,
          deformer: SlugDeformer.stickerPeel(progress: 0.35, radius: 28.0),
          layout: layout,
          telemetry: telemetry,
        );
        expect(peelImg, isNotNull);
        peelImg!.dispose();
        expect(telemetry.latest!.glyphCount, equals(4));
        expect(telemetry.latest!.triangleCount, equals(32));
        expect(telemetry.latest!.drawCallCount, equals(1));

        // 4. CylinderFold (double-sided pageTurn) -> 2 horizon passes x 8 tris/quad.
        final turnImg = engine.renderFrame(
          logicalSize: const Size(240, 80),
          devicePixelRatio: 1.0,
          deformer: SlugDeformer.pageTurn(progress: 0.42, radius: 44.0),
          layout: layout,
          telemetry: telemetry,
        );
        expect(turnImg, isNotNull);
        turnImg!.dispose();
        expect(telemetry.latest!.drawCallCount, equals(2));
        expect(telemetry.latest!.triangleCount, equals(64));

        // 5. CurvedPanel -> LOD1 4x1 -> 8 tris/quad (4 * 8 = 32 tris).
        final curvedImg = engine.renderFrame(
          logicalSize: const Size(240, 80),
          devicePixelRatio: 1.0,
          deformer: const SlugDeformer.curvedPanel(
            radius: 340.0,
            arcRadians: 1.05,
            verticalCurvature: 0.18,
          ),
          layout: layout,
          telemetry: telemetry,
        );
        expect(curvedImg, isNotNull);
        curvedImg!.dispose();
        expect(telemetry.latest!.glyphCount, equals(4));
        expect(telemetry.latest!.triangleCount, equals(32));
        expect(telemetry.latest!.drawCallCount, equals(1));

        // 6. Wave -> LOD1 4x2 -> 16 tris/quad (4 * 16 = 64 tris).
        final waveImg = engine.renderFrame(
          logicalSize: const Size(240, 80),
          devicePixelRatio: 1.0,
          deformer: const SlugDeformer.wave(
            amplitude: 16.0,
            wavelength: 220.0,
            phase: 0.8,
            angleRadians: 0.15,
          ),
          layout: layout,
          telemetry: telemetry,
        );
        expect(waveImg, isNotNull);
        waveImg!.dispose();
        expect(telemetry.latest!.glyphCount, equals(4));
        expect(telemetry.latest!.triangleCount, equals(64));
        expect(telemetry.latest!.drawCallCount, equals(1));

        // 7. Resize across 6 framebuffer dimensions & DPRs: stencil buffer
        // tracks color-ring size 1:1 with zero texture leakage.
        const resizeSteps = <(Size, double)>[
          (Size(320, 180), 1.5),
          (Size(480, 270), 2.0),
          (Size(160, 90), 1.0),
          (Size(640, 360), 1.0),
          (Size(256, 144), 2.0),
          (Size(400, 220), 1.0),
        ];

        for (final (size, dpr) in resizeSteps) {
          final expectedW = (size.width * dpr).ceil();
          final expectedH = (size.height * dpr).ceil();
          for (var f = 0; f < 3; f++) {
            final img = engine.renderLayers(
              logicalSize: size,
              devicePixelRatio: dpr,
              backgroundColor: const ui.Color(0xFF1A1D24),
              layers: [
                SlugLayer(
                  deformer: const SlugDeformer.flat(),
                  layout: layout,
                  sheetColor: const ui.Color(0xFFFAF6EE),
                ),
                SlugLayer(
                  deformer: SlugDeformer.pageTurn(
                    progress: 0.40,
                    radius: 36.0,
                  ),
                  layout: layout,
                  sheetColor: const ui.Color(0xFFFAF6EE),
                  backSheetColor: const ui.Color(0xFFF0E8DA),
                ),
              ],
            );
            expect(img, isNotNull);
            expect(img!.width, equals(expectedW));
            expect(img.height, equals(expectedH));
            img.dispose();
          }

          expect(engine.stencilTextureCount, equals(1));
          expect(engine.stencilTextureWidth, equals(expectedW));
          expect(engine.stencilTextureHeight, equals(expectedH));
          expect(engine.framebufferWidth, equals(expectedW));
          expect(engine.framebufferHeight, equals(expectedH));
          if (!_isWeb) {
            expect(engine.colorRingTextureCount, equals(4));
          } else {
            expect(engine.colorRingTextureCount, equals(1));
          }
        }

        // 8. Live GPU pixel-level hardware stencil occlusion check:
        // Foreground right-half opaque green sheet MUST completely occlude
        // red background sheet underneath while left half reveals red.
        final occlImg = engine.renderLayers(
          logicalSize: const Size(120, 60),
          devicePixelRatio: 1.0,
          backgroundColor: const ui.Color(0xFF000000),
          layers: const [
            SlugLayer(
              deformer: SlugDeformer.flat(),
              sheetColor: ui.Color(0xFFFF0000),
              sheetRect: ui.Rect.fromLTWH(0, 0, 120, 60),
            ),
            SlugLayer(
              deformer: SlugDeformer.flat(),
              sheetColor: ui.Color(0xFF00FF00),
              sheetRect: ui.Rect.fromLTWH(60, 0, 60, 60),
            ),
          ],
        );
        expect(occlImg, isNotNull);
        final rgba = await tester.runAsync(
          () => occlImg!.toByteData(format: ui.ImageByteFormat.rawRgba),
        );
        occlImg!.dispose();
        expect(rgba, isNotNull);

        int pxOffset(int x, int y) => (y * 120 + x) * 4;
        // Left half pixel (30, 30) -> red background visible.
        final leftOff = pxOffset(30, 30);
        expect(rgba!.getUint8(leftOff + 0), greaterThan(240));
        expect(rgba.getUint8(leftOff + 1), lessThan(15));
        // Right half pixel (90, 30) -> pure green foreground occludes red.
        final rightOff = pxOffset(90, 30);
        expect(rgba.getUint8(rightOff + 0), lessThan(15));
        expect(rgba.getUint8(rightOff + 1), greaterThan(240));

        engine.dispose();
        expect(engine.stencilTextureCount, equals(0));
        expect(engine.colorRingTextureCount, equals(0));
      },
    );
  });
}
