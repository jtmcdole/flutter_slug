import 'dart:async';
import 'dart:collection';
import 'dart:js_interop';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'dart:ui_web' as ui_web;

import 'package:flutter/services.dart' show rootBundle;
import 'package:slug_font/slug_font.dart';
import 'package:web/web.dart' as web;

import 'deformer.dart';
import 'glyph_motion.dart';
import 'slug_mesh_builder.dart';
import 'slug_paint_table.dart';
import 'slug_sprite_atlas.dart';
import 'slug_uniforms.dart';
import 'slug_web_shader_fallback.dart';
import 'telemetry.dart';
import 'timeline_spans.dart';
import 'tuning.dart';

/// Platform backend creation entrypoint for Web (`WebGL2 OffscreenCanvas`).
Future<SlugEngineBackend> createSlugEngineBackend({
  required SlugTuning tuning,
}) => SlugEngineBackend.create(tuning: tuning);

final class _WebGlMesh {
  const _WebGlMesh({
    required this.vectorVao,
    required this.vectorVb,
    required this.vectorIb,
    required this.vectorIndexCount,
    required this.vectorTriangleCount,
    required this.spriteVao,
    required this.spriteVb,
    required this.spriteIb,
    required this.spriteIndexCount,
    required this.spriteTriangleCount,
    required this.glyphCount,
    required this.spriteAtlasHeightSnapshot,
  });

  final web.WebGLVertexArrayObject? vectorVao;
  final web.WebGLBuffer? vectorVb;
  final web.WebGLBuffer? vectorIb;
  final int vectorIndexCount;
  final int vectorTriangleCount;

  final web.WebGLVertexArrayObject? spriteVao;
  final web.WebGLBuffer? spriteVb;
  final web.WebGLBuffer? spriteIb;
  final int spriteIndexCount;
  final int spriteTriangleCount;

  final int glyphCount;
  final int spriteAtlasHeightSnapshot;

  bool get hasVectorGeometry => vectorIndexCount > 0 && vectorVao != null;
  bool get hasSpriteGeometry => spriteIndexCount > 0 && spriteVao != null;
  int get totalTriangleCount => vectorTriangleCount + spriteTriangleCount;
}

final class _WebShaderSources {
  const _WebShaderSources({
    required this.slugVert,
    required this.slugFrag,
    required this.spriteVert,
    required this.spriteFrag,
  });

  final String slugVert;
  final String slugFrag;
  final String spriteVert;
  final String spriteFrag;
}

/// Zero-PlatformView WebGL2 `OffscreenCanvas` GPU backend for [SlugEngine].
///
/// Translates the single-source GLSL 460 shaders into `#version 300 es`,
/// supports incremental `texSubImage2D` dirty-row uploads, queries GPU frame
/// latency via `EXT_disjoint_timer_query_webgl2` when available, and exports
/// frames synchronously via `OffscreenCanvas.transferToImageBitmap()` ->
/// `ui_web.createImageFromImageBitmap()`.
final class SlugEngineBackend {
  SlugEngineBackend._({
    required SlugTuning tuning,
    required web.OffscreenCanvas canvas,
    required web.WebGL2RenderingContext gl,
    required _WebShaderSources sources,
  }) : _tuning = tuning,
       _canvas = canvas,
       _gl = gl,
       _sources = sources {
    _vertUniformData = ByteData.sublistView(_vertUniformBytes);
    _slugFragUniformData = ByteData.sublistView(_slugFragUniformBytes);
    _spriteFragUniformData = ByteData.sublistView(_spriteFragUniformBytes);
    _contextLostHandler = _onContextLost.toJS;
    _contextRestoredHandler = _onContextRestored.toJS;
    _canvas.addEventListener('webglcontextlost', _contextLostHandler);
    _canvas.addEventListener('webglcontextrestored', _contextRestoredHandler);
    _initGpuResources();
  }

  static const int _vertUboBinding = 0;
  static const int _slugFragUboBinding = 1;
  static const int _spriteFragUboBinding = 2;

  /// Creates and initializes the WebGL2 `OffscreenCanvas` backend.
  static Future<SlugEngineBackend> create({required SlugTuning tuning}) async {
    final files = await Future.wait<String>([
      _loadShaderText('surface_math.glsl'),
      _loadShaderText('slug_text.vert'),
      _loadShaderText('slug_text.frag'),
      _loadShaderText('emoji_sprite.vert'),
      _loadShaderText('emoji_sprite.frag'),
    ]);

    final sharedMath = _prepareStd140(files[0]);
    final sources = _WebShaderSources(
      slugVert: _translateToGles300(files[1], sharedMath: sharedMath),
      slugFrag: _translateToGles300(files[2]),
      spriteVert: _translateToGles300(files[3], sharedMath: sharedMath),
      spriteFrag: _translateToGles300(files[4]),
    );

    final canvas = web.OffscreenCanvas(1, 1);
    final attrs = web.WebGLContextAttributes(
      alpha: true,
      depth: false,
      stencil: true,
      antialias: false,
      premultipliedAlpha: true,
      preserveDrawingBuffer: false,
      powerPreference: 'high-performance',
    );
    final rawContext = canvas.getContext('webgl2', attrs);
    if (rawContext == null || !rawContext.isA<web.WebGL2RenderingContext>()) {
      throw StateError(
        'WebGL2 OffscreenCanvas context unavailable in this browser.',
      );
    }
    final gl = rawContext as web.WebGL2RenderingContext;
    if (gl.isContextLost()) {
      throw StateError('WebGL2 context was lost during initialization.');
    }

    return SlugEngineBackend._(
      tuning: tuning,
      canvas: canvas,
      gl: gl,
      sources: sources,
    );
  }

  static Future<String> _loadShaderText(String fileName) async {
    for (final key in [
      'packages/flutter_slug/shaders/$fileName',
      'shaders/$fileName',
    ]) {
      try {
        return await rootBundle.loadString(key);
      } on Object {
        // Try next asset key or fallback below (needed under flutter test web).
      }
    }
    final fallback = kSlugWebFallbackShaderSources[fileName];
    if (fallback != null) {
      return fallback;
    }
    throw StateError('Unable to load GLSL shader source "$fileName".');
  }

  static String _prepareStd140(String raw) {
    return raw
        .replaceFirst(
          'uniform VertUniforms {',
          'layout(std140) uniform VertUniforms {',
        )
        .replaceFirst(
          'uniform SlugFragUniforms {',
          'layout(std140) uniform SlugFragUniforms {',
        )
        .replaceFirst(
          'uniform SpriteFragUniforms {',
          'layout(std140) uniform SpriteFragUniforms {',
        );
  }

