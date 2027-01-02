import 'dart:ffi' as ffi;
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:harfbuzz_ffi/harfbuzz_ffi_bindings.dart';

import 'color_glyph.dart';
import 'font_variation.dart';
import 'harfbuzz_common.dart';
import 'shaping_types.dart';
import 'slug_font_face.dart';
import 'slug_glyph_key.dart';

/// Loads a [SlugFontFace] from raw font [bytes] backed by native `harfbuzz_ffi`.
///
/// The Web-only [wasmUri] parameter is ignored on native IO platforms.
Future<SlugFontFace> loadFontFaceFromBytes(
  Uint8List bytes, {
  List<SlugFontVariation> variations = const [],
  Uri? wasmUri,
}) async {
  return _SlugHarfBuzzIoFace.fromBytes(bytes, variations: variations);
}

final class _SharedNativeFace {
  _SharedNativeFace({
    required this.blob,
    required this.face,
    required this.upem,
    required this.hasPaint,
    required this.hasLayers,
    required this.hasPng,
  });

  final ffi.Pointer<hb_blob_t> blob;
  final ffi.Pointer<hb_face_t> face;
  final int upem;
  final bool hasPaint;
  final bool hasLayers;
  final bool hasPng;

  int _refCount = 1;

  void retain() {
    if (_refCount <= 0) {
      throw StateError('Cannot retain a disposed native HarfBuzz face.');
    }
    _refCount++;
  }

  void release() {
    _refCount--;
    if (_refCount == 0) {
      hb_face_destroy(face);
      hb_blob_destroy(blob);
    }
  }
}

final class _SlugHarfBuzzIoFace implements SlugLigatureCaretFace {
  _SlugHarfBuzzIoFace._({
    required this.faceId,
    required _SharedNativeFace shared,
    required ffi.Pointer<hb_font_t> font,
    required this.metrics,
    required List<SlugFontVariation> variations,
  }) : _shared = shared,
       _font = font,
       _invUpem = 1.0 / shared.upem,
       variations = List<SlugFontVariation>.unmodifiable(variations) {
    _buffer = hb_buffer_create();
    _initDrawFuncs();
  }

  factory _SlugHarfBuzzIoFace.fromBytes(
    Uint8List bytes, {
    List<SlugFontVariation> variations = const [],
  }) {
    if (bytes.isEmpty) {
      throw ArgumentError('Font byte buffer must not be empty.');
    }
    final blob = using((arena) {
      final nativeBytes = arena<ffi.Uint8>(bytes.length);
      nativeBytes.asTypedList(bytes.length).setAll(0, bytes);
      return hb_blob_create_or_fail(
        nativeBytes.cast(),
        bytes.length,
        hb_memory_mode_t.HB_MEMORY_MODE_DUPLICATE,
        ffi.nullptr,
        ffi.nullptr,
      );
    });
    if (blob == ffi.nullptr) {
      throw StateError('HarfBuzz failed to create blob from font bytes.');
    }

    final face = hb_face_create(blob, 0);
    if (face == ffi.nullptr) {
      hb_blob_destroy(blob);
      throw StateError('HarfBuzz failed to create face from blob.');
    }

    final upem = hb_face_get_upem(face);
    if (upem <= 0) {
      hb_face_destroy(face);
      hb_blob_destroy(blob);
      throw StateError('Invalid font UPEM: $upem');
    }

    final shared = _SharedNativeFace(
      blob: blob,
      face: face,
      upem: upem,
      hasPaint: hb_ot_color_has_paint(face) != 0,
      hasLayers: hb_ot_color_has_layers(face) != 0,
      hasPng: hb_ot_color_has_png(face) != 0,
    );

    try {
      return _createForShared(shared, variations: variations);
    } catch (_) {
      shared.release();
      rethrow;
    }
  }

