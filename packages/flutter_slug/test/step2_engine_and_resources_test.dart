import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_slug/flutter_slug.dart';
import 'package:flutter_slug/src/png_decoder.dart';
import 'package:flutter_slug/src/slug_sprite_atlas.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slug_font/slug_font.dart';

import 'shader_parity_suite_io.dart'
    if (dart.library.js_interop) 'shader_parity_suite_web.dart';
import 'test_font_loader.dart';

const bool _isWeb = bool.fromEnvironment('dart.library.js_interop');

void main() {
  group('Shader & Asset Parity', runShaderAndAssetParityTests);

  group('Step 2 SlugEngine resources, incremental delta, and telemetry', () {
    testWidgets(
      'bounds color ring to tuning.colorRingSlots, evicts LRU mesh cache at '
      'tuning.maxCachedMeshes, and records accurate telemetry',
      (tester) async {
        final ebBytes = await tester.runAsync(
          () => loadSlugTestFontBytes('EBGaramond.ttf'),
        );
        final cbdtBytes = await tester.runAsync(
          () => loadSlugTestFontBytes('NotoColorEmoji-CBDT-subset.ttf'),
        );

        final eb = await tester.runAsync(
          () => SlugFontFace.loadFromBytes(ebBytes!),
        );
        final cbdt = await tester.runAsync(
          () => SlugFontFace.loadFromBytes(cbdtBytes!),
        );
        const tuning = SlugTuning(
          colorRingSlots: 4,
          maxCachedMeshes: 3,
          bandCount: 16,
        );
        final engine = await tester.runAsync(
          () => SlugEngine.create(tuning: tuning),
        );
        final telemetry = SlugTelemetryController(capacity: 32)..startCapture();

        addTearDown(() {
          telemetry.dispose();
          engine!.dispose();
          eb!.dispose();
          cbdt!.dispose();
        });

        expect(engine!.isDisposed, isFalse);
        expect(
          engine.backend,
          equals(
            _isWeb
                ? SlugGpuBackend.webGl2Offscreen
                : SlugGpuBackend.flutterGpuImpeller,
          ),
        );

        // Render 12 frames of "office" ('o', 'ffi', 'c', 'e' => 4 visible glyphs)
        // and verify color ring never exceeds tuning.colorRingSlots.
        final chain = SlugFontChain.single(eb!);
        final officeLayout = SlugTextLayout.layout(
          text: 'office',
          fontChain: chain,
          fontSize: 32.0,
        );
        engine.ensureLayoutBaked(officeLayout);

        for (var i = 0; i < 12; i++) {
          final img = engine.renderFrame(
            logicalSize: const Size(200, 60),
            devicePixelRatio: 2.0,
            deformer: const SlugDeformer.flat(),
            layout: officeLayout,
            tuning: tuning,
            telemetry: telemetry,
          );
          expect(img, isNotNull);
          expect(img!.width, equals(400));
          expect(img.height, equals(120));
          img.dispose();
        }

        expect(engine.colorRingTextureCount, lessThanOrEqualTo(4));
        if (!_isWeb) {
          expect(engine.colorRingTextureCount, equals(4));
        } else {
          expect(engine.colorRingTextureCount, equals(1));
        }

        final latest = telemetry.latest!;
        expect(latest.glyphCount, equals(4));
        expect(latest.triangleCount, equals(8));
        expect(latest.drawCallCount, equals(1));
        expect(latest.framebufferWidth, equals(400));
        expect(latest.framebufferHeight, equals(120));
        expect(latest.renderPath, equals(SlugRenderPath.liveVector));
        expect(latest.backend, equals(engine.backend));
        expect(latest.cpuEncodeMs, greaterThanOrEqualTo(0.0));

        // Exercise LRU mesh cache eviction across 8 distinct keys (> maxCachedMeshes = 3).
        for (var k = 0; k < 8; k++) {
          final text = 'Line $k';
          final layout = SlugTextLayout.layout(
            text: text,
            fontChain: chain,
            fontSize: 24.0,
          );
          engine.ensureLayoutBaked(layout);
          final img = engine.renderFrame(
            logicalSize: const Size(200, 60),
            devicePixelRatio: 1.0,
            deformer: const SlugDeformer.flat(),
            layout: layout,
            meshCacheKey: 'lru_key_$k',
            tuning: tuning,
          );
          expect(img, isNotNull);
          img!.dispose();
          expect(engine.cachedMeshCount, lessThanOrEqualTo(3));
        }
        expect(engine.cachedMeshCount, equals(3));

        // Verify sequential ensureLayoutBaked calls retain ALL glyphs across
        // sibling layouts without overwriting earlier rows.
        final secondLayout = SlugTextLayout.layout(
          text: 'The Maltese Falcon',
          fontChain: chain,
          fontSize: 32.0,
        );
        engine.ensureLayoutBaked(secondLayout);
        final sharedAtlas = engine.currentAtlas!;
        for (final g in officeLayout.glyphs) {
          expect(sharedAtlas.glyphs.containsKey(g.key), isTrue);
        }
        for (final g in secondLayout.glyphs) {
          expect(sharedAtlas.glyphs.containsKey(g.key), isTrue);
        }

        // Verify mixed vector + CBDT PNG bitmap sprite issues 2 draw calls.
        final mixedChain = SlugFontChain(primary: eb, fallbacks: [cbdt!]);
        final mixedLayout = SlugTextLayout.layout(
          text: 'A🔥',
          fontChain: mixedChain,
          fontSize: 32.0,
        );
        engine.ensureLayoutBaked(mixedLayout);
        final mixedImg = engine.renderFrame(
          logicalSize: const Size(160, 64),
          devicePixelRatio: 1.0,
          deformer: const SlugDeformer.flat(),
          layout: mixedLayout,
          telemetry: telemetry,
        );
        expect(mixedImg, isNotNull);
        mixedImg!.dispose();
        expect(telemetry.latest!.glyphCount, equals(2));
        expect(telemetry.latest!.triangleCount, equals(4));
        expect(telemetry.latest!.drawCallCount, equals(2));

        // Verify dispose idempotency and post-dispose StateError.
        engine.dispose();
        engine.dispose();
        expect(engine.isDisposed, isTrue);
        expect(
          () => engine.renderFrame(
            logicalSize: const Size(64, 64),
            devicePixelRatio: 1.0,
            deformer: const SlugDeformer.flat(),
          ),
          throwsStateError,
        );
      },
    );

    testWidgets(
      'performs incremental uploadAtlasDelta without full texture reallocation '
      'across FiraCode Light and Bold siblings',
      (tester) async {
        final firaBytes = await tester.runAsync(
          () => loadSlugTestFontBytes('FiraCode-VariableFont_wght.ttf'),
        );
        final light = await tester.runAsync(
          () => SlugFontFace.loadFromBytes(
            firaBytes!,
            variations: const [SlugFontVariation.weight(300)],
          ),
        );
        final bold = light!.withVariations(const [
          SlugFontVariation.weight(700),
        ]);
        final engine = await tester.runAsync(() => SlugEngine.create());

        addTearDown(() {
          engine!.dispose();
          light.dispose();
          bold.dispose();
        });

        final acc = SlugAtlasAccumulator();
        final lightLayout = SlugTextLayout.layout(
          text: 'a !== b => c',
          fontChain: SlugFontChain.single(light),
          fontSize: 36.0,
        );
        final boldLayout = SlugTextLayout.layout(
          text: 'a !== b => c',
          fontChain: SlugFontChain.single(bold),
          fontSize: 36.0,
        );

        final d1 = acc.append(light, [
          for (final g in lightLayout.glyphs) g.glyphId,
        ]);
        expect(d1.isEmpty, isFalse);
        engine!.uploadAtlas(acc.snapshot());
        expect(engine.fullAtlasUploadCount, equals(1));
        expect(engine.deltaAtlasUploadCount, equals(0));

        // Render Light frame first so its mesh enters the cache.
        final img1 = engine.renderFrame(
          logicalSize: const Size(360, 64),
          devicePixelRatio: 1.0,
          deformer: const SlugDeformer.flat(),
          layout: lightLayout,
        );
        expect(img1, isNotNull);
        img1!.dispose();

        // Incremental append of Bold sibling glyphs (same glyphIds, new faceId)
        // stays on row 0 and must trigger partial-row upload without reallocation.
        final d2 = acc.append(bold, [
          for (final g in boldLayout.glyphs) g.glyphId,
        ]);
        expect(d2.isEmpty, isFalse);
        expect(d2.curveTextureResized, isFalse);
        expect(d2.bandTextureResized, isFalse);

        engine.uploadAtlasDelta(acc.snapshot(), d2);
        expect(engine.fullAtlasUploadCount, equals(1));
        expect(engine.deltaAtlasUploadCount, equals(1));

        // No-op delta must not increment upload counts.
        engine.uploadAtlasDelta(acc.snapshot(), SlugAtlasDelta.empty);
        expect(engine.deltaAtlasUploadCount, equals(1));

        final img2 = engine.renderFrame(
          logicalSize: const Size(360, 64),
          devicePixelRatio: 1.0,
          deformer: SlugDeformer.planar3D(
            transform: Matrix4.identity()
              ..translateByDouble(180.0, 32.0, 0.0, 1.0)
              ..setEntry(3, 2, 0.001)
              ..rotateY(0.25)
              ..translateByDouble(-180.0, -32.0, 0.0, 1.0),
            specularIntensity: 0.3,
          ),
          layout: boldLayout,
        );
        expect(img2, isNotNull);
        img2!.dispose();
      },
    );

    testWidgets(
      'decodes CBDT PNG synchronously with premultiplied RGBA invariant and '
      'rasterizes non-srcOver COLRv1 composite fallback cleanly',
      (tester) async {
        final cbdtBytes = await tester.runAsync(
          () => loadSlugTestFontBytes('NotoColorEmoji-CBDT-subset.ttf'),
        );
        final ebBytes = await tester.runAsync(
          () => loadSlugTestFontBytes('EBGaramond.ttf'),
        );
        final cbdt = await tester.runAsync(
          () => SlugFontFace.loadFromBytes(cbdtBytes!),
        );
        final eb = await tester.runAsync(
          () => SlugFontFace.loadFromBytes(ebBytes!),
        );
        addTearDown(() {
          cbdt!.dispose();
          eb!.dispose();
        });

        final fireGid = cbdt!.shape('🔥').first.glyphId;
        final bitmap = cbdt.extractColorGlyph(fireGid)! as SlugBitmapGlyph;
        final decoded = decodePngToPremulRgba(bitmap.pngBytes);

        expect(decoded.width, equals(bitmap.pixelWidth));
        expect(decoded.height, equals(bitmap.pixelHeight));
        expect(
          decoded.premultipliedRgba.length,
          equals(decoded.width * decoded.height * 4),
        );

        var nonTransparentPixels = 0;
        for (var i = 0; i < decoded.premultipliedRgba.length; i += 4) {
          final r = decoded.premultipliedRgba[i];
          final g = decoded.premultipliedRgba[i + 1];
          final b = decoded.premultipliedRgba[i + 2];
          final a = decoded.premultipliedRgba[i + 3];
          expect(r, lessThanOrEqualTo(a));
          expect(g, lessThanOrEqualTo(a));
          expect(b, lessThanOrEqualTo(a));
          if (a > 0) nonTransparentPixels++;
        }
        expect(nonTransparentPixels, greaterThan(1000));

        // Verify non-srcOver COLRv1 composite fallback (e.g. multiply blend).
        final gidO = eb!.shape('O').first.glyphId;
        final gidX = eb.shape('X').first.glyphId;
        final atlas = SlugAtlasBaker().bake(eb, [gidO, gidX]);
        final spriteAtlas = SlugSpriteAtlas();
        final region = spriteAtlas.registerCompositeColrV1(
          baseKey: SlugGlyphKey(eb.faceId, gidO),
          paletteIndex: 0,
          paints: [
            SlugColrV1CompositePaint(
              mode: .multiply,
              backdrop: SlugColrV1SolidPaint(
                glyphKey: SlugGlyphKey(eb.faceId, gidO),
                color: const SlugRgbaColor(255, 200, 40),
              ),
              source: SlugColrV1SolidPaint(
                glyphKey: SlugGlyphKey(eb.faceId, gidX),
                color: const SlugRgbaColor(60, 120, 255),
              ),
            ),
          ],
          atlas: atlas,
          foregroundColor: const ui.Color(0xFF000000),
          tileSize: 64,
        );
        expect(region.width, greaterThan(0));
        expect(region.height, greaterThan(0));
        expect(spriteAtlas.spriteCount, equals(1));
        expect(spriteAtlas.hasPendingUpload, isTrue);
      },
    );
  });
}