  static String _translateToGles300(String raw, {String? sharedMath}) {
    const header =
        '#version 300 es\n'
        'precision highp float;\n'
        'precision highp int;\n'
        'precision highp sampler2D;\n';
    var out = _prepareStd140(raw).replaceFirst('#version 460 core', header);
    if (sharedMath != null) {
      out = out.replaceFirst('#include <surface_math.glsl>', sharedMath);
    }
    return out;
  }

  final SlugTuning _tuning;
  final web.OffscreenCanvas _canvas;
  final web.WebGL2RenderingContext _gl;
  final _WebShaderSources _sources;

  final Uint8List _vertUniformBytes = Uint8List(
    VertUniformOffsets.std140.totalSize,
  );
  final Uint8List _slugFragUniformBytes = Uint8List(
    SlugFragUniformOffsets.std140.totalSize,
  );
  final Uint8List _spriteFragUniformBytes = Uint8List(
    SpriteFragUniformOffsets.std140.totalSize,
  );
  late final ByteData _vertUniformData;
  late final ByteData _slugFragUniformData;
  late final ByteData _spriteFragUniformData;

  late final JSExportedDartFunction _contextLostHandler;
  late final JSExportedDartFunction _contextRestoredHandler;

  web.WebGLProgram? _slugProgram;
  web.WebGLProgram? _spriteProgram;
  web.WebGLBuffer? _vertUbo;
  web.WebGLBuffer? _slugFragUbo;
  web.WebGLBuffer? _spriteFragUbo;

  web.WebGLTexture? _curveTexture;
  web.WebGLTexture? _bandTexture;
  web.WebGLTexture? _paintTexture;
  web.WebGLTexture? _spriteTexture;

  SlugAtlas? _uploadedAtlas;
  int _curveTexHeight = 0;
  int _bandTexHeight = 0;
  int _paintTexHeight = 0;
  int _spriteTexHeight = 0;
  int _atlasEpoch = 0;

  SlugAtlasAccumulator? _internalAccumulator;
  final SlugPaintTable _paintTable = SlugPaintTable();
  final SlugSpriteAtlas _spriteAtlas = SlugSpriteAtlas();
  final Map<(SlugGlyphKey, int), SlugColorGlyph?> _colorGlyphCache = {};
  final LinkedHashMap<Object, _WebGlMesh> _meshCache =
      LinkedHashMap<Object, _WebGlMesh>();

  bool _hasTimerQueryExt = false;
  web.WebGLQuery? _pendingTimerQuery;
  double _lastObservedGpuMs = 0.0;

  int _fbWidth = 0;
  int _fbHeight = 0;
  int _frameIndex = 0;
  int _fullAtlasUploadCount = 0;
  int _deltaAtlasUploadCount = 0;
  final Stopwatch _clock = Stopwatch()..start();

  bool _contextLost = false;
  bool _disposed = false;

  /// Active GPU backend identifier.
  SlugGpuBackend get backend => .webGl2Offscreen;

  /// Whether this backend has been disposed.
  bool get isDisposed => _disposed;

  /// Most recently uploaded [SlugAtlas].
  SlugAtlas? get currentAtlas => _uploadedAtlas;

  /// Number of color surfaces allocated (`1` for single `OffscreenCanvas`).
  int get colorRingTextureCount => _fbWidth > 0 && _fbHeight > 0 ? 1 : 0;

  /// Number of cached GPU meshes in the bounded LRU cache.
  int get cachedMeshCount => _meshCache.length;

  /// Number of full atlas allocations/uploads performed.
  int get fullAtlasUploadCount => _fullAtlasUploadCount;

  /// Number of incremental dirty-row sub-uploads performed.
  int get deltaAtlasUploadCount => _deltaAtlasUploadCount;

  /// Current physical framebuffer width in pixels.
  int get framebufferWidth => _fbWidth;

  /// Current physical framebuffer height in pixels.
  int get framebufferHeight => _fbHeight;

  bool get _isContextUnavailable =>
      _disposed || _contextLost || _gl.isContextLost();

  void _onContextLost(web.Event event) {
    event.preventDefault();
    _contextLost = true;
    _releaseGpuResources(deleteObjects: false);
  }

  void _onContextRestored(web.Event event) {
    if (_disposed) return;
    _contextLost = false;
    _initGpuResources();
    if (_uploadedAtlas case final atlas?) {
      uploadAtlas(atlas);
    }
  }