  static _SlugHarfBuzzIoFace _createForShared(
    _SharedNativeFace shared, {
    required List<SlugFontVariation> variations,
  }) {
    final font = hb_font_create(shared.face);
    if (font == ffi.nullptr) {
      throw StateError('HarfBuzz failed to create font from face.');
    }
    try {
      hb_font_set_scale(font, shared.upem, shared.upem);

      if (variations.isNotEmpty) {
        using((arena) {
          final vars = arena<hb_variation_t>(variations.length);
          for (var i = 0; i < variations.length; i++) {
            final v = variations[i];
            (vars + i).ref
              ..tag = v.tag.hbTag
              ..value = v.value;
          }
          hb_font_set_variations(font, vars, variations.length);
        });
      }

      final invUpem = 1.0 / shared.upem;
      final metrics = using((arena) {
        final extents = arena<hb_font_extents_t>();
        final ok = hb_font_get_h_extents(font, extents);
        if (ok != 0) {
          return SlugFontMetrics(
            upem: shared.upem,
            ascender: extents.ref.ascender * invUpem,
            descender: extents.ref.descender * invUpem,
            lineGap: extents.ref.line_gap * invUpem,
          );
        }
        return SlugFontMetrics(
          upem: shared.upem,
          ascender: 0.85,
          descender: -0.25,
          lineGap: 0.1,
        );
      });

      final faceId = allocateSlugFaceId();
      return _SlugHarfBuzzIoFace._(
        faceId: faceId,
        shared: shared,
        font: font,
        metrics: metrics,
        variations: variations,
      );
    } catch (_) {
      hb_font_destroy(font);
      rethrow;
    }
  }

  @override
  final int faceId;

  @override
  final SlugFontMetrics metrics;

  @override
  final List<SlugFontVariation> variations;

  final _SharedNativeFace _shared;
  final ffi.Pointer<hb_font_t> _font;
  final double _invUpem;
  late final ffi.Pointer<hb_buffer_t> _buffer;
  late final ffi.Pointer<hb_draw_funcs_t> _drawFuncs;

  late final ffi.NativeCallable<hb_draw_move_to_func_tFunction> _moveToCb;
  late final ffi.NativeCallable<hb_draw_line_to_func_tFunction> _lineToCb;
  late final ffi.NativeCallable<hb_draw_quadratic_to_func_tFunction> _quadToCb;
  late final ffi.NativeCallable<hb_draw_cubic_to_func_tFunction> _cubicToCb;
  late final ffi.NativeCallable<hb_draw_close_path_func_tFunction> _closePathCb;

  // Lazily initialized only when extracting COLRv1 paint graphs.
  ffi.Pointer<hb_paint_funcs_t>? _paintFuncs;
  ffi.NativeCallable<hb_paint_push_transform_func_tFunction>? _pushTransformCb;
  ffi.NativeCallable<hb_paint_pop_transform_func_tFunction>? _popTransformCb;
  ffi.NativeCallable<hb_paint_color_glyph_func_tFunction>? _colorGlyphCb;
  ffi.NativeCallable<hb_paint_push_clip_glyph_func_tFunction>? _pushClipGlyphCb;
  ffi.NativeCallable<hb_paint_push_clip_rectangle_func_tFunction>?
  _pushClipRectCb;
  ffi.NativeCallable<hb_paint_pop_clip_func_tFunction>? _popClipCb;
  ffi.NativeCallable<hb_paint_color_func_tFunction>? _paintColorCb;
  ffi.NativeCallable<hb_paint_linear_gradient_func_tFunction>? _linearGradCb;
  ffi.NativeCallable<hb_paint_radial_gradient_func_tFunction>? _radialGradCb;
  ffi.NativeCallable<hb_paint_sweep_gradient_func_tFunction>? _sweepGradCb;
  ffi.NativeCallable<hb_paint_push_group_func_tFunction>? _pushGroupCb;
  ffi.NativeCallable<hb_paint_pop_group_func_tFunction>? _popGroupCb;

  final Map<int, SlugGlyphOutline> _outlineCache = {};
  final Map<int, List<SlugRgbaColor>> _paletteCache = {};
  bool _disposed = false;

  SlugOutlineBuilder? _activeOutline;
  SlugColrV1PaintCollector? _activePaint;

