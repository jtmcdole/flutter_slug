/// @docImport 'slug_engine.dart';
library;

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
import 'slug_camera.dart';
import 'slug_layer.dart';
import 'slug_mesh_builder.dart';
import 'slug_motion_table.dart';
import 'slug_paint_table.dart';
import 'slug_render_plan.dart';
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
    required this.sheetVert,
    required this.sheetFrag,
    required this.decorVert,
    required this.decorFrag,
  });

  final String slugVert;
  final String slugFrag;
  final String spriteVert;
  final String spriteFrag;
  final String sheetVert;
  final String sheetFrag;
  final String decorVert;
  final String decorFrag;
}

/// Zero-PlatformView WebGL2 `OffscreenCanvas` GPU backend for [SlugEngine].
///
/// Translates the single-source GLSL 460 shaders into `#version 300 es`,
/// runs front-to-back disjoint-bit hardware stencil masking (resetting
/// `gl.stencilMask(0xFF)` before every `gl.clear`), supports incremental
/// `texSubImage2D` dirty-row uploads, queries GPU frame latency via
/// `EXT_disjoint_timer_query_webgl2` when available, and exports frames
/// synchronously via `OffscreenCanvas.transferToImageBitmap()` ->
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
    _sheetFragUniformData = ByteData.sublistView(_sheetFragUniformBytes);
    _decorFragUniformData = ByteData.sublistView(_decorFragUniformBytes);
    _contextLostHandler = _onContextLost.toJS;
    _contextRestoredHandler = _onContextRestored.toJS;
    _canvas.addEventListener('webglcontextlost', _contextLostHandler);
    _canvas.addEventListener('webglcontextrestored', _contextRestoredHandler);
    _initGpuResources();
  }

  static const int _vertUboBinding = 0;
  static const int _slugFragUboBinding = 1;
  static const int _spriteFragUboBinding = 2;
  static const int _sheetFragUboBinding = 3;
  static const int _decorFragUboBinding = 4;
  static const int _sheetGridSubdivisions = 64;

  /// Creates and initializes the WebGL2 `OffscreenCanvas` backend.
  static Future<SlugEngineBackend> create({required SlugTuning tuning}) async {
    final files = await Future.wait<String>([
      _loadShaderText('surface_math.glsl'),
      _loadShaderText('slug_text.vert'),
      _loadShaderText('slug_text.frag'),
      _loadShaderText('emoji_sprite.vert'),
      _loadShaderText('emoji_sprite.frag'),
      _loadShaderText('sheet_surface.vert'),
      _loadShaderText('sheet_surface.frag'),
      _loadShaderText('decor_quad.vert'),
      _loadShaderText('decor_quad.frag'),
    ]);

    final sharedMath = _prepareStd140(files[0]);
    final sources = _WebShaderSources(
      slugVert: _translateToGles300(files[1], sharedMath: sharedMath),
      slugFrag: _translateToGles300(files[2]),
      spriteVert: _translateToGles300(files[3], sharedMath: sharedMath),
      spriteFrag: _translateToGles300(files[4]),
      sheetVert: _translateToGles300(files[5], sharedMath: sharedMath),
      sheetFrag: _translateToGles300(files[6]),
      decorVert: _translateToGles300(files[7], sharedMath: sharedMath),
      decorFrag: _translateToGles300(files[8]),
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
    // Prefer the compile-time embedded shader sources (verified byte-for-byte
    // against `shaders/` by shader_parity_suite_io.dart) so Web startup performs
    // zero async AssetManifest / rootBundle network requests.
    final embedded = kSlugWebFallbackShaderSources[fileName];
    if (embedded != null) {
      return embedded;
    }
    for (final key in [
      'packages/flutter_slug/shaders/$fileName',
      'shaders/$fileName',
    ]) {
      try {
        return await rootBundle
            .loadString(key)
            .timeout(
              const Duration(seconds: 15),
              onTimeout: () => throw TimeoutException(
                'Timed out after 15s loading shader asset "$key".',
                const Duration(seconds: 15),
              ),
            );
      } on Object {
        // Try next asset key.
      }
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
        )
        .replaceFirst(
          'uniform SheetFragUniforms {',
          'layout(std140) uniform SheetFragUniforms {',
        )
        .replaceFirst(
          'uniform DecorFragUniforms {',
          'layout(std140) uniform DecorFragUniforms {',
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
  final Uint8List _sheetFragUniformBytes = Uint8List(
    SheetFragUniformOffsets.std140.totalSize,
  );
  final Uint8List _decorFragUniformBytes = Uint8List(
    DecorFragUniformOffsets.std140.totalSize,
  );
  late final ByteData _vertUniformData;
  late final ByteData _slugFragUniformData;
  late final ByteData _spriteFragUniformData;
  late final ByteData _sheetFragUniformData;
  late final ByteData _decorFragUniformData;

  late final JSExportedDartFunction _contextLostHandler;
  late final JSExportedDartFunction _contextRestoredHandler;

  web.WebGLProgram? _slugProgram;
  web.WebGLProgram? _spriteProgram;
  web.WebGLProgram? _sheetProgram;
  web.WebGLProgram? _decorProgram;
  web.WebGLBuffer? _vertUbo;
  web.WebGLBuffer? _slugFragUbo;
  web.WebGLBuffer? _spriteFragUbo;
  web.WebGLBuffer? _sheetFragUbo;
  web.WebGLBuffer? _decorFragUbo;

  web.WebGLVertexArrayObject? _flatSheetVao;
  web.WebGLBuffer? _flatSheetVb;
  web.WebGLBuffer? _flatSheetIb;
  int _flatSheetIndexCount = 0;

  web.WebGLVertexArrayObject? _gridSheetVao;
  web.WebGLBuffer? _gridSheetVb;
  web.WebGLBuffer? _gridSheetIb;
  int _gridSheetIndexCount = 0;

  web.WebGLVertexArrayObject? _decorVao;
  web.WebGLBuffer? _decorVb;
  web.WebGLBuffer? _decorIb;

  web.WebGLTexture? _curveTexture;
  web.WebGLTexture? _bandTexture;
  web.WebGLTexture? _paintTexture;
  web.WebGLTexture? _spriteTexture;
  web.WebGLTexture? _identityMotionTexture;
  web.WebGLTexture? _motionTexture;

  SlugAtlas? _uploadedAtlas;
  int _curveTexHeight = 0;
  int _bandTexHeight = 0;
  int _paintTexHeight = 0;
  int _spriteTexHeight = 0;
  int _motionTexHeight = 0;
  int _atlasEpoch = 0;

  SlugAtlasAccumulator? _internalAccumulator;
  final SlugPaintTable _paintTable = SlugPaintTable();
  final SlugSpriteAtlas _spriteAtlas = SlugSpriteAtlas();
  final SlugMotionTable _motionTable = SlugMotionTable();
  final Map<(SlugGlyphKey, int), SlugColorGlyph?> _colorGlyphCache = {};
  final LinkedHashMap<Object, _WebGlMesh> _meshCache =
      LinkedHashMap<Object, _WebGlMesh>();

  bool _hasTimerQueryExt = false;
  web.WebGLQuery? _pendingTimerQuery;
  double _lastObservedGpuMs = 0.0;

  int _fbWidth = 0;
  int _fbHeight = 0;
  int _activeRetainedSnapshotCount = 0;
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

  /// Monotonic full-atlas epoch counter.
  int get atlasEpoch => _atlasEpoch;

  /// Number of color surfaces allocated (`1` for single `OffscreenCanvas`).
  int get colorRingTextureCount =>
      !_disposed && _fbWidth > 0 && _fbHeight > 0 ? 1 : 0;

  /// Number of live ring-isolated retained surface snapshots.
  int get retainedSnapshotCount => _activeRetainedSnapshotCount;

  /// Number of stencil buffers retained (`1` built into `OffscreenCanvas`).
  int get stencilTextureCount =>
      !_disposed && _fbWidth > 0 && _fbHeight > 0 ? 1 : 0;

  /// Physical stencil buffer width in pixels (`0` when unallocated).
  int get stencilTextureWidth => stencilTextureCount > 0 ? _fbWidth : 0;

  /// Physical stencil buffer height in pixels (`0` when unallocated).
  int get stencilTextureHeight => stencilTextureCount > 0 ? _fbHeight : 0;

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
        'a_clusterMeta': 9,
        'a_gridCoord': 10,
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
        'a_clusterMeta': 3,
        'a_gridCoord': 4,
      },
      uboBindings: const {
        'VertUniforms': _vertUboBinding,
        'SpriteFragUniforms': _spriteFragUboBinding,
      },
      label: 'EmojiSprite',
    );

    _sheetProgram = _linkProgram(
      vertSource: _sources.sheetVert,
      fragSource: _sources.sheetFrag,
      attribLocations: const {'a_uv': 0},
      uboBindings: const {
        'VertUniforms': _vertUboBinding,
        'SheetFragUniforms': _sheetFragUboBinding,
      },
      label: 'SheetSurface',
    );

    _decorProgram = _linkProgram(
      vertSource: _sources.decorVert,
      fragSource: _sources.decorFrag,
      attribLocations: const {'a_localPos': 0, 'a_color': 1},
      uboBindings: const {
        'VertUniforms': _vertUboBinding,
        'DecorFragUniforms': _decorFragUboBinding,
      },
      label: 'DecorQuad',
    );

    gl.useProgram(_slugProgram);
    final curveLoc = gl.getUniformLocation(_slugProgram!, 'u_curveTex');
    final bandLoc = gl.getUniformLocation(_slugProgram!, 'u_bandTex');
    final paintLoc = gl.getUniformLocation(_slugProgram!, 'u_paintTex');
    final slugMotionLoc = gl.getUniformLocation(_slugProgram!, 'u_motionTex');
    if (curveLoc != null) gl.uniform1i(curveLoc, 0);
    if (bandLoc != null) gl.uniform1i(bandLoc, 1);
    if (paintLoc != null) gl.uniform1i(paintLoc, 2);
    if (slugMotionLoc != null) gl.uniform1i(slugMotionLoc, 4);

    gl.useProgram(_spriteProgram);
    final spriteLoc = gl.getUniformLocation(_spriteProgram!, 'u_spriteAtlas');
    final spriteMotionLoc = gl.getUniformLocation(
      _spriteProgram!,
      'u_motionTex',
    );
    if (spriteLoc != null) gl.uniform1i(spriteLoc, 3);
    if (spriteMotionLoc != null) gl.uniform1i(spriteMotionLoc, 4);
    gl.useProgram(null);

    _vertUbo = _createUbo(_vertUniformBytes, _vertUboBinding);
    _slugFragUbo = _createUbo(_slugFragUniformBytes, _slugFragUboBinding);
    _spriteFragUbo = _createUbo(_spriteFragUniformBytes, _spriteFragUboBinding);
    _sheetFragUbo = _createUbo(_sheetFragUniformBytes, _sheetFragUboBinding);
    _decorFragUbo = _createUbo(_decorFragUniformBytes, _decorFragUboBinding);

    _initSheetMeshes();
    _initDecorMesh();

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
    _identityMotionTexture = _create2DTexture(
      unit: web.WebGL2RenderingContext.TEXTURE4,
      linear: false,
    );
    gl.texImage2D(
      web.WebGL2RenderingContext.TEXTURE_2D,
      0,
      web.WebGL2RenderingContext.RGBA32F,
      1.toJS,
      1.toJS,
      0.toJS,
      web.WebGL2RenderingContext.RGBA,
      web.WebGL2RenderingContext.FLOAT,
      Float32List.fromList([0.0, 0.0, 1.0, 0.0]).toJS,
    );
    _motionTexture = _create2DTexture(
      unit: web.WebGL2RenderingContext.TEXTURE4,
      linear: false,
    );
    gl.texImage2D(
      web.WebGL2RenderingContext.TEXTURE_2D,
      0,
      web.WebGL2RenderingContext.RGBA32F,
      kSlugMotionTexWidth.toJS,
      1.toJS,
      0.toJS,
      web.WebGL2RenderingContext.RGBA,
      web.WebGL2RenderingContext.FLOAT,
      Float32List(kSlugMotionTexWidth * 4).toJS,
    );
    _motionTexHeight = 1;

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

  void _initSheetMeshes() {
    final (flatVerts, flatIdx) = SlugMeshBuilder.buildSheetGrid(1, 1);
    final (flatVao, flatVb, flatIb) = _createSheetVao(flatVerts, flatIdx);
    _flatSheetVao = flatVao;
    _flatSheetVb = flatVb;
    _flatSheetIb = flatIb;
    _flatSheetIndexCount = flatIdx.length;

    final (gridVerts, gridIdx) = SlugMeshBuilder.buildSheetGrid(
      _sheetGridSubdivisions,
      _sheetGridSubdivisions,
    );
    final (gridVao, gridVb, gridIb) = _createSheetVao(gridVerts, gridIdx);
    _gridSheetVao = gridVao;
    _gridSheetVb = gridVb;
    _gridSheetIb = gridIb;
    _gridSheetIndexCount = gridIdx.length;
  }

  void _initDecorMesh() {
    final gl = _gl;
    _decorVao = gl.createVertexArray();
    _decorVb = gl.createBuffer();
    _decorIb = gl.createBuffer();

    gl.bindVertexArray(_decorVao);
    gl.bindBuffer(web.WebGL2RenderingContext.ARRAY_BUFFER, _decorVb);
    const stride = SlugBuiltMesh.decorBytesPerVertex;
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
      4,
      web.WebGL2RenderingContext.FLOAT,
      false,
      stride,
      8,
    );
    gl.bindBuffer(web.WebGL2RenderingContext.ELEMENT_ARRAY_BUFFER, _decorIb);
    gl.bindVertexArray(null);
    gl.bindBuffer(web.WebGL2RenderingContext.ARRAY_BUFFER, null);
    gl.bindBuffer(web.WebGL2RenderingContext.ELEMENT_ARRAY_BUFFER, null);
  }

  (web.WebGLVertexArrayObject?, web.WebGLBuffer?, web.WebGLBuffer?)
  _createSheetVao(Float32List verts, Uint16List indices) {
    final gl = _gl;
    final vao = gl.createVertexArray();
    final vb = gl.createBuffer();
    final ib = gl.createBuffer();

    gl.bindVertexArray(vao);
    gl.bindBuffer(web.WebGL2RenderingContext.ARRAY_BUFFER, vb);
    gl.bufferData(
      web.WebGL2RenderingContext.ARRAY_BUFFER,
      verts.toJS,
      web.WebGL2RenderingContext.STATIC_DRAW,
    );
    gl.enableVertexAttribArray(0);
    gl.vertexAttribPointer(0, 2, web.WebGL2RenderingContext.FLOAT, false, 8, 0);

    gl.bindBuffer(web.WebGL2RenderingContext.ELEMENT_ARRAY_BUFFER, ib);
    gl.bufferData(
      web.WebGL2RenderingContext.ELEMENT_ARRAY_BUFFER,
      indices.toJS,
      web.WebGL2RenderingContext.STATIC_DRAW,
    );

    gl.bindVertexArray(null);
    gl.bindBuffer(web.WebGL2RenderingContext.ARRAY_BUFFER, null);
    gl.bindBuffer(web.WebGL2RenderingContext.ELEMENT_ARRAY_BUFFER, null);
    return (vao, vb, ib);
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

  web.WebGLTexture? _create2DTexture({
    required int unit,
    required bool linear,
  }) {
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

      if (delta.curveTextureResized ||
          atlas.curveTexHeight != _curveTexHeight) {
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

  /// Renders a single Slug layer on WebGL2 and exports a synchronous [ui.Image].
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
    ui.TextRange? selection,
    ui.Color selectionColor = const ui.Color(0x553B82F6),
    int? caretOffset,
    SlugTextAffinity caretAffinity = .downstream,
    ui.Color? caretColor,
    double caretWidth = 2.0,
    bool isolateOutput = false,
    SlugCamera camera = const .identity(),
    required SlugTuning tuning,
    SlugTelemetryController? telemetry,
  }) => renderLayers(
    logicalSize: logicalSize,
    devicePixelRatio: devicePixelRatio,
    layers: [
      SlugLayer(
        deformer: deformer,
        layout: layout,
        inkColor: inkColor,
        colorPaletteIndex: colorPaletteIndex,
        contentOffset: contentOffset,
        meshCacheKey: meshCacheKey,
        motion: motion,
        selection: selection,
        selectionColor: selectionColor,
        caretOffset: caretOffset,
        caretAffinity: caretAffinity,
        caretColor: caretColor,
        caretWidth: caretWidth,
      ),
    ],
    backgroundColor: backgroundColor,
    isolateOutput: isolateOutput,
    camera: camera,
    tuning: tuning,
    telemetry: telemetry,
  );

  /// Renders an ordered back-to-front stack of [SlugLayer]s in a single
  /// front-to-back stenciled WebGL2 render pass.
  ui.Image? renderLayers({
    required ui.Size logicalSize,
    required double devicePixelRatio,
    required List<SlugLayer> layers,
    ui.Color backgroundColor = const ui.Color(0x00000000),
    bool isolateOutput = false,
    SlugCamera camera = const .identity(),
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

      final physW = math.max(
        1,
        (logicalSize.width * devicePixelRatio - 1e-6).ceil(),
      );
      final physH = math.max(
        1,
        (logicalSize.height * devicePixelRatio - 1e-6).ceil(),
      );
      _ensureCanvasSize(physW, physH);

      _pollTimerQuery();
      final capturing = telemetry != null && telemetry.isCapturing;
      final timerQuery = _beginTimerQuery(capturing);

      final plan = SlugRenderPlan.build(
        layers: layers,
        logicalSize: logicalSize,
      );

      var meshBuildMs = 0.0;
      final subPassMeshes = List<_WebGlMesh?>.filled(
        plan.subPasses.length,
        null,
      );
      final subPassMotions = List<({int baseCluster, int clusterCount})>.filled(
        plan.subPasses.length,
        (baseCluster: 0, clusterCount: 0),
      );
      final subPassDecors =
          List<
            ({Float32List vertices, Uint32List indices, int triangleCount})?
          >.filled(plan.subPasses.length, null);

      _motionTable.reset();
      final atlas = _uploadedAtlas;
      for (var i = 0; i < plan.subPasses.length; i++) {
        final sp = plan.subPasses[i];
        if (sp.decorations.isNotEmpty) {
          final builtDecor = SlugMeshBuilder.buildDecorationMesh(
            decorations: sp.decorations,
            lod: sp.deformer.meshLod,
            mirrorAxisX: sp.mirrorAxisX,
          );
          if (builtDecor.indices.isNotEmpty) {
            subPassDecors[i] = builtDecor;
          }
        }
        final layout = sp.inkLayout;
        if (atlas == null || layout == null || layout.glyphs.isEmpty) {
          continue;
        }
        final (mesh, builtMs) = _resolveOrBuildMesh(
          layout: layout,
          atlas: atlas,
          lod: sp.deformer.meshLod,
          inkColor: sp.inkColor,
          colorPaletteIndex: sp.colorPaletteIndex,
          contentOffset: sp.contentOffset,
          mirrorAxisX: sp.mirrorAxisX,
          explicitCacheKey: sp.meshCacheKey,
          maxCachedMeshes: tuning.maxCachedMeshes,
        );
        subPassMeshes[i] = mesh;
        meshBuildMs += builtMs;
        subPassMotions[i] = _motionTable.append(
          motion: sp.motion,
          layoutClusterCount: layout.clusters.length,
        );
      }

      _syncAuxTextures();
      _syncMotionTexture();

      final gl = _gl;
      final isOverdraw = tuning.debugOverlay == .overdraw;
      var drawCallCount = 0;
      var totalGlyphCount = 0;
      var totalTriangleCount = 0;

      SlugTimelineSpans.traceSync(SlugTimelineSpans.encodePass, () {
        gl.viewport(0, 0, physW, physH);
        // CRITICAL WebGL2 rule: restore full 0xFF stencil write mask BEFORE
        // clearing STENCIL_BUFFER_BIT so previous frames' 0x00 mask never
        // blocks the clear.
        gl.stencilMask(0xFF);
        gl.clearStencil(0);
        final bgA = backgroundColor.a;
        gl.clearColor(
          backgroundColor.r * bgA,
          backgroundColor.g * bgA,
          backgroundColor.b * bgA,
          bgA,
        );
        gl.clear(
          web.WebGL2RenderingContext.COLOR_BUFFER_BIT |
              web.WebGL2RenderingContext.STENCIL_BUFFER_BIT,
        );

        gl.activeTexture(web.WebGL2RenderingContext.TEXTURE0);
        gl.bindTexture(web.WebGL2RenderingContext.TEXTURE_2D, _curveTexture);
        gl.activeTexture(web.WebGL2RenderingContext.TEXTURE1);
        gl.bindTexture(web.WebGL2RenderingContext.TEXTURE_2D, _bandTexture);
        gl.activeTexture(web.WebGL2RenderingContext.TEXTURE2);
        gl.bindTexture(web.WebGL2RenderingContext.TEXTURE_2D, _paintTexture);
        gl.activeTexture(web.WebGL2RenderingContext.TEXTURE3);
        gl.bindTexture(web.WebGL2RenderingContext.TEXTURE_2D, _spriteTexture);
        gl.activeTexture(web.WebGL2RenderingContext.TEXTURE4);
        gl.bindTexture(
          web.WebGL2RenderingContext.TEXTURE_2D,
          _motionTable.isActive ? _motionTexture : _identityMotionTexture,
        );

        for (var i = 0; i < plan.subPasses.length; i++) {
          final sp = plan.subPasses[i];
          final glMesh = subPassMeshes[i];
          final decorMesh = subPassDecors[i];
          final motionSlice = subPassMotions[i];
          final hasSheet = sp.sheetColor != null && sp.sheetColor!.a > 0.001;
          final hasDecor = decorMesh != null && decorMesh.indices.isNotEmpty;
          final hasMesh =
              glMesh != null &&
              (glMesh.hasVectorGeometry || glMesh.hasSpriteGeometry);
          if (!hasSheet && !hasDecor && !hasMesh) continue;

          SlugUniformPacking.packVertUniforms(
            data: _vertUniformData,
            offsets: VertUniformOffsets.std140,
            logicalSize: logicalSize,
            physWidth: physW,
            physHeight: physH,
            deformer: sp.deformer,
            sheetRect: sp.sheetRect,
            cylinderFold: sp.cylinderFold,
            motionBaseCluster: motionSlice.baseCluster,
            motionClusterCount: motionSlice.clusterCount,
            camera: camera,
          );
          gl.bindBuffer(web.WebGL2RenderingContext.UNIFORM_BUFFER, _vertUbo);
          gl.bufferSubData(
            web.WebGL2RenderingContext.UNIFORM_BUFFER,
            0,
            _vertUniformBytes.toJS,
          );

          if (hasSheet) {
            SlugUniformPacking.packSheetFragUniforms(
              data: _sheetFragUniformData,
              offsets: SheetFragUniformOffsets.std140,
              deformer: sp.deformer,
              sheetColor: sp.sheetColor!,
              sheetRect: sp.sheetRect,
              cornerRadius: sp.sheetCornerRadius,
              borderWidth: sp.sheetBorderWidth,
              borderColor: sp.sheetBorderColor,
              curlShadow: sp.curlShadow,
              curlActive: sp.curlActive,
              layerMode: sp.layerMode,
              spineX: sp.spineX,
              gutterStrength: sp.gutterShadowStrength,
              landingBlend: sp.landingBlend,
              paperGrainIntensity: sp.paperGrainIntensity,
            );
            gl.bindBuffer(
              web.WebGL2RenderingContext.UNIFORM_BUFFER,
              _sheetFragUbo,
            );
            gl.bufferSubData(
              web.WebGL2RenderingContext.UNIFORM_BUFFER,
              0,
              _sheetFragUniformBytes.toJS,
            );

            _applyStencil(sp.sheetStencil);
            if (sp.sheetOpaque) {
              gl.disable(web.WebGL2RenderingContext.BLEND);
            } else {
              gl.enable(web.WebGL2RenderingContext.BLEND);
              gl.blendFuncSeparate(
                web.WebGL2RenderingContext.ONE,
                web.WebGL2RenderingContext.ONE_MINUS_SRC_ALPHA,
                web.WebGL2RenderingContext.ONE,
                web.WebGL2RenderingContext.ONE_MINUS_SRC_ALPHA,
              );
            }

            final vao = sp.sheetUsesGrid ? _gridSheetVao : _flatSheetVao;
            final idxCount = sp.sheetUsesGrid
                ? _gridSheetIndexCount
                : _flatSheetIndexCount;

            gl.useProgram(_sheetProgram);
            gl.bindVertexArray(vao);
            gl.drawElements(
              web.WebGL2RenderingContext.TRIANGLES,
              idxCount,
              web.WebGL2RenderingContext.UNSIGNED_SHORT,
              0,
            );
            drawCallCount++;
            totalTriangleCount += idxCount ~/ 3;
          }

          if (hasDecor) {
            SlugUniformPacking.packDecorFragUniforms(
              data: _decorFragUniformData,
              offsets: DecorFragUniformOffsets.std140,
              deformer: sp.deformer,
              tuning: tuning,
              curlShadow: sp.curlShadow,
              curlActive: sp.curlActive,
              layerMode: sp.layerMode,
              spineX: sp.spineX,
              invSpineBand: sp.invSpineBand,
              gutterStrength: sp.gutterShadowStrength,
              landingBlend: sp.landingBlend,
            );
            gl.bindBuffer(
              web.WebGL2RenderingContext.UNIFORM_BUFFER,
              _decorFragUbo,
            );
            gl.bufferSubData(
              web.WebGL2RenderingContext.UNIFORM_BUFFER,
              0,
              _decorFragUniformBytes.toJS,
            );

            _applyStencil(sp.inkStencil);
            gl.enable(web.WebGL2RenderingContext.BLEND);
            _applyInkBlend(isOverdraw);

            gl.useProgram(_decorProgram);
            gl.bindVertexArray(_decorVao);
            gl.bindBuffer(web.WebGL2RenderingContext.ARRAY_BUFFER, _decorVb);
            gl.bufferData(
              web.WebGL2RenderingContext.ARRAY_BUFFER,
              decorMesh.vertices.toJS,
              web.WebGL2RenderingContext.DYNAMIC_DRAW,
            );
            gl.bindBuffer(
              web.WebGL2RenderingContext.ELEMENT_ARRAY_BUFFER,
              _decorIb,
            );
            gl.bufferData(
              web.WebGL2RenderingContext.ELEMENT_ARRAY_BUFFER,
              decorMesh.indices.toJS,
              web.WebGL2RenderingContext.DYNAMIC_DRAW,
            );
            gl.drawElements(
              web.WebGL2RenderingContext.TRIANGLES,
              decorMesh.indices.length,
              web.WebGL2RenderingContext.UNSIGNED_INT,
              0,
            );
            drawCallCount++;
            totalTriangleCount += decorMesh.triangleCount;
          }

          if (hasMesh) {
            _applyStencil(sp.inkStencil);
            gl.enable(web.WebGL2RenderingContext.BLEND);
            _applyInkBlend(isOverdraw);
            totalGlyphCount += glMesh.glyphCount;

            if (glMesh.hasVectorGeometry) {
              SlugUniformPacking.packSlugFragUniforms(
                data: _slugFragUniformData,
                offsets: SlugFragUniformOffsets.std140,
                deformer: sp.deformer,
                tuning: tuning,
                curlShadow: sp.curlShadow,
                curlActive: sp.curlActive,
                layerMode: sp.layerMode,
                spineX: sp.spineX,
                invSpineBand: sp.invSpineBand,
                gutterStrength: sp.gutterShadowStrength,
                landingBlend: sp.landingBlend,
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

              gl.useProgram(_slugProgram);
              gl.bindVertexArray(glMesh.vectorVao);
              gl.drawElements(
                web.WebGL2RenderingContext.TRIANGLES,
                glMesh.vectorIndexCount,
                web.WebGL2RenderingContext.UNSIGNED_INT,
                0,
              );
              drawCallCount++;
              totalTriangleCount += glMesh.vectorTriangleCount;
            }

            if (glMesh.hasSpriteGeometry) {
              SlugUniformPacking.packSpriteFragUniforms(
                data: _spriteFragUniformData,
                offsets: SpriteFragUniformOffsets.std140,
                deformer: sp.deformer,
                tuning: tuning,
                curlShadow: sp.curlShadow,
                curlActive: sp.curlActive,
                layerMode: sp.layerMode,
                spineX: sp.spineX,
                invSpineBand: sp.invSpineBand,
                gutterStrength: sp.gutterShadowStrength,
                landingBlend: sp.landingBlend,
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

              gl.useProgram(_spriteProgram);
              gl.bindVertexArray(glMesh.spriteVao);
              gl.drawElements(
                web.WebGL2RenderingContext.TRIANGLES,
                glMesh.spriteIndexCount,
                web.WebGL2RenderingContext.UNSIGNED_INT,
                0,
              );
              drawCallCount++;
              totalTriangleCount += glMesh.spriteTriangleCount;
            }
          }
        }

        gl.stencilMask(0xFF);
        gl.disable(web.WebGL2RenderingContext.STENCIL_TEST);
        gl.bindVertexArray(null);
        gl.useProgram(null);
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
            glyphCount: totalGlyphCount,
            triangleCount: totalTriangleCount,
            drawCallCount: drawCallCount,
            framebufferWidth: physW,
            framebufferHeight: physH,
            renderPath: .liveVector,
            backend: .webGl2Offscreen,
          ),
        );
      }

      final exported = SlugTimelineSpans.traceSync(
        SlugTimelineSpans.submit,
        _exportCanvasImageSync,
      );
      if (isolateOutput && exported != null) {
        _activeRetainedSnapshotCount++;
      }
      return exported;
    });
  }

  void _applyInkBlend(bool isOverdraw) {
    final gl = _gl;
    if (isOverdraw) {
      gl.blendFuncSeparate(
        web.WebGL2RenderingContext.ONE,
        web.WebGL2RenderingContext.ONE,
        web.WebGL2RenderingContext.ONE,
        web.WebGL2RenderingContext.ONE,
      );
    } else {
      gl.blendFuncSeparate(
        web.WebGL2RenderingContext.ONE,
        web.WebGL2RenderingContext.ONE_MINUS_SRC_ALPHA,
        web.WebGL2RenderingContext.ONE,
        web.WebGL2RenderingContext.ONE_MINUS_SRC_ALPHA,
      );
    }
  }

  /// Disposes an isolated retained snapshot and decrements tracking count.
  void releaseRetainedImage(ui.Image image) {
    image.dispose();
    if (_activeRetainedSnapshotCount > 0) {
      _activeRetainedSnapshotCount--;
    }
  }

  /// Records a zero-GPU-draw retained cache telemetry sample.
  void recordRetainedCacheHit({
    required int framebufferWidth,
    required int framebufferHeight,
    required double cpuEncodeMs,
    SlugTelemetryController? telemetry,
  }) {
    final currentFrame = _frameIndex++;
    if (telemetry != null && telemetry.isCapturing) {
      telemetry.recordSample(
        SlugFrameSample(
          frameIndex: currentFrame,
          timestamp: _clock.elapsed,
          cpuEncodeMs: cpuEncodeMs,
          gpuTimeMs: 0.0,
          meshBuildMs: 0.0,
          glyphCount: 0,
          triangleCount: 0,
          drawCallCount: 0,
          framebufferWidth: framebufferWidth,
          framebufferHeight: framebufferHeight,
          renderPath: .retainedCache,
          backend: .webGl2Offscreen,
        ),
      );
    }
  }

  void _applyStencil(SlugStencilState st) {
    final gl = _gl;
    switch (st.mode) {
      case .none:
        gl.disable(web.WebGL2RenderingContext.STENCIL_TEST);
      case .stampOpaqueSheet:
        gl.enable(web.WebGL2RenderingContext.STENCIL_TEST);
        gl.stencilFunc(
          st.readMask == 0
              ? web.WebGL2RenderingContext.ALWAYS
              : web.WebGL2RenderingContext.EQUAL,
          st.reference,
          st.readMask,
        );
        gl.stencilMask(st.writeMask);
        gl.stencilOp(
          web.WebGL2RenderingContext.KEEP,
          web.WebGL2RenderingContext.KEEP,
          web.WebGL2RenderingContext.REPLACE,
        );
      case .matchSheetBit:
        gl.enable(web.WebGL2RenderingContext.STENCIL_TEST);
        gl.stencilFunc(
          web.WebGL2RenderingContext.EQUAL,
          st.reference,
          st.readMask,
        );
        gl.stencilMask(0x00);
        gl.stencilOp(
          web.WebGL2RenderingContext.KEEP,
          web.WebGL2RenderingContext.KEEP,
          web.WebGL2RenderingContext.KEEP,
        );
      case .rejectHigherOpaque:
        gl.enable(web.WebGL2RenderingContext.STENCIL_TEST);
        gl.stencilFunc(web.WebGL2RenderingContext.EQUAL, 0, st.readMask);
        gl.stencilMask(0x00);
        gl.stencilOp(
          web.WebGL2RenderingContext.KEEP,
          web.WebGL2RenderingContext.KEEP,
          web.WebGL2RenderingContext.KEEP,
        );
    }
  }

  void _ensureCanvasSize(int physW, int physH) {
    if (_fbWidth == physW && _fbHeight == physH) return;
    _canvas.width = physW;
    _canvas.height = physH;
    _fbWidth = physW;
    _fbHeight = physH;
  }

  (_WebGlMesh, double) _resolveOrBuildMesh({
    required SlugParagraphLayout layout,
    required SlugAtlas atlas,
    required SlugMeshLod lod,
    required ui.Color inkColor,
    required int colorPaletteIndex,
    required ui.Offset contentOffset,
    required double? mirrorAxisX,
    required Object? explicitCacheKey,
    required int maxCachedMeshes,
  }) {
    final key = explicitCacheKey != null
        ? (
            explicitCacheKey,
            lod,
            contentOffset.dx,
            contentOffset.dy,
            mirrorAxisX,
            inkColor.toARGB32(),
            _atlasEpoch,
          )
        : (
            identityHashCode(layout),
            layout.text.length,
            layout.fontSize,
            inkColor.toARGB32(),
            colorPaletteIndex,
            contentOffset.dx,
            contentOffset.dy,
            lod,
            mirrorAxisX,
            _atlasEpoch,
          );
    final cached = _lookupMesh(key, maxCachedMeshes);
    if (cached != null) {
      return (cached, 0.0);
    }
    final buildSw = Stopwatch()..start();
    final built = SlugTimelineSpans.traceSync(
      SlugTimelineSpans.buildMesh,
      () => _buildAndCacheMesh(
        cacheKey: key,
        lod: lod,
        layout: layout,
        atlas: atlas,
        inkColor: inkColor,
        colorPaletteIndex: colorPaletteIndex,
        contentOffset: contentOffset,
        mirrorAxisX: mirrorAxisX,
        maxCachedMeshes: maxCachedMeshes,
      ),
    );
    buildSw.stop();
    return (built, buildSw.elapsedMicroseconds / 1000.0);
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
    required SlugMeshLod lod,
    required SlugParagraphLayout layout,
    required SlugAtlas atlas,
    required ui.Color inkColor,
    required int colorPaletteIndex,
    required ui.Offset contentOffset,
    required double? mirrorAxisX,
    required int maxCachedMeshes,
  }) {
    final built = SlugMeshBuilder.build(
      lod: lod,
      layout: layout,
      atlas: atlas,
      paintTable: _paintTable,
      spriteAtlas: _spriteAtlas,
      inkColor: inkColor,
      colorPaletteIndex: colorPaletteIndex,
      contentOffset: contentOffset,
      mirrorAxisX: mirrorAxisX,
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
      bindAttr(9, 4, 112);
      bindAttr(10, 4, 128);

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
      gl.enableVertexAttribArray(3);
      gl.vertexAttribPointer(
        3,
        4,
        web.WebGL2RenderingContext.FLOAT,
        false,
        stride,
        32,
      );
      gl.enableVertexAttribArray(4);
      gl.vertexAttribPointer(
        4,
        4,
        web.WebGL2RenderingContext.FLOAT,
        false,
        stride,
        48,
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

  void _syncMotionTexture() {
    if (_isContextUnavailable || !_motionTable.isActive) return;
    final gl = _gl;
    final neededHeight = _motionTable.capacityHeight;
    final activeRows = _motionTable.activeHeight;

    gl.activeTexture(web.WebGL2RenderingContext.TEXTURE4);
    gl.bindTexture(web.WebGL2RenderingContext.TEXTURE_2D, _motionTexture);
    if (_motionTexHeight < neededHeight) {
      gl.texImage2D(
        web.WebGL2RenderingContext.TEXTURE_2D,
        0,
        web.WebGL2RenderingContext.RGBA32F,
        _motionTable.width.toJS,
        neededHeight.toJS,
        0.toJS,
        web.WebGL2RenderingContext.RGBA,
        web.WebGL2RenderingContext.FLOAT,
        _motionTable.data.toJS,
      );
      _motionTexHeight = neededHeight;
    } else {
      final slice = Float32List.sublistView(
        _motionTable.data,
        0,
        activeRows * _motionTable.width * 4,
      );
      gl.texSubImage2D(
        web.WebGL2RenderingContext.TEXTURE_2D,
        0,
        0,
        0,
        _motionTable.width.toJS,
        activeRows.toJS,
        web.WebGL2RenderingContext.RGBA.toJS,
        web.WebGL2RenderingContext.FLOAT,
        slice.toJS,
      );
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
    final wasLost = _gl.isContextLost();
    _releaseGpuResources(deleteObjects: !wasLost);
    if (!wasLost) {
      final loseExt = _gl.getExtension('WEBGL_lose_context');
      if (loseExt != null && loseExt.isA<web.WEBGL_lose_context>()) {
        (loseExt as web.WEBGL_lose_context).loseContext();
      }
    }
    _canvas.width = 0;
    _canvas.height = 0;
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
      if (_flatSheetVao != null) gl.deleteVertexArray(_flatSheetVao);
      if (_flatSheetVb != null) gl.deleteBuffer(_flatSheetVb);
      if (_flatSheetIb != null) gl.deleteBuffer(_flatSheetIb);
      if (_gridSheetVao != null) gl.deleteVertexArray(_gridSheetVao);
      if (_gridSheetVb != null) gl.deleteBuffer(_gridSheetVb);
      if (_gridSheetIb != null) gl.deleteBuffer(_gridSheetIb);
      if (_decorVao != null) gl.deleteVertexArray(_decorVao);
      if (_decorVb != null) gl.deleteBuffer(_decorVb);
      if (_decorIb != null) gl.deleteBuffer(_decorIb);
      if (_curveTexture != null) gl.deleteTexture(_curveTexture);
      if (_bandTexture != null) gl.deleteTexture(_bandTexture);
      if (_paintTexture != null) gl.deleteTexture(_paintTexture);
      if (_spriteTexture != null) gl.deleteTexture(_spriteTexture);
      if (_identityMotionTexture != null) {
        gl.deleteTexture(_identityMotionTexture);
      }
      if (_motionTexture != null) gl.deleteTexture(_motionTexture);
      if (_vertUbo != null) gl.deleteBuffer(_vertUbo);
      if (_slugFragUbo != null) gl.deleteBuffer(_slugFragUbo);
      if (_spriteFragUbo != null) gl.deleteBuffer(_spriteFragUbo);
      if (_sheetFragUbo != null) gl.deleteBuffer(_sheetFragUbo);
      if (_decorFragUbo != null) gl.deleteBuffer(_decorFragUbo);
      if (_slugProgram != null) gl.deleteProgram(_slugProgram);
      if (_spriteProgram != null) gl.deleteProgram(_spriteProgram);
      if (_sheetProgram != null) gl.deleteProgram(_sheetProgram);
      if (_decorProgram != null) gl.deleteProgram(_decorProgram);
    }
    _pendingTimerQuery = null;
    _meshCache.clear();
    _flatSheetVao = null;
    _flatSheetVb = null;
    _flatSheetIb = null;
    _gridSheetVao = null;
    _gridSheetVb = null;
    _gridSheetIb = null;
    _decorVao = null;
    _decorVb = null;
    _decorIb = null;
    _curveTexture = null;
    _bandTexture = null;
    _paintTexture = null;
    _spriteTexture = null;
    _identityMotionTexture = null;
    _motionTexture = null;
    _motionTexHeight = 0;
    _vertUbo = null;
    _slugFragUbo = null;
    _spriteFragUbo = null;
    _sheetFragUbo = null;
    _decorFragUbo = null;
    _slugProgram = null;
    _spriteProgram = null;
    _sheetProgram = null;
    _decorProgram = null;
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