  void _initGpuResources() {
    final gl = _gl;
    gl.disable(web.WebGL2RenderingContext.DEPTH_TEST);
    gl.disable(web.WebGL2RenderingContext.STENCIL_TEST);
    gl.disable(web.WebGL2RenderingContext.CULL_FACE);
    gl.disable(web.WebGL2RenderingContext.SCISSOR_TEST);
    gl.pixelStorei(web.WebGL2RenderingContext.UNPACK_ALIGNMENT, 1);

    _hasTimerQueryExt =
        gl.getExtension('EXT_disjoint_timer_query_webgl2') != null;

    _slugProgram = _linkProgram(
      vertSource: _sources.slugVert,
      fragSource: _sources.slugFrag,
      attribLocations: const {
        'a_localPos': 0,
        'a_emCoord': 1,
        'a_dilateDir': 2,
        'a_emBasis': 3,
        'a_bandTransform': 4,
        'a_bandMeta': 5,
        'a_color': 6,
        'a_paintCoord': 7,
        'a_paintMeta': 8,
      },
      uboBindings: const {
        'VertUniforms': _vertUboBinding,
        'SlugFragUniforms': _slugFragUboBinding,
      },
      label: 'SlugText',
    );

    _spriteProgram = _linkProgram(
      vertSource: _sources.spriteVert,
      fragSource: _sources.spriteFrag,
      attribLocations: const {
        'a_localPos': 0,
        'a_uv': 1,
        'a_tint': 2,
      },
      uboBindings: const {
        'VertUniforms': _vertUboBinding,
        'SpriteFragUniforms': _spriteFragUboBinding,
      },
      label: 'EmojiSprite',
    );

    gl.useProgram(_slugProgram);
    final curveLoc = gl.getUniformLocation(_slugProgram!, 'u_curveTex');
    final bandLoc = gl.getUniformLocation(_slugProgram!, 'u_bandTex');
    final paintLoc = gl.getUniformLocation(_slugProgram!, 'u_paintTex');
    if (curveLoc != null) gl.uniform1i(curveLoc, 0);
    if (bandLoc != null) gl.uniform1i(bandLoc, 1);
    if (paintLoc != null) gl.uniform1i(paintLoc, 2);

    gl.useProgram(_spriteProgram);
    final spriteLoc = gl.getUniformLocation(_spriteProgram!, 'u_spriteAtlas');
    if (spriteLoc != null) gl.uniform1i(spriteLoc, 3);
    gl.useProgram(null);

    _vertUbo = _createUbo(_vertUniformBytes, _vertUboBinding);
    _slugFragUbo = _createUbo(_slugFragUniformBytes, _slugFragUboBinding);
    _spriteFragUbo = _createUbo(_spriteFragUniformBytes, _spriteFragUboBinding);

    _curveTexture = _create2DTexture(
      unit: web.WebGL2RenderingContext.TEXTURE0,
      linear: false,
    );
    _bandTexture = _create2DTexture(
      unit: web.WebGL2RenderingContext.TEXTURE1,
      linear: false,
    );
    _paintTexture = _create2DTexture(
      unit: web.WebGL2RenderingContext.TEXTURE2,
      linear: false,
    );
    _spriteTexture = _create2DTexture(
      unit: web.WebGL2RenderingContext.TEXTURE3,
      linear: true,
    );

    // Initialize valid 1x1 / 1024x1 placeholder storage so every sampler is complete.
    gl.activeTexture(web.WebGL2RenderingContext.TEXTURE0);
    gl.bindTexture(web.WebGL2RenderingContext.TEXTURE_2D, _curveTexture);
    gl.texImage2D(
      web.WebGL2RenderingContext.TEXTURE_2D,
      0,
      web.WebGL2RenderingContext.RGBA32F,
      1.toJS,
      1.toJS,
      0.toJS,
      web.WebGL2RenderingContext.RGBA,
      web.WebGL2RenderingContext.FLOAT,
      Float32List(4).toJS,
    );
    gl.activeTexture(web.WebGL2RenderingContext.TEXTURE1);
    gl.bindTexture(web.WebGL2RenderingContext.TEXTURE_2D, _bandTexture);
    gl.texImage2D(
      web.WebGL2RenderingContext.TEXTURE_2D,
      0,
      web.WebGL2RenderingContext.RGBA8,
      1.toJS,
      1.toJS,
      0.toJS,
      web.WebGL2RenderingContext.RGBA,
      web.WebGL2RenderingContext.UNSIGNED_BYTE,
      Uint8List(4).toJS,
    );
    _curveTexHeight = 0;
    _bandTexHeight = 0;
    _paintTexHeight = 0;
    _spriteTexHeight = 0;
    _syncAuxTextures();
  }

  web.WebGLBuffer? _createUbo(Uint8List bytes, int bindingPoint) {
    final gl = _gl;
    final ubo = gl.createBuffer();
    gl.bindBuffer(web.WebGL2RenderingContext.UNIFORM_BUFFER, ubo);
    gl.bufferData(
      web.WebGL2RenderingContext.UNIFORM_BUFFER,
      bytes.toJS,
      web.WebGL2RenderingContext.DYNAMIC_DRAW,
    );
    gl.bindBufferBase(
      web.WebGL2RenderingContext.UNIFORM_BUFFER,
      bindingPoint,
      ubo,
    );
    gl.bindBuffer(web.WebGL2RenderingContext.UNIFORM_BUFFER, null);
    return ubo;
  }

  web.WebGLTexture? _create2DTexture({required int unit, required bool linear}) {
    final gl = _gl;
    final tex = gl.createTexture();
    final filter = linear
        ? web.WebGL2RenderingContext.LINEAR
        : web.WebGL2RenderingContext.NEAREST;
    gl.activeTexture(unit);
    gl.bindTexture(web.WebGL2RenderingContext.TEXTURE_2D, tex);
    gl.texParameteri(
      web.WebGL2RenderingContext.TEXTURE_2D,
      web.WebGL2RenderingContext.TEXTURE_MIN_FILTER,
      filter,
    );
    gl.texParameteri(
      web.WebGL2RenderingContext.TEXTURE_2D,
      web.WebGL2RenderingContext.TEXTURE_MAG_FILTER,
      filter,
    );
    gl.texParameteri(
      web.WebGL2RenderingContext.TEXTURE_2D,
      web.WebGL2RenderingContext.TEXTURE_WRAP_S,
      web.WebGL2RenderingContext.CLAMP_TO_EDGE,
    );
    gl.texParameteri(
      web.WebGL2RenderingContext.TEXTURE_2D,
      web.WebGL2RenderingContext.TEXTURE_WRAP_T,
      web.WebGL2RenderingContext.CLAMP_TO_EDGE,
    );
    return tex;
  }

  web.WebGLProgram _linkProgram({
    required String vertSource,
    required String fragSource,
    required Map<String, int> attribLocations,
    required Map<String, int> uboBindings,
    required String label,
  }) {
    final gl = _gl;
    final vs = _compileShader(
      web.WebGL2RenderingContext.VERTEX_SHADER,
      vertSource,
      '$label.vert',
    );
    final fs = _compileShader(
      web.WebGL2RenderingContext.FRAGMENT_SHADER,
      fragSource,
      '$label.frag',
    );
    final program = gl.createProgram();
    if (program == null) {
      gl.deleteShader(vs);
      gl.deleteShader(fs);
      throw StateError('WebGL2 failed to create $label program.');
    }

    gl.attachShader(program, vs);
    gl.attachShader(program, fs);
    for (final entry in attribLocations.entries) {
      gl.bindAttribLocation(program, entry.value, entry.key);
    }
    gl.linkProgram(program);
    gl.deleteShader(vs);
    gl.deleteShader(fs);

    if (!_asJsBool(
      gl.getProgramParameter(program, web.WebGL2RenderingContext.LINK_STATUS),
    )) {
      final log = gl.getProgramInfoLog(program) ?? 'Unknown link error';
      gl.deleteProgram(program);
      throw StateError('WebGL2 $label link failed: $log');
    }

    for (final entry in uboBindings.entries) {
      final blockIdx = gl.getUniformBlockIndex(program, entry.key);
      if (blockIdx != web.WebGL2RenderingContext.INVALID_INDEX) {
        gl.uniformBlockBinding(program, blockIdx, entry.value);
      }
    }
    return program;
  }