  void _initDrawFuncs() {
    _drawFuncs = hb_draw_funcs_create();
    _moveToCb = ffi.NativeCallable<hb_draw_move_to_func_tFunction>.isolateLocal(
      _onMoveTo,
    );
    _lineToCb = ffi.NativeCallable<hb_draw_line_to_func_tFunction>.isolateLocal(
      _onLineTo,
    );
    _quadToCb =
        ffi.NativeCallable<hb_draw_quadratic_to_func_tFunction>.isolateLocal(
          _onQuadraticTo,
        );
    _cubicToCb =
        ffi.NativeCallable<hb_draw_cubic_to_func_tFunction>.isolateLocal(
          _onCubicTo,
        );
    _closePathCb =
        ffi.NativeCallable<hb_draw_close_path_func_tFunction>.isolateLocal(
          _onClosePath,
        );

    hb_draw_funcs_set_move_to_func(
      _drawFuncs,
      _moveToCb.nativeFunction,
      ffi.nullptr,
      ffi.nullptr,
    );
    hb_draw_funcs_set_line_to_func(
      _drawFuncs,
      _lineToCb.nativeFunction,
      ffi.nullptr,
      ffi.nullptr,
    );
    hb_draw_funcs_set_quadratic_to_func(
      _drawFuncs,
      _quadToCb.nativeFunction,
      ffi.nullptr,
      ffi.nullptr,
    );
    hb_draw_funcs_set_cubic_to_func(
      _drawFuncs,
      _cubicToCb.nativeFunction,
      ffi.nullptr,
      ffi.nullptr,
    );
    hb_draw_funcs_set_close_path_func(
      _drawFuncs,
      _closePathCb.nativeFunction,
      ffi.nullptr,
      ffi.nullptr,
    );
    hb_draw_funcs_make_immutable(_drawFuncs);
  }

  ffi.Pointer<hb_paint_funcs_t> _ensurePaintFuncs() {
    final existing = _paintFuncs;
    if (existing != null) {
      return existing;
    }
    final pf = hb_paint_funcs_create();
    _pushTransformCb =
        ffi.NativeCallable<hb_paint_push_transform_func_tFunction>.isolateLocal(
          _onPushTransform,
        );
    _popTransformCb =
        ffi.NativeCallable<hb_paint_pop_transform_func_tFunction>.isolateLocal(
          _onPopTransform,
        );
    _colorGlyphCb =
        ffi.NativeCallable<hb_paint_color_glyph_func_tFunction>.isolateLocal(
          _onColorGlyph,
          exceptionalReturn: 0,
        );
    _pushClipGlyphCb =
        ffi.NativeCallable<
          hb_paint_push_clip_glyph_func_tFunction
        >.isolateLocal(_onPushClipGlyph);
    _pushClipRectCb =
        ffi.NativeCallable<
          hb_paint_push_clip_rectangle_func_tFunction
        >.isolateLocal(_onPushClipRect);
    _popClipCb =
        ffi.NativeCallable<hb_paint_pop_clip_func_tFunction>.isolateLocal(
          _onPopClip,
        );
    _paintColorCb =
        ffi.NativeCallable<hb_paint_color_func_tFunction>.isolateLocal(
          _onPaintColor,
        );
    _linearGradCb =
        ffi.NativeCallable<
          hb_paint_linear_gradient_func_tFunction
        >.isolateLocal(_onLinearGradient);
    _radialGradCb =
        ffi.NativeCallable<
          hb_paint_radial_gradient_func_tFunction
        >.isolateLocal(_onRadialGradient);
    _sweepGradCb =
        ffi.NativeCallable<hb_paint_sweep_gradient_func_tFunction>.isolateLocal(
          _onSweepGradient,
        );
    _pushGroupCb =
        ffi.NativeCallable<hb_paint_push_group_func_tFunction>.isolateLocal(
          _onPushGroup,
        );
    _popGroupCb =
        ffi.NativeCallable<hb_paint_pop_group_func_tFunction>.isolateLocal(
          _onPopGroup,
        );

    hb_paint_funcs_set_push_transform_func(
      pf,
      _pushTransformCb!.nativeFunction,
      ffi.nullptr,
      ffi.nullptr,
    );
    hb_paint_funcs_set_pop_transform_func(
      pf,
      _popTransformCb!.nativeFunction,
      ffi.nullptr,
      ffi.nullptr,
    );
    hb_paint_funcs_set_color_glyph_func(
      pf,
      _colorGlyphCb!.nativeFunction,
      ffi.nullptr,
      ffi.nullptr,
    );
    hb_paint_funcs_set_push_clip_glyph_func(
      pf,
      _pushClipGlyphCb!.nativeFunction,
      ffi.nullptr,
      ffi.nullptr,
    );
    hb_paint_funcs_set_push_clip_rectangle_func(
      pf,
      _pushClipRectCb!.nativeFunction,
      ffi.nullptr,
      ffi.nullptr,
    );
    hb_paint_funcs_set_pop_clip_func(
      pf,
      _popClipCb!.nativeFunction,
      ffi.nullptr,
      ffi.nullptr,
    );
    hb_paint_funcs_set_color_func(
      pf,
      _paintColorCb!.nativeFunction,
      ffi.nullptr,
      ffi.nullptr,
    );
    hb_paint_funcs_set_linear_gradient_func(
      pf,
      _linearGradCb!.nativeFunction,
      ffi.nullptr,
      ffi.nullptr,
    );
    hb_paint_funcs_set_radial_gradient_func(
      pf,
      _radialGradCb!.nativeFunction,
      ffi.nullptr,
      ffi.nullptr,
    );
    hb_paint_funcs_set_sweep_gradient_func(
      pf,
      _sweepGradCb!.nativeFunction,
      ffi.nullptr,
      ffi.nullptr,
    );
    hb_paint_funcs_set_push_group_func(
      pf,
      _pushGroupCb!.nativeFunction,
      ffi.nullptr,
      ffi.nullptr,
    );
    hb_paint_funcs_set_pop_group_func(
      pf,
      _popGroupCb!.nativeFunction,
      ffi.nullptr,
      ffi.nullptr,
    );
    hb_paint_funcs_make_immutable(pf);
    _paintFuncs = pf;
    return pf;
  }

  @override
  bool hasGlyph(int rune, {int? variationSelector}) {
    _checkNotDisposed();
    if (rune < 0 || rune > 0x10FFFF) {
      return false;
    }
    return using((arena) {
      final glyphPtr = arena<hb_codepoint_t>();
      final ok = variationSelector != null
          ? hb_font_get_variation_glyph(
              _font,
              rune,
              variationSelector,
              glyphPtr,
            )
          : hb_font_get_nominal_glyph(_font, rune, glyphPtr);
      return ok != 0 && glyphPtr.value != 0;
    });
  }

  @override
  List<SlugShapedGlyph> shape(
    String text, {
    SlugShapingOptions options = const SlugShapingOptions(),
  }) {
    _checkNotDisposed();
    if (text.isEmpty) {
      return const [];
    }

    final encoded = encodeUtf8WithClusterMaps(text);
    final utf8Bytes = encoded.utf8Bytes;
    final utf8ToUtf16 = encoded.utf8ToUtf16;
    final utf16ToUtf8 = encoded.utf16ToUtf8;

    hb_buffer_clear_contents(_buffer);
    hb_buffer_set_cluster_level(
      _buffer,
      hb_buffer_cluster_level_t.HB_BUFFER_CLUSTER_LEVEL_MONOTONE_GRAPHEMES,
    );

    return using((arena) {
      final textPtr = arena<ffi.Uint8>(utf8Bytes.length);
      textPtr.asTypedList(utf8Bytes.length).setAll(0, utf8Bytes);

      hb_buffer_add_utf8(
        _buffer,
        textPtr.cast(),
        utf8Bytes.length,
        0,
        utf8Bytes.length,
      );

      if (options.direction != .auto) {
        hb_buffer_set_direction(
          _buffer,
          hb_direction_t.fromValue(directionToHbInt(options.direction)),
        );
      }
      if (options.script case final scriptTag?) {
        final scriptAscii = scriptTag.toAscii();
        final scriptPtr = scriptAscii.toNativeUtf8(allocator: arena);
        final script = hb_script_from_string(
          scriptPtr.cast(),
          scriptAscii.length,
        );
        hb_buffer_set_script(_buffer, script);
      }
      if (options.language case final lang? when lang.isNotEmpty) {
        final langPtr = lang.toNativeUtf8(allocator: arena);
        final hbLang = hb_language_from_string(langPtr.cast(), lang.length);
        hb_buffer_set_language(_buffer, hbLang);
      }

      // Fills in any unset direction/script/language while preserving explicit
      // properties set above.
      hb_buffer_guess_segment_properties(_buffer);

      final compiledFeatures = options.features.toOpenTypeFeatures();
      ffi.Pointer<hb_feature_t> featuresPtr = ffi.nullptr;
      if (compiledFeatures.isNotEmpty) {
        featuresPtr = arena<hb_feature_t>(compiledFeatures.length);
        for (var i = 0; i < compiledFeatures.length; i++) {
          final f = compiledFeatures[i];
          (featuresPtr + i).ref
            ..tag = f.tag.hbTag
            ..value = f.value
            ..start = mapFeatureBoundaryToUtf8(f.start, utf16ToUtf8)
            ..end = mapFeatureBoundaryToUtf8(f.end, utf16ToUtf8);
        }
      }

      hb_shape(_font, _buffer, featuresPtr, compiledFeatures.length);

      final countPtr = arena<ffi.UnsignedInt>();
      final infos = hb_buffer_get_glyph_infos(_buffer, countPtr);
      final count = countPtr.value;
      if (count == 0) {
        return const [];
      }

      final posCountPtr = arena<ffi.UnsignedInt>();
      final positions = hb_buffer_get_glyph_positions(_buffer, posCountPtr);

      return List<SlugShapedGlyph>.generate(count, (i) {
        final info = (infos + i).ref;
        final pos = (positions + i).ref;
        return SlugShapedGlyph(
          glyphId: info.codepoint,
          cluster: mapUtf8ClusterToUtf16(info.cluster, utf8ToUtf16),
          xAdvance: pos.x_advance * _invUpem,
          yAdvance: pos.y_advance * _invUpem,
          xOffset: pos.x_offset * _invUpem,
          yOffset: pos.y_offset * _invUpem,
        );
      }, growable: false);
    });
  }