  web.WebGLShader _compileShader(int type, String source, String label) {
    final gl = _gl;
    final shader = gl.createShader(type);
    if (shader == null) {
      throw StateError('WebGL2 failed to allocate shader for $label.');
    }
    gl.shaderSource(shader, source);
    gl.compileShader(shader);
    if (!_asJsBool(
      gl.getShaderParameter(shader, web.WebGL2RenderingContext.COMPILE_STATUS),
    )) {
      final log = gl.getShaderInfoLog(shader) ?? 'Unknown compile error';
      gl.deleteShader(shader);
      throw StateError('WebGL2 $label compile failed: $log');
    }
    return shader;
  }

  /// Uploads a complete [SlugAtlas] to WebGL2 textures.
  void uploadAtlas(SlugAtlas atlas) {
    _checkNotDisposed();
    _uploadFullAtlasInternal(atlas, resetAccumulator: true);
  }

  void _uploadFullAtlasInternal(
    SlugAtlas atlas, {
    required bool resetAccumulator,
  }) {
    if (resetAccumulator) {
      _internalAccumulator = null;
    }
    if (_isContextUnavailable) {
      _uploadedAtlas = atlas;
      return;
    }

    SlugTimelineSpans.traceSync(SlugTimelineSpans.uploadAtlas, () {
      final gl = _gl;
      gl.activeTexture(web.WebGL2RenderingContext.TEXTURE0);
      gl.bindTexture(web.WebGL2RenderingContext.TEXTURE_2D, _curveTexture);
      gl.texImage2D(
        web.WebGL2RenderingContext.TEXTURE_2D,
        0,
        web.WebGL2RenderingContext.RGBA32F,
        atlas.curveTexWidth.toJS,
        atlas.curveTexHeight.toJS,
        0.toJS,
        web.WebGL2RenderingContext.RGBA,
        web.WebGL2RenderingContext.FLOAT,
        atlas.curveData.toJS,
      );

      gl.activeTexture(web.WebGL2RenderingContext.TEXTURE1);
      gl.bindTexture(web.WebGL2RenderingContext.TEXTURE_2D, _bandTexture);
      gl.texImage2D(
        web.WebGL2RenderingContext.TEXTURE_2D,
        0,
        web.WebGL2RenderingContext.RGBA8,
        atlas.bandTexWidth.toJS,
        atlas.bandTexHeight.toJS,
        0.toJS,
        web.WebGL2RenderingContext.RGBA,
        web.WebGL2RenderingContext.UNSIGNED_BYTE,
        atlas.bandData.toJS,
      );

      _uploadedAtlas = atlas;
      _curveTexHeight = atlas.curveTexHeight;
      _bandTexHeight = atlas.bandTexHeight;
      _atlasEpoch++;
      _fullAtlasUploadCount++;
      _clearMeshCache();
    });
  }

  /// Uploads only dirty rows from [atlas] described by [delta].
  void uploadAtlasDelta(SlugAtlas atlas, SlugAtlasDelta delta) {
    _checkNotDisposed();
    if (_uploadedAtlas == null || _curveTexHeight == 0 || _bandTexHeight == 0) {
      _uploadFullAtlasInternal(atlas, resetAccumulator: false);
      return;
    }
    _uploadedAtlas = atlas;
    if (_isContextUnavailable ||
        (delta.isEmpty &&
            !delta.curveTextureResized &&
            !delta.bandTextureResized)) {
      return;
    }

    SlugTimelineSpans.traceSync(SlugTimelineSpans.uploadAtlas, () {
      final gl = _gl;
      var reallocatedAny = false;
      var partialAny = false;

      if (delta.curveTextureResized || atlas.curveTexHeight != _curveTexHeight) {
        gl.activeTexture(web.WebGL2RenderingContext.TEXTURE0);
        gl.bindTexture(web.WebGL2RenderingContext.TEXTURE_2D, _curveTexture);
        gl.texImage2D(
          web.WebGL2RenderingContext.TEXTURE_2D,
          0,
          web.WebGL2RenderingContext.RGBA32F,
          atlas.curveTexWidth.toJS,
          atlas.curveTexHeight.toJS,
          0.toJS,
          web.WebGL2RenderingContext.RGBA,
          web.WebGL2RenderingContext.FLOAT,
          atlas.curveData.toJS,
        );
        _curveTexHeight = atlas.curveTexHeight;
        reallocatedAny = true;
      } else if (delta.dirtyCurveRowCount > 0) {
        final rowFloats = atlas.curveTexWidth * 4;
        final slice = Float32List.sublistView(
          atlas.curveData,
          delta.startCurveRow * rowFloats,
          delta.endCurveRow * rowFloats,
        );
        gl.activeTexture(web.WebGL2RenderingContext.TEXTURE0);
        gl.bindTexture(web.WebGL2RenderingContext.TEXTURE_2D, _curveTexture);
        gl.texSubImage2D(
          web.WebGL2RenderingContext.TEXTURE_2D,
          0,
          0,
          delta.startCurveRow,
          atlas.curveTexWidth.toJS,
          delta.dirtyCurveRowCount.toJS,
          web.WebGL2RenderingContext.RGBA.toJS,
          web.WebGL2RenderingContext.FLOAT,
          slice.toJS,
        );
        partialAny = true;
      }

      if (delta.bandTextureResized || atlas.bandTexHeight != _bandTexHeight) {
        gl.activeTexture(web.WebGL2RenderingContext.TEXTURE1);
        gl.bindTexture(web.WebGL2RenderingContext.TEXTURE_2D, _bandTexture);
        gl.texImage2D(
          web.WebGL2RenderingContext.TEXTURE_2D,
          0,
          web.WebGL2RenderingContext.RGBA8,
          atlas.bandTexWidth.toJS,
          atlas.bandTexHeight.toJS,
          0.toJS,
          web.WebGL2RenderingContext.RGBA,
          web.WebGL2RenderingContext.UNSIGNED_BYTE,
          atlas.bandData.toJS,
        );
        _bandTexHeight = atlas.bandTexHeight;
        reallocatedAny = true;
      } else if (delta.dirtyBandRowCount > 0) {
        final rowBytes = atlas.bandTexWidth * 4;
        final slice = Uint8List.sublistView(
          atlas.bandData,
          delta.startBandRow * rowBytes,
          delta.endBandRow * rowBytes,
        );
        gl.activeTexture(web.WebGL2RenderingContext.TEXTURE1);
        gl.bindTexture(web.WebGL2RenderingContext.TEXTURE_2D, _bandTexture);
        gl.texSubImage2D(
          web.WebGL2RenderingContext.TEXTURE_2D,
          0,
          0,
          delta.startBandRow,
          atlas.bandTexWidth.toJS,
          delta.dirtyBandRowCount.toJS,
          web.WebGL2RenderingContext.RGBA.toJS,
          web.WebGL2RenderingContext.UNSIGNED_BYTE,
          slice.toJS,
        );
        partialAny = true;
      }

      if (reallocatedAny) {
        _fullAtlasUploadCount++;
      }
      if (partialAny || !reallocatedAny) {
        _deltaAtlasUploadCount++;
      }
    });
  }