  @override
  SlugGlyphOutline extractOutline(int glyphId) {
    _checkNotDisposed();
    final cached = _outlineCache[glyphId];
    if (cached != null) {
      return cached;
    }

    final builder = SlugOutlineBuilder(_invUpem);
    _activeOutline = builder;
    try {
      hb_font_draw_glyph(_font, glyphId, _drawFuncs, ffi.nullptr);
    } finally {
      _activeOutline = null;
    }

    final outline = builder.build(glyphId);
    _outlineCache[glyphId] = outline;
    return outline;
  }

  @override
  SlugColorGlyphFormat colorGlyphFormat(int glyphId) {
    _checkNotDisposed();
    if (!_shared.hasPaint && !_shared.hasLayers && !_shared.hasPng) {
      return .monochromeOutline;
    }
    if (_shared.hasPaint &&
        hb_ot_color_glyph_has_paint(_shared.face, glyphId) != 0) {
      return .colrV1PaintGraph;
    }
    if (_shared.hasLayers) {
      final total = hb_ot_color_glyph_get_layers(
        _shared.face,
        glyphId,
        0,
        ffi.nullptr,
        ffi.nullptr,
      );
      if (total > 0) {
        return .colrV0Layers;
      }
    }
    if (_shared.hasPng) {
      final blob = hb_ot_color_glyph_reference_png(_font, glyphId);
      if (blob != ffi.nullptr) {
        final len = hb_blob_get_length(blob);
        hb_blob_destroy(blob);
        if (len > 0) {
          return .bitmapPng;
        }
      }
    }
    return .monochromeOutline;
  }

  @override
  SlugColorGlyph? extractColorGlyph(int glyphId, {int paletteIndex = 0}) {
    _checkNotDisposed();
    if (paletteIndex < 0) {
      throw ArgumentError.value(
        paletteIndex,
        'paletteIndex',
        'Must be non-negative.',
      );
    }
    return switch (colorGlyphFormat(glyphId)) {
      .monochromeOutline => null,
      .colrV1PaintGraph => _extractColrV1(glyphId, paletteIndex),
      .colrV0Layers => _extractColrV0(glyphId, paletteIndex),
      .bitmapPng => _extractBitmapPng(glyphId),
    };
  }

  @override
  List<double> ligatureCarets(
    int glyphId, {
    required SlugTextDirection direction,
  }) {
    _checkNotDisposed();
    final hbDir = direction == .auto
        ? hb_direction_t.HB_DIRECTION_LTR
        : hb_direction_t.fromValue(directionToHbInt(direction));
    return using((arena) {
      final total = hb_ot_layout_get_ligature_carets(
        _font,
        hbDir,
        glyphId,
        0,
        ffi.nullptr,
        ffi.nullptr,
      );
      if (total == 0) {
        return const [];
      }
      final countPtr = arena<ffi.UnsignedInt>()..value = total;
      final caretsPtr = arena<hb_position_t>(total);
      hb_ot_layout_get_ligature_carets(
        _font,
        hbDir,
        glyphId,
        0,
        countPtr,
        caretsPtr,
      );
      final count = countPtr.value;
      return List<double>.generate(
        count,
        (i) => (caretsPtr + i).value * _invUpem,
        growable: false,
      );
    });
  }