  /// Incrementally bakes uncached glyphs from [layout] and uploads the delta.
  SlugAtlasDelta ensureLayoutBaked(
    SlugParagraphLayout layout, {
    int colorPaletteIndex = 0,
  }) {
    _checkNotDisposed();
    if (layout.glyphs.isEmpty) {
      return SlugAtlasDelta.empty;
    }

    if (_uploadedAtlas != null && _internalAccumulator == null) {
      return SlugAtlasDelta.empty;
    }

    final acc = _internalAccumulator ??= SlugAtlasAccumulator(
      bandCount: _tuning.bandCount,
    );

    final byFace = <int, (SlugFontFace, List<int>)>{};
    for (final placed in layout.glyphs) {
      if (acc.contains(placed.key)) {
        continue;
      }
      final bucket = byFace.putIfAbsent(
        placed.face.faceId,
        () => (placed.face, <int>[]),
      );
      bucket.$2.add(placed.glyphId);
    }

    if (byFace.isEmpty) {
      return SlugAtlasDelta.empty;
    }

    final added = <SlugGlyphKey>[];
    int? minCurve;
    var maxCurve = -1;
    int? minBand;
    var maxBand = -1;
    var curveResized = false;
    var bandResized = false;

    SlugTimelineSpans.traceSync(SlugTimelineSpans.bakeAtlas, () {
      for (final entry in byFace.values) {
        final d = acc.append(entry.$1, entry.$2);
        if (d.isEmpty) continue;
        added.addAll(d.addedKeys);
        if (d.dirtyCurveRowCount > 0) {
          minCurve = minCurve == null
              ? d.startCurveRow
              : math.min(minCurve!, d.startCurveRow);
          maxCurve = math.max(maxCurve, d.endCurveRow);
        }
        if (d.dirtyBandRowCount > 0) {
          minBand = minBand == null
              ? d.startBandRow
              : math.min(minBand!, d.startBandRow);
          maxBand = math.max(maxBand, d.endBandRow);
        }
        curveResized = curveResized || d.curveTextureResized;
        bandResized = bandResized || d.bandTextureResized;
      }
    });

    if (added.isEmpty) {
      return SlugAtlasDelta.empty;
    }

    final combinedDelta = SlugAtlasDelta(
      startCurveRow: minCurve ?? 0,
      endCurveRow: minCurve == null ? 0 : maxCurve,
      startBandRow: minBand ?? 0,
      endBandRow: minBand == null ? 0 : maxBand,
      addedKeys: List<SlugGlyphKey>.unmodifiable(added),
      curveTextureResized: curveResized,
      bandTextureResized: bandResized,
    );
    uploadAtlasDelta(acc.snapshot(), combinedDelta);
    return combinedDelta;
  }

  /// Renders a Slug frame on WebGL2 and exports a synchronous [ui.Image].
  ui.Image? renderFrame({
    required ui.Size logicalSize,
    required double devicePixelRatio,
    required SlugDeformer deformer,
    SlugParagraphLayout? layout,
    ui.Color inkColor = const ui.Color(0xFF1E1A16),
    int colorPaletteIndex = 0,
    ui.Offset contentOffset = ui.Offset.zero,
    ui.Color backgroundColor = const ui.Color(0x00000000),
    Object? meshCacheKey,
    SlugGlyphMotionModifier motion = const .none(),
    required SlugTuning tuning,
    SlugTelemetryController? telemetry,
  }) {
    _checkNotDisposed();
    if (_isContextUnavailable ||
        logicalSize.width <= 0.0 ||
        logicalSize.height <= 0.0 ||
        !logicalSize.width.isFinite ||
        !logicalSize.height.isFinite ||
        devicePixelRatio <= 0.0 ||
        !devicePixelRatio.isFinite) {
      return null;
    }

    return SlugTimelineSpans.traceSync(SlugTimelineSpans.renderFrame, () {
      final encodeSw = Stopwatch()..start();

      final physW = math.max(1, (logicalSize.width * devicePixelRatio).ceil());
      final physH = math.max(1, (logicalSize.height * devicePixelRatio).ceil());
      _ensureCanvasSize(physW, physH);

      _pollTimerQuery();
      final capturing = telemetry != null && telemetry.isCapturing;
      final timerQuery = _beginTimerQuery(capturing);

      var meshBuildMs = 0.0;
      _WebGlMesh? glMesh;
      final atlas = _uploadedAtlas;
      if (layout != null && atlas != null && layout.glyphs.isNotEmpty) {
        final key =
            meshCacheKey ??
            (
              identityHashCode(layout),
              layout.text.length,
              layout.fontSize,
              inkColor.toARGB32(),
              colorPaletteIndex,
              contentOffset.dx,
              contentOffset.dy,
              deformer.meshLod,
              _atlasEpoch,
            );
        final cached = _lookupMesh(key, tuning.maxCachedMeshes);
        if (cached != null) {
          glMesh = cached;
        } else {
          final buildSw = Stopwatch()..start();
          glMesh = SlugTimelineSpans.traceSync(
            SlugTimelineSpans.buildMesh,
            () => _buildAndCacheMesh(
              cacheKey: key,
              layout: layout,
              atlas: atlas,
              inkColor: inkColor,
              colorPaletteIndex: colorPaletteIndex,
              contentOffset: contentOffset,
              maxCachedMeshes: tuning.maxCachedMeshes,
            ),
          );
          buildSw.stop();
          meshBuildMs = buildSw.elapsedMicroseconds / 1000.0;
        }
      }

      _syncAuxTextures();

      final gl = _gl;
      var drawCallCount = 0;

      SlugTimelineSpans.traceSync(SlugTimelineSpans.encodePass, () {
        gl.viewport(0, 0, physW, physH);
        final bgA = backgroundColor.a;
        gl.clearColor(
          backgroundColor.r * bgA,
          backgroundColor.g * bgA,
          backgroundColor.b * bgA,
          bgA,
        );
        gl.clear(web.WebGL2RenderingContext.COLOR_BUFFER_BIT);

        if (glMesh != null &&
            (glMesh.hasVectorGeometry || glMesh.hasSpriteGeometry)) {
          SlugUniformPacking.packVertUniforms(
            data: _vertUniformData,
            offsets: VertUniformOffsets.std140,
            logicalSize: logicalSize,
            physWidth: physW,
            physHeight: physH,
            deformer: deformer,
          );
          gl.bindBuffer(web.WebGL2RenderingContext.UNIFORM_BUFFER, _vertUbo);
          gl.bufferSubData(
            web.WebGL2RenderingContext.UNIFORM_BUFFER,
            0,
            _vertUniformBytes.toJS,
          );

          gl.enable(web.WebGL2RenderingContext.BLEND);
          gl.blendFuncSeparate(
            web.WebGL2RenderingContext.ONE,
            web.WebGL2RenderingContext.ONE_MINUS_SRC_ALPHA,
            web.WebGL2RenderingContext.ONE,
            web.WebGL2RenderingContext.ONE_MINUS_SRC_ALPHA,
          );

          if (glMesh.hasVectorGeometry) {
            SlugUniformPacking.packSlugFragUniforms(
              data: _slugFragUniformData,
              offsets: SlugFragUniformOffsets.std140,
              deformer: deformer,
              tuning: tuning,
            );
            gl.bindBuffer(
              web.WebGL2RenderingContext.UNIFORM_BUFFER,
              _slugFragUbo,
            );
            gl.bufferSubData(
              web.WebGL2RenderingContext.UNIFORM_BUFFER,
              0,
              _slugFragUniformBytes.toJS,
            );

            gl.activeTexture(web.WebGL2RenderingContext.TEXTURE0);
            gl.bindTexture(
              web.WebGL2RenderingContext.TEXTURE_2D,
              _curveTexture,
            );
            gl.activeTexture(web.WebGL2RenderingContext.TEXTURE1);
            gl.bindTexture(web.WebGL2RenderingContext.TEXTURE_2D, _bandTexture);
            gl.activeTexture(web.WebGL2RenderingContext.TEXTURE2);
            gl.bindTexture(
              web.WebGL2RenderingContext.TEXTURE_2D,
              _paintTexture,
            );

            gl.useProgram(_slugProgram);
            gl.bindVertexArray(glMesh.vectorVao);
            gl.drawElements(
              web.WebGL2RenderingContext.TRIANGLES,
              glMesh.vectorIndexCount,
              web.WebGL2RenderingContext.UNSIGNED_INT,
              0,
            );
            drawCallCount++;
          }

          if (glMesh.hasSpriteGeometry) {
            SlugUniformPacking.packSpriteFragUniforms(
              data: _spriteFragUniformData,
              offsets: SpriteFragUniformOffsets.std140,
              deformer: deformer,
            );
            gl.bindBuffer(
              web.WebGL2RenderingContext.UNIFORM_BUFFER,
              _spriteFragUbo,
            );
            gl.bufferSubData(
              web.WebGL2RenderingContext.UNIFORM_BUFFER,
              0,
              _spriteFragUniformBytes.toJS,
            );

            gl.activeTexture(web.WebGL2RenderingContext.TEXTURE3);
            gl.bindTexture(
              web.WebGL2RenderingContext.TEXTURE_2D,
              _spriteTexture,
            );

            gl.useProgram(_spriteProgram);
            gl.bindVertexArray(glMesh.spriteVao);
            gl.drawElements(
              web.WebGL2RenderingContext.TRIANGLES,
              glMesh.spriteIndexCount,
              web.WebGL2RenderingContext.UNSIGNED_INT,
              0,
            );
            drawCallCount++;
          }

          gl.bindVertexArray(null);
          gl.useProgram(null);
        }
      });

      _endTimerQuery(timerQuery);
      encodeSw.stop();
      final currentFrame = _frameIndex++;

      if (capturing) {
        telemetry.recordSample(
          SlugFrameSample(
            frameIndex: currentFrame,
            timestamp: _clock.elapsed,
            cpuEncodeMs: encodeSw.elapsedMicroseconds / 1000.0,
            gpuTimeMs: _lastObservedGpuMs,
            meshBuildMs: meshBuildMs,
            glyphCount: glMesh?.glyphCount ?? 0,
            triangleCount: glMesh?.totalTriangleCount ?? 0,
            drawCallCount: drawCallCount,
            framebufferWidth: physW,
            framebufferHeight: physH,
            renderPath: .liveVector,
            backend: .webGl2Offscreen,
          ),
        );
      }

      return SlugTimelineSpans.traceSync(
        SlugTimelineSpans.submit,
        _exportCanvasImageSync,
      );
    });
  }

  void _ensureCanvasSize(int physW, int physH) {
    if (_fbWidth == physW && _fbHeight == physH) return;
    _canvas.width = physW;
    _canvas.height = physH;
    _fbWidth = physW;
    _fbHeight = physH;
  }

  _WebGlMesh? _lookupMesh(Object key, int maxCachedMeshes) {
    final existing = _meshCache.remove(key);
    if (existing == null) return null;
    if (existing.hasSpriteGeometry &&
        existing.spriteAtlasHeightSnapshot != _spriteAtlas.height) {
      _deleteWebGlMesh(existing);
      return null;
    }
    _meshCache[key] = existing;
    while (_meshCache.length > maxCachedMeshes) {
      final evicted = _meshCache.remove(_meshCache.keys.first);
      if (evicted != null) _deleteWebGlMesh(evicted);
    }
    return existing;
  }