  @override
  SlugFontFace withVariations(List<SlugFontVariation> variations) {
    _checkNotDisposed();
    _shared.retain();
    try {
      return _createForShared(_shared, variations: variations);
    } catch (_) {
      _shared.release();
      rethrow;
    }
  }

  @override
  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    hb_buffer_destroy(_buffer);
    hb_draw_funcs_destroy(_drawFuncs);
    if (_paintFuncs case final pf?) {
      hb_paint_funcs_destroy(pf);
      _paintFuncs = null;
    }
    hb_font_destroy(_font);
    _moveToCb.close();
    _lineToCb.close();
    _quadToCb.close();
    _cubicToCb.close();
    _closePathCb.close();
    _pushTransformCb?.close();
    _popTransformCb?.close();
    _colorGlyphCb?.close();
    _pushClipGlyphCb?.close();
    _pushClipRectCb?.close();
    _popClipCb?.close();
    _paintColorCb?.close();
    _linearGradCb?.close();
    _radialGradCb?.close();
    _sweepGradCb?.close();
    _pushGroupCb?.close();
    _popGroupCb?.close();
    _shared.release();
  }

  SlugColrV0Glyph? _extractColrV0(int glyphId, int paletteIndex) {
    final palette = _getPalette(paletteIndex);
    return using((arena) {
      final total = hb_ot_color_glyph_get_layers(
        _shared.face,
        glyphId,
        0,
        ffi.nullptr,
        ffi.nullptr,
      );
      if (total == 0) {
        return null;
      }
      final countPtr = arena<ffi.UnsignedInt>()..value = total;
      final layersPtr = arena<hb_ot_color_layer_t>(total);
      hb_ot_color_glyph_get_layers(
        _shared.face,
        glyphId,
        0,
        countPtr,
        layersPtr,
      );
      final count = countPtr.value;
      final layers = <SlugColorLayer>[];
      for (var i = 0; i < count; i++) {
        final raw = (layersPtr + i).ref;
        final layerKey = SlugGlyphKey(faceId, raw.glyph);
        if (raw.color_index == 0xFFFF || raw.color_index >= palette.length) {
          layers.add(
            SlugColorLayer(glyphKey: layerKey, useForegroundColor: true),
          );
        } else {
          layers.add(
            SlugColorLayer(glyphKey: layerKey, color: palette[raw.color_index]),
          );
        }
      }
      return SlugColrV0Glyph(
        baseKey: SlugGlyphKey(faceId, glyphId),
        layers: layers,
      );
    });
  }

  List<SlugRgbaColor> _getPalette(int paletteIndex) {
    final cached = _paletteCache[paletteIndex];
    if (cached != null) {
      return cached;
    }
    final colors = using((arena) {
      final total = hb_ot_color_palette_get_colors(
        _shared.face,
        paletteIndex,
        0,
        ffi.nullptr,
        ffi.nullptr,
      );
      if (total == 0) {
        return const <SlugRgbaColor>[];
      }
      final countPtr = arena<ffi.UnsignedInt>()..value = total;
      final colorsPtr = arena<hb_color_t>(total);
      hb_ot_color_palette_get_colors(
        _shared.face,
        paletteIndex,
        0,
        countPtr,
        colorsPtr,
      );
      final count = countPtr.value;
      return List<SlugRgbaColor>.generate(
        count,
        (i) => unpackHbColor((colorsPtr + i).value),
        growable: false,
      );
    });
    _paletteCache[paletteIndex] = colors;
    return colors;
  }

  SlugColrV1Glyph? _extractColrV1(int glyphId, int paletteIndex) {
    final pf = _ensurePaintFuncs();
    final collector = SlugColrV1PaintCollector(
      faceId: faceId,
      baseGlyphId: glyphId,
      invUpem: _invUpem,
    );
    _activePaint = collector;
    try {
      hb_font_paint_glyph(
        _font,
        glyphId,
        pf,
        ffi.nullptr,
        paletteIndex,
        kHbOpaqueBlackColor,
      );
    } finally {
      _activePaint = null;
    }
    return collector.build();
  }

  SlugBitmapGlyph? _extractBitmapPng(int glyphId) {
    final blob = hb_ot_color_glyph_reference_png(_font, glyphId);
    if (blob == ffi.nullptr) {
      return null;
    }
    try {
      final bytes = using((arena) {
        final lenPtr = arena<ffi.UnsignedInt>();
        final dataPtr = hb_blob_get_data(blob, lenPtr);
        final length = lenPtr.value;
        if (dataPtr == ffi.nullptr || length == 0) {
          return null;
        }
        return Uint8List.fromList(
          dataPtr.cast<ffi.Uint8>().asTypedList(length),
        );
      });
      if (bytes == null) {
        return null;
      }
      final dims = parsePngDimensions(bytes);
      if (dims == null) {
        return null;
      }
      var bearingX = 0.0;
      var bearingY = metrics.ascender;
      using((arena) {
        final extents = arena<hb_glyph_extents_t>();
        if (hb_font_get_glyph_extents(_font, glyphId, extents) != 0) {
          bearingX = extents.ref.x_bearing * _invUpem;
          bearingY = extents.ref.y_bearing * _invUpem;
        }
      });
      return SlugBitmapGlyph(
        baseKey: SlugGlyphKey(faceId, glyphId),
        pngBytes: bytes,
        pixelWidth: dims.width,
        pixelHeight: dims.height,
        bearingX: bearingX,
        bearingY: bearingY,
        ppem: math.max(dims.width, dims.height),
      );
    } finally {
      hb_blob_destroy(blob);
    }
  }

  List<SlugColorStop> _readColorStops(ffi.Pointer<hb_color_line_t> colorLine) {
    return using((arena) {
      final total = hb_color_line_get_color_stops(
        colorLine,
        0,
        ffi.nullptr,
        ffi.nullptr,
      );
      if (total == 0) {
        return const [];
      }
      final countPtr = arena<ffi.UnsignedInt>()..value = total;
      final stopsPtr = arena<hb_color_stop_t>(total);
      hb_color_line_get_color_stops(colorLine, 0, countPtr, stopsPtr);
      final count = countPtr.value;
      return List<SlugColorStop>.generate(count, (i) {
        final s = (stopsPtr + i).ref;
        final rgba = unpackHbColor(s.color);
        return SlugColorStop(
          offset: s.offset,
          color: rgba,
          alpha: rgba.a / 255.0,
        );
      }, growable: false);
    });
  }

  void _checkNotDisposed() {
    if (_disposed) {
      throw StateError('SlugFontFace(faceId: $faceId) has been disposed.');
    }
  }

  // --- Draw callbacks ---

  void _onMoveTo(
    ffi.Pointer<hb_draw_funcs_t> _,
    ffi.Pointer<ffi.Void> _,
    ffi.Pointer<hb_draw_state_t> _,
    double toX,
    double toY,
    ffi.Pointer<ffi.Void> _,
  ) => _activeOutline?.moveTo(toX, toY);

  void _onLineTo(
    ffi.Pointer<hb_draw_funcs_t> _,
    ffi.Pointer<ffi.Void> _,
    ffi.Pointer<hb_draw_state_t> _,
    double toX,
    double toY,
    ffi.Pointer<ffi.Void> _,
  ) => _activeOutline?.lineTo(toX, toY);

  void _onQuadraticTo(
    ffi.Pointer<hb_draw_funcs_t> _,
    ffi.Pointer<ffi.Void> _,
    ffi.Pointer<hb_draw_state_t> _,
    double cx,
    double cy,
    double toX,
    double toY,
    ffi.Pointer<ffi.Void> _,
  ) => _activeOutline?.quadraticTo(cx, cy, toX, toY);

  void _onCubicTo(
    ffi.Pointer<hb_draw_funcs_t> _,
    ffi.Pointer<ffi.Void> _,
    ffi.Pointer<hb_draw_state_t> _,
    double c1x,
    double c1y,
    double c2x,
    double c2y,
    double toX,
    double toY,
    ffi.Pointer<ffi.Void> _,
  ) => _activeOutline?.cubicTo(c1x, c1y, c2x, c2y, toX, toY);

  void _onClosePath(
    ffi.Pointer<hb_draw_funcs_t> _,
    ffi.Pointer<ffi.Void> _,
    ffi.Pointer<hb_draw_state_t> _,
    ffi.Pointer<ffi.Void> _,
  ) => _activeOutline?.closePath();

  // --- Paint callbacks ---

  void _onPushTransform(
    ffi.Pointer<hb_paint_funcs_t> _,
    ffi.Pointer<ffi.Void> _,
    double xx,
    double yx,
    double xy,
    double yy,
    double dx,
    double dy,
    ffi.Pointer<ffi.Void> _,
  ) => _activePaint?.pushTransform(xx, yx, xy, yy, dx, dy);

  void _onPopTransform(
    ffi.Pointer<hb_paint_funcs_t> _,
    ffi.Pointer<ffi.Void> _,
    ffi.Pointer<ffi.Void> _,
  ) => _activePaint?.popTransform();

  int _onColorGlyph(
    ffi.Pointer<hb_paint_funcs_t> _,
    ffi.Pointer<ffi.Void> _,
    int _,
    ffi.Pointer<hb_font_t> _,
    ffi.Pointer<ffi.Void> _,
  ) => 0;

  void _onPushClipGlyph(
    ffi.Pointer<hb_paint_funcs_t> _,
    ffi.Pointer<ffi.Void> _,
    int glyph,
    ffi.Pointer<hb_font_t> _,
    ffi.Pointer<ffi.Void> _,
  ) => _activePaint?.pushClipGlyph(glyph);

  void _onPushClipRect(
    ffi.Pointer<hb_paint_funcs_t> _,
    ffi.Pointer<ffi.Void> _,
    double _,
    double _,
    double _,
    double _,
    ffi.Pointer<ffi.Void> _,
  ) => _activePaint?.pushClipRectangle();

  void _onPopClip(
    ffi.Pointer<hb_paint_funcs_t> _,
    ffi.Pointer<ffi.Void> _,
    ffi.Pointer<ffi.Void> _,
  ) => _activePaint?.popClip();

  void _onPaintColor(
    ffi.Pointer<hb_paint_funcs_t> _,
    ffi.Pointer<ffi.Void> _,
    int isForeground,
    int color,
    ffi.Pointer<ffi.Void> _,
  ) =>
      _activePaint?.paintColor(isForeground: isForeground != 0, hbColor: color);

  void _onLinearGradient(
    ffi.Pointer<hb_paint_funcs_t> _,
    ffi.Pointer<ffi.Void> _,
    ffi.Pointer<hb_color_line_t> colorLine,
    double x0,
    double y0,
    double x1,
    double y1,
    double x2,
    double y2,
    ffi.Pointer<ffi.Void> _,
  ) {
    final collector = _activePaint;
    if (collector == null) return;
    collector.paintLinearGradient(
      x0: x0,
      y0: y0,
      x1: x1,
      y1: y1,
      x2: x2,
      y2: y2,
      stops: _readColorStops(colorLine),
      extend: gradientExtendFromHbInt(
        hb_color_line_get_extend(colorLine).value,
      ),
    );
  }

  void _onRadialGradient(
    ffi.Pointer<hb_paint_funcs_t> _,
    ffi.Pointer<ffi.Void> _,
    ffi.Pointer<hb_color_line_t> colorLine,
    double x0,
    double y0,
    double r0,
    double x1,
    double y1,
    double r1,
    ffi.Pointer<ffi.Void> _,
  ) {
    final collector = _activePaint;
    if (collector == null) return;
    collector.paintRadialGradient(
      x0: x0,
      y0: y0,
      r0: r0,
      x1: x1,
      y1: y1,
      r1: r1,
      stops: _readColorStops(colorLine),
      extend: gradientExtendFromHbInt(
        hb_color_line_get_extend(colorLine).value,
      ),
    );
  }

  void _onSweepGradient(
    ffi.Pointer<hb_paint_funcs_t> _,
    ffi.Pointer<ffi.Void> _,
    ffi.Pointer<hb_color_line_t> colorLine,
    double x0,
    double y0,
    double startAngle,
    double endAngle,
    ffi.Pointer<ffi.Void> _,
  ) {
    final collector = _activePaint;
    if (collector == null) return;
    collector.paintSweepGradient(
      x0: x0,
      y0: y0,
      startAngleRadians: startAngle,
      endAngleRadians: endAngle,
      stops: _readColorStops(colorLine),
      extend: gradientExtendFromHbInt(
        hb_color_line_get_extend(colorLine).value,
      ),
    );
  }

  void _onPushGroup(
    ffi.Pointer<hb_paint_funcs_t> _,
    ffi.Pointer<ffi.Void> _,
    ffi.Pointer<ffi.Void> _,
  ) => _activePaint?.pushGroup();

  void _onPopGroup(
    ffi.Pointer<hb_paint_funcs_t> _,
    ffi.Pointer<ffi.Void> _,
    int mode,
    ffi.Pointer<ffi.Void> _,
  ) => _activePaint?.popGroup(mode);
}