  _WebGlMesh _buildAndCacheMesh({
    required Object cacheKey,
    required SlugParagraphLayout layout,
    required SlugAtlas atlas,
    required ui.Color inkColor,
    required int colorPaletteIndex,
    required ui.Offset contentOffset,
    required int maxCachedMeshes,
  }) {
    final built = SlugMeshBuilder.buildLod0(
      layout: layout,
      atlas: atlas,
      paintTable: _paintTable,
      spriteAtlas: _spriteAtlas,
      inkColor: inkColor,
      colorPaletteIndex: colorPaletteIndex,
      contentOffset: contentOffset,
      colorGlyphCache: _colorGlyphCache,
    );

    final gl = _gl;

    web.WebGLVertexArrayObject? vecVao;
    web.WebGLBuffer? vecVb;
    web.WebGLBuffer? vecIb;
    if (built.hasVectorGeometry) {
      vecVao = gl.createVertexArray();
      vecVb = gl.createBuffer();
      vecIb = gl.createBuffer();
      gl.bindVertexArray(vecVao);
      gl.bindBuffer(web.WebGL2RenderingContext.ARRAY_BUFFER, vecVb);
      gl.bufferData(
        web.WebGL2RenderingContext.ARRAY_BUFFER,
        built.vectorVertices.toJS,
        web.WebGL2RenderingContext.STATIC_DRAW,
      );
      const stride = SlugBuiltMesh.vectorBytesPerVertex;
      void bindAttr(int loc, int size, int byteOffset) {
        gl.enableVertexAttribArray(loc);
        gl.vertexAttribPointer(
          loc,
          size,
          web.WebGL2RenderingContext.FLOAT,
          false,
          stride,
          byteOffset,
        );
      }

      bindAttr(0, 2, 0);
      bindAttr(1, 2, 8);
      bindAttr(2, 2, 16);
      bindAttr(3, 4, 24);
      bindAttr(4, 4, 40);
      bindAttr(5, 4, 56);
      bindAttr(6, 4, 72);
      bindAttr(7, 2, 88);
      bindAttr(8, 4, 96);

      gl.bindBuffer(web.WebGL2RenderingContext.ELEMENT_ARRAY_BUFFER, vecIb);
      gl.bufferData(
        web.WebGL2RenderingContext.ELEMENT_ARRAY_BUFFER,
        built.vectorIndices.toJS,
        web.WebGL2RenderingContext.STATIC_DRAW,
      );
      gl.bindVertexArray(null);
      gl.bindBuffer(web.WebGL2RenderingContext.ARRAY_BUFFER, null);
      gl.bindBuffer(web.WebGL2RenderingContext.ELEMENT_ARRAY_BUFFER, null);
    }

    web.WebGLVertexArrayObject? sprVao;
    web.WebGLBuffer? sprVb;
    web.WebGLBuffer? sprIb;
    if (built.hasSpriteGeometry) {
      sprVao = gl.createVertexArray();
      sprVb = gl.createBuffer();
      sprIb = gl.createBuffer();
      gl.bindVertexArray(sprVao);
      gl.bindBuffer(web.WebGL2RenderingContext.ARRAY_BUFFER, sprVb);
      gl.bufferData(
        web.WebGL2RenderingContext.ARRAY_BUFFER,
        built.spriteVertices.toJS,
        web.WebGL2RenderingContext.STATIC_DRAW,
      );
      const stride = SlugBuiltMesh.spriteBytesPerVertex;
      gl.enableVertexAttribArray(0);
      gl.vertexAttribPointer(
        0,
        2,
        web.WebGL2RenderingContext.FLOAT,
        false,
        stride,
        0,
      );
      gl.enableVertexAttribArray(1);
      gl.vertexAttribPointer(
        1,
        2,
        web.WebGL2RenderingContext.FLOAT,
        false,
        stride,
        8,
      );
      gl.enableVertexAttribArray(2);
      gl.vertexAttribPointer(
        2,
        4,
        web.WebGL2RenderingContext.FLOAT,
        false,
        stride,
        16,
      );

      gl.bindBuffer(web.WebGL2RenderingContext.ELEMENT_ARRAY_BUFFER, sprIb);
      gl.bufferData(
        web.WebGL2RenderingContext.ELEMENT_ARRAY_BUFFER,
        built.spriteIndices.toJS,
        web.WebGL2RenderingContext.STATIC_DRAW,
      );
      gl.bindVertexArray(null);
      gl.bindBuffer(web.WebGL2RenderingContext.ARRAY_BUFFER, null);
      gl.bindBuffer(web.WebGL2RenderingContext.ELEMENT_ARRAY_BUFFER, null);
    }

    final mesh = _WebGlMesh(
      vectorVao: vecVao,
      vectorVb: vecVb,
      vectorIb: vecIb,
      vectorIndexCount: built.vectorIndices.length,
      vectorTriangleCount: built.vectorTriangleCount,
      spriteVao: sprVao,
      spriteVb: sprVb,
      spriteIb: sprIb,
      spriteIndexCount: built.spriteIndices.length,
      spriteTriangleCount: built.spriteTriangleCount,
      glyphCount: built.glyphCount,
      spriteAtlasHeightSnapshot: built.spriteAtlasHeightSnapshot,
    );

    while (_meshCache.length >= maxCachedMeshes) {
      final evicted = _meshCache.remove(_meshCache.keys.first);
      if (evicted != null) _deleteWebGlMesh(evicted);
    }
    _meshCache[cacheKey] = mesh;
    return mesh;
  }

  void _syncAuxTextures() {
    if (_isContextUnavailable) return;
    final gl = _gl;

    if (_paintTable.hasPendingUpload || _paintTexHeight != _paintTable.height) {
      gl.activeTexture(web.WebGL2RenderingContext.TEXTURE2);
      gl.bindTexture(web.WebGL2RenderingContext.TEXTURE_2D, _paintTexture);
      if (_paintTable.resized || _paintTexHeight != _paintTable.height) {
        gl.texImage2D(
          web.WebGL2RenderingContext.TEXTURE_2D,
          0,
          web.WebGL2RenderingContext.RGBA32F,
          _paintTable.width.toJS,
          _paintTable.height.toJS,
          0.toJS,
          web.WebGL2RenderingContext.RGBA,
          web.WebGL2RenderingContext.FLOAT,
          _paintTable.data.toJS,
        );
        _paintTexHeight = _paintTable.height;
      } else {
        final startRow = _paintTable.dirtyStartRow;
        final rowCount = _paintTable.dirtyEndRow - startRow;
        if (rowCount > 0) {
          final rowFloats = _paintTable.width * 4;
          final slice = Float32List.sublistView(
            _paintTable.data,
            startRow * rowFloats,
            _paintTable.dirtyEndRow * rowFloats,
          );
          gl.texSubImage2D(
            web.WebGL2RenderingContext.TEXTURE_2D,
            0,
            0,
            startRow,
            _paintTable.width.toJS,
            rowCount.toJS,
            web.WebGL2RenderingContext.RGBA.toJS,
            web.WebGL2RenderingContext.FLOAT,
            slice.toJS,
          );
        }
      }
      _paintTable.markUploaded();
    }

    if (_spriteAtlas.hasPendingUpload ||
        _spriteTexHeight != _spriteAtlas.height) {
      gl.activeTexture(web.WebGL2RenderingContext.TEXTURE3);
      gl.bindTexture(web.WebGL2RenderingContext.TEXTURE_2D, _spriteTexture);
      if (_spriteAtlas.resized || _spriteTexHeight != _spriteAtlas.height) {
        gl.texImage2D(
          web.WebGL2RenderingContext.TEXTURE_2D,
          0,
          web.WebGL2RenderingContext.RGBA8,
          _spriteAtlas.width.toJS,
          _spriteAtlas.height.toJS,
          0.toJS,
          web.WebGL2RenderingContext.RGBA,
          web.WebGL2RenderingContext.UNSIGNED_BYTE,
          _spriteAtlas.pixels.toJS,
        );
        _spriteTexHeight = _spriteAtlas.height;
      } else {
        final startRow = _spriteAtlas.dirtyStartRow;
        final rowCount = _spriteAtlas.dirtyEndRow - startRow;
        if (rowCount > 0) {
          final rowBytes = _spriteAtlas.width * 4;
          final slice = Uint8List.sublistView(
            _spriteAtlas.pixels,
            startRow * rowBytes,
            _spriteAtlas.dirtyEndRow * rowBytes,
          );
          gl.texSubImage2D(
            web.WebGL2RenderingContext.TEXTURE_2D,
            0,
            0,
            startRow,
            _spriteAtlas.width.toJS,
            rowCount.toJS,
            web.WebGL2RenderingContext.RGBA.toJS,
            web.WebGL2RenderingContext.UNSIGNED_BYTE,
            slice.toJS,
          );
        }
      }
      _spriteAtlas.markUploaded();
    }
  }

  ui.Image? _exportCanvasImageSync() {
    final bitmap = _canvas.transferToImageBitmap();
    try {
      final imageOrFuture = ui_web.createImageFromImageBitmap(bitmap);
      if (imageOrFuture is ui.Image) {
        return imageOrFuture;
      }
      unawaited(imageOrFuture.then((image) => image.dispose()));
      return null;
    } on Object {
      bitmap.close();
      return null;
    }
  }

  void _pollTimerQuery() {
    final query = _pendingTimerQuery;
    if (query == null || !_hasTimerQueryExt) return;
    final gl = _gl;
    final available = _asJsBool(
      gl.getQueryParameter(
        query,
        web.WebGL2RenderingContext.QUERY_RESULT_AVAILABLE,
      ),
    );
    if (!available) return;

    final disjoint = _asJsBool(
      gl.getParameter(web.EXT_disjoint_timer_query_webgl2.GPU_DISJOINT_EXT),
    );
    if (!disjoint) {
      final rawNs = gl.getQueryParameter(
        query,
        web.WebGL2RenderingContext.QUERY_RESULT,
      );
      if (rawNs != null && rawNs.isA<JSNumber>()) {
        _lastObservedGpuMs = (rawNs as JSNumber).toDartDouble / 1e6;
      }
    }

    gl.deleteQuery(query);
    _pendingTimerQuery = null;
  }

  web.WebGLQuery? _beginTimerQuery(bool capturing) {
    if (!capturing || !_hasTimerQueryExt || _pendingTimerQuery != null) {
      return null;
    }
    final query = _gl.createQuery();
    if (query == null) return null;
    _gl.beginQuery(web.EXT_disjoint_timer_query_webgl2.TIME_ELAPSED_EXT, query);
    return query;
  }

  void _endTimerQuery(web.WebGLQuery? query) {
    if (query == null) return;
    _gl.endQuery(web.EXT_disjoint_timer_query_webgl2.TIME_ELAPSED_EXT);
    _pendingTimerQuery = query;
  }

  void _deleteWebGlMesh(_WebGlMesh mesh) {
    if (_isContextUnavailable) return;
    final gl = _gl;
    if (mesh.vectorVao != null) gl.deleteVertexArray(mesh.vectorVao);
    if (mesh.vectorVb != null) gl.deleteBuffer(mesh.vectorVb);
    if (mesh.vectorIb != null) gl.deleteBuffer(mesh.vectorIb);
    if (mesh.spriteVao != null) gl.deleteVertexArray(mesh.spriteVao);
    if (mesh.spriteVb != null) gl.deleteBuffer(mesh.spriteVb);
    if (mesh.spriteIb != null) gl.deleteBuffer(mesh.spriteIb);
  }

  void _clearMeshCache() {
    for (final m in _meshCache.values) {
      _deleteWebGlMesh(m);
    }
    _meshCache.clear();
  }

  /// Releases WebGL2 programs, VAOs, VBOs, textures, and event listeners.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _canvas.removeEventListener('webglcontextlost', _contextLostHandler);
    _canvas.removeEventListener(
      'webglcontextrestored',
      _contextRestoredHandler,
    );
    _releaseGpuResources(deleteObjects: !_gl.isContextLost());
    _colorGlyphCache.clear();
    _uploadedAtlas = null;
    _internalAccumulator = null;
  }

  void _releaseGpuResources({required bool deleteObjects}) {
    final gl = _gl;
    if (deleteObjects) {
      if (_pendingTimerQuery != null) gl.deleteQuery(_pendingTimerQuery);
      for (final m in _meshCache.values) {
        if (m.vectorVao != null) gl.deleteVertexArray(m.vectorVao);
        if (m.vectorVb != null) gl.deleteBuffer(m.vectorVb);
        if (m.vectorIb != null) gl.deleteBuffer(m.vectorIb);
        if (m.spriteVao != null) gl.deleteVertexArray(m.spriteVao);
        if (m.spriteVb != null) gl.deleteBuffer(m.spriteVb);
        if (m.spriteIb != null) gl.deleteBuffer(m.spriteIb);
      }
      if (_curveTexture != null) gl.deleteTexture(_curveTexture);
      if (_bandTexture != null) gl.deleteTexture(_bandTexture);
      if (_paintTexture != null) gl.deleteTexture(_paintTexture);
      if (_spriteTexture != null) gl.deleteTexture(_spriteTexture);
      if (_vertUbo != null) gl.deleteBuffer(_vertUbo);
      if (_slugFragUbo != null) gl.deleteBuffer(_slugFragUbo);
      if (_spriteFragUbo != null) gl.deleteBuffer(_spriteFragUbo);
      if (_slugProgram != null) gl.deleteProgram(_slugProgram);
      if (_spriteProgram != null) gl.deleteProgram(_spriteProgram);
    }
    _pendingTimerQuery = null;
    _meshCache.clear();
    _curveTexture = null;
    _bandTexture = null;
    _paintTexture = null;
    _spriteTexture = null;
    _vertUbo = null;
    _slugFragUbo = null;
    _spriteFragUbo = null;
    _slugProgram = null;
    _spriteProgram = null;
  }

  void _checkNotDisposed() {
    if (_disposed) {
      throw StateError('SlugEngine has already been disposed.');
    }
  }

  static bool _asJsBool(JSAny? value) {
    if (value == null) return false;
    if (value.isA<JSBoolean>()) return (value as JSBoolean).toDart;
    if (value.isA<JSNumber>()) return (value as JSNumber).toDartInt != 0;
    return false;
  }
}
