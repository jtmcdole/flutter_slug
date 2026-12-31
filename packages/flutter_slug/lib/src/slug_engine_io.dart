import 'dart:collection';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_gpu/gpu.dart' as gpu;
import 'package:slug_font/slug_font.dart';
import 'package:vector_math/vector_math.dart' as vm;

import 'deformer.dart';
import 'glyph_motion.dart';
import 'slug_mesh_builder.dart';
import 'slug_paint_table.dart';
import 'slug_sprite_atlas.dart';
import 'slug_uniforms.dart';
import 'telemetry.dart';
import 'timeline_spans.dart';
import 'tuning.dart';

/// Platform backend creation entrypoint for native `flutter_gpu` (Impeller).
Future<SlugEngineBackend> createSlugEngineBackend({
  required SlugTuning tuning,
}) => SlugEngineBackend.create(tuning: tuning);

final class _GpuMeshBuffers {
  const _GpuMeshBuffers({
    required this.vectorVerts,
    required this.vectorIndices,
    required this.vectorIndexCount,
    required this.vectorTriangleCount,
    required this.spriteVerts,
    required this.spriteIndices,
    required this.spriteIndexCount,
    required this.spriteTriangleCount,
    required this.glyphCount,
    required this.spriteAtlasHeightSnapshot,
  });

  final gpu.DeviceBuffer? vectorVerts;
  final gpu.DeviceBuffer? vectorIndices;
  final int vectorIndexCount;
  final int vectorTriangleCount;

  final gpu.DeviceBuffer? spriteVerts;
  final gpu.DeviceBuffer? spriteIndices;
  final int spriteIndexCount;
  final int spriteTriangleCount;

  final int glyphCount;
  final int spriteAtlasHeightSnapshot;

  bool get hasVectorGeometry => vectorIndexCount > 0 && vectorVerts != null;
  bool get hasSpriteGeometry => spriteIndexCount > 0 && spriteVerts != null;
  int get totalTriangleCount => vectorTriangleCount + spriteTriangleCount;
}

VertUniformOffsets _reflectVertOffsets(gpu.UniformSlot slot) {
  final size = slot.sizeInBytes ?? VertUniformOffsets.std140.totalSize;
  return VertUniformOffsets(
    totalSize: math.max(size, VertUniformOffsets.std140.totalSize),
    planarTransform: slot.getMemberOffsetInBytes('u_planarTransform') ?? 0,
    viewportAndFb: slot.getMemberOffsetInBytes('u_viewportAndFb') ?? 64,
    deformerHeader: slot.getMemberOffsetInBytes('u_deformerHeader') ?? 80,
    deformerParams: slot.getMemberOffsetInBytes('u_deformerParams') ?? 96,
  );
}

SlugFragUniformOffsets _reflectSlugFragOffsets(gpu.UniformSlot slot) {
  final size = slot.sizeInBytes ?? SlugFragUniformOffsets.std140.totalSize;
  return SlugFragUniformOffsets(
    totalSize: math.max(size, SlugFragUniformOffsets.std140.totalSize),
    renderParams: slot.getMemberOffsetInBytes('u_renderParams') ?? 0,
  );
}

SpriteFragUniformOffsets _reflectSpriteFragOffsets(gpu.UniformSlot slot) {
  final size = slot.sizeInBytes ?? SpriteFragUniformOffsets.std140.totalSize;
  return SpriteFragUniformOffsets(
    totalSize: math.max(size, SpriteFragUniformOffsets.std140.totalSize),
    spriteParams: slot.getMemberOffsetInBytes('u_spriteParams') ?? 0,
  );
}

/// Native `flutter_gpu` (Impeller) GPU rendering backend for [SlugEngine].
///
/// Enforces all hardware invariants:
/// - Bounded `tuning.colorRingSlots` (`StorageMode.devicePrivate`) color ring
///   (never `GpuImageSurface`).
/// - 4096-wide `RGBA32F` curve and `RGBA8` band atlases with incremental
///   `copyBufferToTexture` row-range sub-uploads.
/// - Premultiplied source-over blending (`src = One`, `dst = OneMinusSrcAlpha`).
/// - Safe `defaultColorFormat` fallback from `PixelFormat.unknown`.
final class SlugEngineBackend {
  SlugEngineBackend._({
    required SlugTuning tuning,
    required gpu.ShaderLibrary shaderLibrary,
    required gpu.RenderPipeline slugPipeline,
    required gpu.RenderPipeline spritePipeline,
    required gpu.PixelFormat colorFormat,
    required gpu.Texture curveTexture,
    required gpu.Texture bandTexture,
    required gpu.Texture paintTexture,
    required gpu.Texture spriteTexture,
  }) : _tuning = tuning,
       _shaderLibrary = shaderLibrary,
       _slugPipeline = slugPipeline,
       _spritePipeline = spritePipeline,
       _colorFormat = colorFormat,
       _curveTexture = curveTexture,
       _bandTexture = bandTexture,
       _paintTexture = paintTexture,
       _spriteTexture = spriteTexture,
       _hostBuffer = gpu.gpuContext.createHostBuffer(),
       _slugVertUniformSlot = slugPipeline.vertexShader.getUniformSlot(
         'VertUniforms',
       ),
       _slugFragUniformSlot = slugPipeline.fragmentShader.getUniformSlot(
         'SlugFragUniforms',
       ),
       _spriteVertUniformSlot = spritePipeline.vertexShader.getUniformSlot(
         'VertUniforms',
       ),
       _spriteFragUniformSlot = spritePipeline.fragmentShader.getUniformSlot(
         'SpriteFragUniforms',
       ),
       _curveTexSlot = slugPipeline.fragmentShader.getUniformSlot(
         'u_curveTex',
       ),
       _bandTexSlot = slugPipeline.fragmentShader.getUniformSlot('u_bandTex'),
       _paintTexSlot = slugPipeline.fragmentShader.getUniformSlot(
         'u_paintTex',
       ),
       _spriteTexSlot = spritePipeline.fragmentShader.getUniformSlot(
         'u_spriteAtlas',
       ),
       _vertOffsets = _reflectVertOffsets(
         slugPipeline.vertexShader.getUniformSlot('VertUniforms'),
       ),
       _slugFragOffsets = _reflectSlugFragOffsets(
         slugPipeline.fragmentShader.getUniformSlot('SlugFragUniforms'),
       ),
       _spriteFragOffsets = _reflectSpriteFragOffsets(
         spritePipeline.fragmentShader.getUniformSlot('SpriteFragUniforms'),
       ) {
    _vertScratch = ByteData(_vertOffsets.totalSize);
    _slugFragScratch = ByteData(_slugFragOffsets.totalSize);
    _spriteFragScratch = ByteData(_spriteFragOffsets.totalSize);
    _rebuildSlugBindingSet();
    _rebuildSpriteBindingSet();
  }

  static const String _packageShaderBundlePath =
      'packages/flutter_slug/build/shaderbundles/flutter_slug.shaderbundle';
  static const String _localShaderBundlePath =
      'build/shaderbundles/flutter_slug.shaderbundle';

  static final gpu.SamplerOptions _nearestSampler = gpu.SamplerOptions(
    minFilter: gpu.MinMagFilter.nearest,
    magFilter: gpu.MinMagFilter.nearest,
    mipFilter: gpu.MipFilter.nearest,
    widthAddressMode: gpu.SamplerAddressMode.clampToEdge,
    heightAddressMode: gpu.SamplerAddressMode.clampToEdge,
  );

  static final gpu.SamplerOptions _linearSampler = gpu.SamplerOptions(
    minFilter: gpu.MinMagFilter.linear,
    magFilter: gpu.MinMagFilter.linear,
    mipFilter: gpu.MipFilter.nearest,
    widthAddressMode: gpu.SamplerAddressMode.clampToEdge,
    heightAddressMode: gpu.SamplerAddressMode.clampToEdge,
  );

  static final gpu.ColorBlendEquation _premultipliedSourceOver =
      gpu.ColorBlendEquation(
        colorBlendOperation: gpu.BlendOperation.add,
        sourceColorBlendFactor: gpu.BlendFactor.one,
        destinationColorBlendFactor: gpu.BlendFactor.oneMinusSourceAlpha,
        alphaBlendOperation: gpu.BlendOperation.add,
        sourceAlphaBlendFactor: gpu.BlendFactor.one,
        destinationAlphaBlendFactor: gpu.BlendFactor.oneMinusSourceAlpha,
      );

  /// Creates and initializes the native `flutter_gpu` backend.
  static Future<SlugEngineBackend> create({required SlugTuning tuning}) async {
    final lib = await _loadShaderLibrary();
    final slugVert = lib['SlugTextVertex'];
    final slugFrag = lib['SlugTextFragment'];
    final spriteVert = lib['EmojiSpriteVertex'];
    final spriteFrag = lib['EmojiSpriteFragment'];

    if (slugVert == null ||
        slugFrag == null ||
        spriteVert == null ||
        spriteFrag == null) {
      throw StateError(
        'Missing required shader entrypoints in flutter_slug.shaderbundle.',
      );
    }

    final slugPipeline = gpu.gpuContext.createRenderPipeline(
      slugVert,
      slugFrag,
      vertexLayout: _slugVertexLayout(),
    );
    final spritePipeline = gpu.gpuContext.createRenderPipeline(
      spriteVert,
      spriteFrag,
      vertexLayout: _spriteVertexLayout(),
    );

    final rawColor = gpu.gpuContext.defaultColorFormat;
    final colorFormat = rawColor == gpu.PixelFormat.unknown
        ? gpu.PixelFormat.r8g8b8a8UNormInt
        : rawColor;

    // Allocate tiny valid placeholder textures so BindingSets are always valid.
    final curveTex = _createTextureWithBytes(
      width: 1,
      height: 1,
      format: gpu.PixelFormat.r32g32b32a32Float,
      bytes: Float32List(4).buffer.asByteData(),
    );
    final bandTex = _createTextureWithBytes(
      width: 1,
      height: 1,
      format: gpu.PixelFormat.r8g8b8a8UNormInt,
      bytes: Uint8List(4).buffer.asByteData(),
    );
    final paintTex = _createTextureWithBytes(
      width: kSlugPaintTexWidth,
      height: 1,
      format: gpu.PixelFormat.r32g32b32a32Float,
      bytes: Float32List(kSlugPaintTexWidth * 4).buffer.asByteData(),
    );
    final spriteTex = _createTextureWithBytes(
      width: kSlugSpriteAtlasWidth,
      height: 1,
      format: gpu.PixelFormat.r8g8b8a8UNormInt,
      bytes: Uint8List(kSlugSpriteAtlasWidth * 4).buffer.asByteData(),
    );

    return SlugEngineBackend._(
      tuning: tuning,
      shaderLibrary: lib,
      slugPipeline: slugPipeline,
      spritePipeline: spritePipeline,
      colorFormat: colorFormat,
      curveTexture: curveTex,
      bandTexture: bandTex,
      paintTexture: paintTex,
      spriteTexture: spriteTex,
    );
  }

  static Future<gpu.ShaderLibrary> _loadShaderLibrary() async {
    Object? firstError;
    for (final path in const [
      _packageShaderBundlePath,
      _localShaderBundlePath,
    ]) {
      try {
        final lib = await gpu.ShaderLibrary.fromAsset(path);
        if (lib != null) {
          return lib;
        }
      } on Object catch (e) {
        firstError ??= e;
      }
    }
    throw StateError(
      'Failed to load flutter_slug.shaderbundle from package or local assets: '
      '$firstError',
    );
  }

  static gpu.VertexLayout _slugVertexLayout() {
    return const gpu.VertexLayout(
      buffers: [
        gpu.VertexBuffer(
          strideInBytes: SlugBuiltMesh.vectorBytesPerVertex,
          attributes: [
            gpu.VertexAttribute(
              name: 'a_localPos',
              format: gpu.VertexFormat.float32x2,
              offsetInBytes: 0,
            ),
            gpu.VertexAttribute(
              name: 'a_emCoord',
              format: gpu.VertexFormat.float32x2,
              offsetInBytes: 8,
            ),
            gpu.VertexAttribute(
              name: 'a_dilateDir',
              format: gpu.VertexFormat.float32x2,
              offsetInBytes: 16,
            ),
            gpu.VertexAttribute(
              name: 'a_emBasis',
              format: gpu.VertexFormat.float32x4,
              offsetInBytes: 24,
            ),
            gpu.VertexAttribute(
              name: 'a_bandTransform',
              format: gpu.VertexFormat.float32x4,
              offsetInBytes: 40,
            ),
            gpu.VertexAttribute(
              name: 'a_bandMeta',
              format: gpu.VertexFormat.float32x4,
              offsetInBytes: 56,
            ),
            gpu.VertexAttribute(
              name: 'a_color',
              format: gpu.VertexFormat.float32x4,
              offsetInBytes: 72,
            ),
            gpu.VertexAttribute(
              name: 'a_paintCoord',
              format: gpu.VertexFormat.float32x2,
              offsetInBytes: 88,
            ),
            gpu.VertexAttribute(
              name: 'a_paintMeta',
              format: gpu.VertexFormat.float32x4,
              offsetInBytes: 96,
            ),
          ],
        ),
      ],
    );
  }

  static gpu.VertexLayout _spriteVertexLayout() {
    return const gpu.VertexLayout(
      buffers: [
        gpu.VertexBuffer(
          strideInBytes: SlugBuiltMesh.spriteBytesPerVertex,
          attributes: [
            gpu.VertexAttribute(
              name: 'a_localPos',
              format: gpu.VertexFormat.float32x2,
              offsetInBytes: 0,
            ),
            gpu.VertexAttribute(
              name: 'a_uv',
              format: gpu.VertexFormat.float32x2,
              offsetInBytes: 8,
            ),
            gpu.VertexAttribute(
              name: 'a_tint',
              format: gpu.VertexFormat.float32x4,
              offsetInBytes: 16,
            ),
          ],
        ),
      ],
    );
  }

  static gpu.Texture _createTextureWithBytes({
    required int width,
    required int height,
    required gpu.PixelFormat format,
    required ByteData bytes,
  }) {
    try {
      final tex = gpu.gpuContext.createTexture(
        gpu.StorageMode.devicePrivate,
        width,
        height,
        format: format,
        enableRenderTargetUsage: false,
        enableShaderReadUsage: true,
      );
      final stage = gpu.gpuContext.createDeviceBufferWithCopy(bytes);
      final cmd = gpu.gpuContext.createCommandBuffer();
      cmd.copyBufferToTexture(
        gpu.BufferView(stage, offsetInBytes: 0, lengthInBytes: stage.sizeInBytes),
        gpu.TextureRegion(tex),
      );
      cmd.submit();
      return tex;
    } on Exception {
      return gpu.gpuContext.createTexture(
        gpu.StorageMode.hostVisible,
        width,
        height,
        format: format,
        enableRenderTargetUsage: false,
        enableShaderReadUsage: true,
      )..overwrite(bytes);
    }
  }

  final SlugTuning _tuning;

  // Keep ShaderLibrary alive for the lifetime of compiled pipelines.
  // ignore: unused_field
  final gpu.ShaderLibrary _shaderLibrary;
  final gpu.RenderPipeline _slugPipeline;
  final gpu.RenderPipeline _spritePipeline;
  final gpu.PixelFormat _colorFormat;
  final gpu.HostBuffer _hostBuffer;

  final gpu.UniformSlot _slugVertUniformSlot;
  final gpu.UniformSlot _slugFragUniformSlot;
  final gpu.UniformSlot _spriteVertUniformSlot;
  final gpu.UniformSlot _spriteFragUniformSlot;
  final gpu.UniformSlot _curveTexSlot;
  final gpu.UniformSlot _bandTexSlot;
  final gpu.UniformSlot _paintTexSlot;
  final gpu.UniformSlot _spriteTexSlot;

  final VertUniformOffsets _vertOffsets;
  final SlugFragUniformOffsets _slugFragOffsets;
  final SpriteFragUniformOffsets _spriteFragOffsets;

  late final ByteData _vertScratch;
  late final ByteData _slugFragScratch;
  late final ByteData _spriteFragScratch;

  gpu.Texture _curveTexture;
  gpu.Texture _bandTexture;
  gpu.Texture _paintTexture;
  gpu.Texture _spriteTexture;
  late gpu.BindingSet _slugTextureBindingSet;
  late gpu.BindingSet _spriteTextureBindingSet;

  SlugAtlas? _uploadedAtlas;
  int _curveTexHeight = 0;
  int _bandTexHeight = 0;
  int _atlasEpoch = 0;

  SlugAtlasAccumulator? _internalAccumulator;
  final SlugPaintTable _paintTable = SlugPaintTable();
  final SlugSpriteAtlas _spriteAtlas = SlugSpriteAtlas();
  final Map<(SlugGlyphKey, int), SlugColorGlyph?> _colorGlyphCache = {};

  final LinkedHashMap<Object, _GpuMeshBuffers> _meshCache =
      LinkedHashMap<Object, _GpuMeshBuffers>();

  List<gpu.Texture> _colorRing = const [];
  int _colorRingCursor = 0;
  int _fbWidth = 0;
  int _fbHeight = 0;

  int _frameIndex = 0;
  int _fullAtlasUploadCount = 0;
  int _deltaAtlasUploadCount = 0;
  double _lastObservedGpuMs = 0.0;
  final Stopwatch _clock = Stopwatch()..start();
  bool _disposed = false;

  /// Active GPU backend identifier.
  SlugGpuBackend get backend => .flutterGpuImpeller;

  /// Whether this backend has been disposed.
  bool get isDisposed => _disposed;

  /// Most recently uploaded [SlugAtlas].
  SlugAtlas? get currentAtlas => _uploadedAtlas;

  /// Number of color render targets allocated in the bounded ring.
  int get colorRingTextureCount => _colorRing.length;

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

  void _rebuildSlugBindingSet() {
    _slugTextureBindingSet = gpu.gpuContext.createBindingSet(
      textures: {
        _curveTexSlot: gpu.TextureBinding(
          _curveTexture,
          sampler: _nearestSampler,
        ),
        _bandTexSlot: gpu.TextureBinding(
          _bandTexture,
          sampler: _nearestSampler,
        ),
        _paintTexSlot: gpu.TextureBinding(
          _paintTexture,
          sampler: _nearestSampler,
        ),
      },
    );
  }

  void _rebuildSpriteBindingSet() {
    _spriteTextureBindingSet = gpu.gpuContext.createBindingSet(
      textures: {
        _spriteTexSlot: gpu.TextureBinding(
          _spriteTexture,
          sampler: _linearSampler,
        ),
      },
    );
  }

  /// Uploads a complete [SlugAtlas] to GPU VRAM.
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
    SlugTimelineSpans.traceSync(SlugTimelineSpans.uploadAtlas, () {
      final curveBytes = atlas.curveData.buffer.asByteData(
        atlas.curveData.offsetInBytes,
        atlas.curveData.lengthInBytes,
      );
      final bandBytes = atlas.bandData.buffer.asByteData(
        atlas.bandData.offsetInBytes,
        atlas.bandData.lengthInBytes,
      );

      _curveTexture = _createTextureWithBytes(
        width: atlas.curveTexWidth,
        height: atlas.curveTexHeight,
        format: gpu.PixelFormat.r32g32b32a32Float,
        bytes: curveBytes,
      );
      _bandTexture = _createTextureWithBytes(
        width: atlas.bandTexWidth,
        height: atlas.bandTexHeight,
        format: gpu.PixelFormat.r8g8b8a8UNormInt,
        bytes: bandBytes,
      );

      _uploadedAtlas = atlas;
      _curveTexHeight = atlas.curveTexHeight;
      _bandTexHeight = atlas.bandTexHeight;
      _atlasEpoch++;
      _fullAtlasUploadCount++;
      _meshCache.clear();
      _rebuildSlugBindingSet();
    });
  }

  /// Uploads only dirty rows from [atlas] described by [delta].
  void uploadAtlasDelta(SlugAtlas atlas, SlugAtlasDelta delta) {
    _checkNotDisposed();
    if (_uploadedAtlas == null) {
      _uploadFullAtlasInternal(atlas, resetAccumulator: false);
      return;
    }
    _uploadedAtlas = atlas;
    if (delta.isEmpty &&
        !delta.curveTextureResized &&
        !delta.bandTextureResized) {
      return;
    }

    SlugTimelineSpans.traceSync(SlugTimelineSpans.uploadAtlas, () {
      final needCurveRealloc =
          delta.curveTextureResized || atlas.curveTexHeight != _curveTexHeight;
      final needBandRealloc =
          delta.bandTextureResized || atlas.bandTexHeight != _bandTexHeight;

      var reallocatedAny = false;
      var partialUploadedAny = false;
      gpu.CommandBuffer? batchCmd;

      gpu.CommandBuffer ensureCmd() =>
          batchCmd ??= gpu.gpuContext.createCommandBuffer();

      // 1. Curve texture (`RGBA32F`, width 4096)
      if (needCurveRealloc) {
        final fullBytes = atlas.curveData.buffer.asByteData(
          atlas.curveData.offsetInBytes,
          atlas.curveData.lengthInBytes,
        );
        _curveTexture = _createTextureWithBytes(
          width: atlas.curveTexWidth,
          height: atlas.curveTexHeight,
          format: gpu.PixelFormat.r32g32b32a32Float,
          bytes: fullBytes,
        );
        _curveTexHeight = atlas.curveTexHeight;
        reallocatedAny = true;
      } else if (delta.dirtyCurveRowCount > 0) {
        final rowBytes = atlas.curveTexWidth * 16;
        final sliceOffset =
            atlas.curveData.offsetInBytes + delta.startCurveRow * rowBytes;
        final sliceLen = delta.dirtyCurveRowCount * rowBytes;
        final sliceBytes = atlas.curveData.buffer.asByteData(
          sliceOffset,
          sliceLen,
        );
        if (_curveTexture.storageMode == gpu.StorageMode.devicePrivate) {
          final stage = gpu.gpuContext.createDeviceBufferWithCopy(sliceBytes);
          ensureCmd().copyBufferToTexture(
            gpu.BufferView(
              stage,
              offsetInBytes: 0,
              lengthInBytes: stage.sizeInBytes,
            ),
            gpu.TextureRegion(
              _curveTexture,
              x: 0,
              y: delta.startCurveRow,
              width: atlas.curveTexWidth,
              height: delta.dirtyCurveRowCount,
            ),
          );
        } else {
          _curveTexture.overwrite(
            atlas.curveData.buffer.asByteData(
              atlas.curveData.offsetInBytes,
              atlas.curveData.lengthInBytes,
            ),
          );
        }
        partialUploadedAny = true;
      }

      // 2. Band texture (`RGBA8`, width 4096)
      if (needBandRealloc) {
        final fullBytes = atlas.bandData.buffer.asByteData(
          atlas.bandData.offsetInBytes,
          atlas.bandData.lengthInBytes,
        );
        _bandTexture = _createTextureWithBytes(
          width: atlas.bandTexWidth,
          height: atlas.bandTexHeight,
          format: gpu.PixelFormat.r8g8b8a8UNormInt,
          bytes: fullBytes,
        );
        _bandTexHeight = atlas.bandTexHeight;
        reallocatedAny = true;
      } else if (delta.dirtyBandRowCount > 0) {
        final rowBytes = atlas.bandTexWidth * 4;
        final sliceOffset =
            atlas.bandData.offsetInBytes + delta.startBandRow * rowBytes;
        final sliceLen = delta.dirtyBandRowCount * rowBytes;
        final sliceBytes = atlas.bandData.buffer.asByteData(
          sliceOffset,
          sliceLen,
        );
        if (_bandTexture.storageMode == gpu.StorageMode.devicePrivate) {
          final stage = gpu.gpuContext.createDeviceBufferWithCopy(sliceBytes);
          ensureCmd().copyBufferToTexture(
            gpu.BufferView(
              stage,
              offsetInBytes: 0,
              lengthInBytes: stage.sizeInBytes,
            ),
            gpu.TextureRegion(
              _bandTexture,
              x: 0,
              y: delta.startBandRow,
              width: atlas.bandTexWidth,
              height: delta.dirtyBandRowCount,
            ),
          );
        } else {
          _bandTexture.overwrite(
            atlas.bandData.buffer.asByteData(
              atlas.bandData.offsetInBytes,
              atlas.bandData.lengthInBytes,
            ),
          );
        }
        partialUploadedAny = true;
      }

      batchCmd?.submit();
      if (reallocatedAny) {
        _fullAtlasUploadCount++;
        _rebuildSlugBindingSet();
      }
      if (partialUploadedAny || !reallocatedAny) {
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

    // If the caller explicitly manages an external atlas via uploadAtlas(),
    // leave atlas ownership untouched instead of clobbering it with a new
    // accumulator.
    if (_uploadedAtlas != null && _internalAccumulator == null) {
      return SlugAtlasDelta.empty;
    }

    final acc = _internalAccumulator ??= SlugAtlasAccumulator(
      bandCount: _tuning.bandCount,
    );

    // Group unbaked glyphs by font face so multi-face fallback chains bake in
    // one incremental accumulator pass.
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

  /// Renders a Slug frame into the next color-ring slot.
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
    if (logicalSize.width <= 0.0 ||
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
      _ensureRenderTargets(physW, physH, tuning.colorRingSlots);

      var meshBuildMs = 0.0;
      _GpuMeshBuffers? gpuMesh;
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
          gpuMesh = cached;
        } else {
          final buildSw = Stopwatch()..start();
          gpuMesh = SlugTimelineSpans.traceSync(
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

      // Sync any newly added COLRv1 gradient descriptors or emoji sprites
      // BEFORE opening the render pass.
      _syncAuxTextures();

      _hostBuffer.reset();

      final colorTexture = _colorRing[_colorRingCursor];
      _colorRingCursor = (_colorRingCursor + 1) % _colorRing.length;

      final cmd = gpu.gpuContext.createCommandBuffer();
      final bgA = backgroundColor.a;
      final renderTarget = gpu.RenderTarget.singleColor(
        gpu.ColorAttachment(
          texture: colorTexture,
          loadAction: gpu.LoadAction.clear,
          storeAction: gpu.StoreAction.store,
          clearValue: vm.Vector4(
            backgroundColor.r * bgA,
            backgroundColor.g * bgA,
            backgroundColor.b * bgA,
            bgA,
          ),
        ),
      );

      var drawCallCount = 0;

      SlugTimelineSpans.traceSync(SlugTimelineSpans.encodePass, () {
        final pass = cmd.createRenderPass(renderTarget);
        pass.setViewport(gpu.Viewport(x: 0, y: 0, width: physW, height: physH));
        pass.setCullMode(gpu.CullMode.none);
        pass.setPrimitiveType(gpu.PrimitiveType.triangle);

        if (gpuMesh != null &&
            (gpuMesh.hasVectorGeometry || gpuMesh.hasSpriteGeometry)) {
          SlugUniformPacking.packVertUniforms(
            data: _vertScratch,
            offsets: _vertOffsets,
            logicalSize: logicalSize,
            physWidth: physW,
            physHeight: physH,
            deformer: deformer,
          );
          final vertUniformView = _hostBuffer.emplace(_vertScratch);

          if (gpuMesh.hasVectorGeometry) {
            SlugUniformPacking.packSlugFragUniforms(
              data: _slugFragScratch,
              offsets: _slugFragOffsets,
              deformer: deformer,
              tuning: tuning,
            );
            final fragUniformView = _hostBuffer.emplace(_slugFragScratch);

            pass.clearBindings();
            pass.bindPipeline(_slugPipeline);
            pass.setColorBlendEnable(true);
            pass.setColorBlendEquation(_premultipliedSourceOver);
            pass.bindSet(_slugTextureBindingSet);
            pass.bindVertexBuffer(
              gpu.BufferView(
                gpuMesh.vectorVerts!,
                offsetInBytes: 0,
                lengthInBytes: gpuMesh.vectorVerts!.sizeInBytes,
              ),
            );
            pass.bindIndexBuffer(
              gpu.BufferView(
                gpuMesh.vectorIndices!,
                offsetInBytes: 0,
                lengthInBytes: gpuMesh.vectorIndices!.sizeInBytes,
              ),
              gpu.IndexType.int32,
            );
            pass.bindUniform(_slugVertUniformSlot, vertUniformView);
            pass.bindUniform(_slugFragUniformSlot, fragUniformView);
            pass.drawIndexed(gpuMesh.vectorIndexCount);
            drawCallCount++;
          }

          if (gpuMesh.hasSpriteGeometry) {
            SlugUniformPacking.packSpriteFragUniforms(
              data: _spriteFragScratch,
              offsets: _spriteFragOffsets,
              deformer: deformer,
            );
            final spriteUniformView = _hostBuffer.emplace(_spriteFragScratch);

            pass.clearBindings();
            pass.bindPipeline(_spritePipeline);
            pass.setColorBlendEnable(true);
            pass.setColorBlendEquation(_premultipliedSourceOver);
            pass.bindSet(_spriteTextureBindingSet);
            pass.bindVertexBuffer(
              gpu.BufferView(
                gpuMesh.spriteVerts!,
                offsetInBytes: 0,
                lengthInBytes: gpuMesh.spriteVerts!.sizeInBytes,
              ),
            );
            pass.bindIndexBuffer(
              gpu.BufferView(
                gpuMesh.spriteIndices!,
                offsetInBytes: 0,
                lengthInBytes: gpuMesh.spriteIndices!.sizeInBytes,
              ),
              gpu.IndexType.int32,
            );
            pass.bindUniform(_spriteVertUniformSlot, vertUniformView);
            pass.bindUniform(_spriteFragUniformSlot, spriteUniformView);
            pass.drawIndexed(gpuMesh.spriteIndexCount);
            drawCallCount++;
          }
        }
      });

      final capturing = telemetry != null && telemetry.isCapturing;
      SlugTimelineSpans.traceSync(SlugTimelineSpans.submit, () {
        if (capturing) {
          final gpuSw = Stopwatch()..start();
          cmd.submit(
            completionCallback: (bool success) {
              gpuSw.stop();
              if (success && !_disposed) {
                _lastObservedGpuMs = gpuSw.elapsedMicroseconds / 1000.0;
              }
            },
          );
        } else {
          cmd.submit();
        }
      });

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
            glyphCount: gpuMesh?.glyphCount ?? 0,
            triangleCount: gpuMesh?.totalTriangleCount ?? 0,
            drawCallCount: drawCallCount,
            framebufferWidth: physW,
            framebufferHeight: physH,
            renderPath: .liveVector,
            backend: .flutterGpuImpeller,
          ),
        );
      }

      return colorTexture.asImage();
    });
  }

  _GpuMeshBuffers? _lookupMesh(Object key, int maxCachedMeshes) {
    final existing = _meshCache.remove(key);
    if (existing == null) return null;
    // Invalidate sprite-bearing mesh if the dynamic sprite atlas grew in height.
    if (existing.hasSpriteGeometry &&
        existing.spriteAtlasHeightSnapshot != _spriteAtlas.height) {
      return null;
    }
    _meshCache[key] = existing;
    while (_meshCache.length > maxCachedMeshes) {
      _meshCache.remove(_meshCache.keys.first);
    }
    return existing;
  }

  _GpuMeshBuffers _buildAndCacheMesh({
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

    final gpuMesh = _GpuMeshBuffers(
      vectorVerts: built.hasVectorGeometry
          ? gpu.gpuContext.createDeviceBufferWithCopy(
              built.vectorVertices.buffer.asByteData(
                built.vectorVertices.offsetInBytes,
                built.vectorVertices.lengthInBytes,
              ),
            )
          : null,
      vectorIndices: built.hasVectorGeometry
          ? gpu.gpuContext.createDeviceBufferWithCopy(
              built.vectorIndices.buffer.asByteData(
                built.vectorIndices.offsetInBytes,
                built.vectorIndices.lengthInBytes,
              ),
            )
          : null,
      vectorIndexCount: built.vectorIndices.length,
      vectorTriangleCount: built.vectorTriangleCount,
      spriteVerts: built.hasSpriteGeometry
          ? gpu.gpuContext.createDeviceBufferWithCopy(
              built.spriteVertices.buffer.asByteData(
                built.spriteVertices.offsetInBytes,
                built.spriteVertices.lengthInBytes,
              ),
            )
          : null,
      spriteIndices: built.hasSpriteGeometry
          ? gpu.gpuContext.createDeviceBufferWithCopy(
              built.spriteIndices.buffer.asByteData(
                built.spriteIndices.offsetInBytes,
                built.spriteIndices.lengthInBytes,
              ),
            )
          : null,
      spriteIndexCount: built.spriteIndices.length,
      spriteTriangleCount: built.spriteTriangleCount,
      glyphCount: built.glyphCount,
      spriteAtlasHeightSnapshot: built.spriteAtlasHeightSnapshot,
    );

    while (_meshCache.length >= maxCachedMeshes) {
      _meshCache.remove(_meshCache.keys.first);
    }
    _meshCache[cacheKey] = gpuMesh;
    return gpuMesh;
  }

  void _syncAuxTextures() {
    if (_paintTable.hasPendingUpload) {
      final data = _paintTable.data;
      if (_paintTable.resized || _paintTexture.height != _paintTable.height) {
        _paintTexture = _createTextureWithBytes(
          width: _paintTable.width,
          height: _paintTable.height,
          format: gpu.PixelFormat.r32g32b32a32Float,
          bytes: data.buffer.asByteData(data.offsetInBytes, data.lengthInBytes),
        );
        _rebuildSlugBindingSet();
      } else {
        final startRow = _paintTable.dirtyStartRow;
        final rowCount = _paintTable.dirtyEndRow - startRow;
        if (rowCount > 0) {
          final rowBytes = _paintTable.width * 16;
          final slice = data.buffer.asByteData(
            data.offsetInBytes + startRow * rowBytes,
            rowCount * rowBytes,
          );
          if (_paintTexture.storageMode == gpu.StorageMode.devicePrivate) {
            final stage = gpu.gpuContext.createDeviceBufferWithCopy(slice);
            final cmd = gpu.gpuContext.createCommandBuffer();
            cmd.copyBufferToTexture(
              gpu.BufferView(
                stage,
                offsetInBytes: 0,
                lengthInBytes: stage.sizeInBytes,
              ),
              gpu.TextureRegion(
                _paintTexture,
                x: 0,
                y: startRow,
                width: _paintTable.width,
                height: rowCount,
              ),
            );
            cmd.submit();
          } else {
            _paintTexture.overwrite(
              data.buffer.asByteData(data.offsetInBytes, data.lengthInBytes),
            );
          }
        }
      }
      _paintTable.markUploaded();
    }

    if (_spriteAtlas.hasPendingUpload) {
      final pixels = _spriteAtlas.pixels;
      if (_spriteAtlas.resized ||
          _spriteTexture.height != _spriteAtlas.height) {
        _spriteTexture = _createTextureWithBytes(
          width: _spriteAtlas.width,
          height: _spriteAtlas.height,
          format: gpu.PixelFormat.r8g8b8a8UNormInt,
          bytes: pixels.buffer.asByteData(
            pixels.offsetInBytes,
            pixels.lengthInBytes,
          ),
        );
        _rebuildSpriteBindingSet();
      } else {
        final startRow = _spriteAtlas.dirtyStartRow;
        final rowCount = _spriteAtlas.dirtyEndRow - startRow;
        if (rowCount > 0) {
          final rowBytes = _spriteAtlas.width * 4;
          final slice = pixels.buffer.asByteData(
            pixels.offsetInBytes + startRow * rowBytes,
            rowCount * rowBytes,
          );
          if (_spriteTexture.storageMode == gpu.StorageMode.devicePrivate) {
            final stage = gpu.gpuContext.createDeviceBufferWithCopy(slice);
            final cmd = gpu.gpuContext.createCommandBuffer();
            cmd.copyBufferToTexture(
              gpu.BufferView(
                stage,
                offsetInBytes: 0,
                lengthInBytes: stage.sizeInBytes,
              ),
              gpu.TextureRegion(
                _spriteTexture,
                x: 0,
                y: startRow,
                width: _spriteAtlas.width,
                height: rowCount,
              ),
            );
            cmd.submit();
          } else {
            _spriteTexture.overwrite(
              pixels.buffer.asByteData(
                pixels.offsetInBytes,
                pixels.lengthInBytes,
              ),
            );
          }
        }
      }
      _spriteAtlas.markUploaded();
    }
  }

  void _ensureRenderTargets(int physW, int physH, int ringSlots) {
    if (_colorRing.length == ringSlots &&
        _fbWidth == physW &&
        _fbHeight == physH) {
      return;
    }

    // Bounded round-robin color ring keeps VRAM fixed and avoids Flutter 3.50
    // GpuImageSurface unbounded pool growth (flutter/flutter#197643).
    _colorRing = List<gpu.Texture>.generate(
      ringSlots,
      (_) => gpu.gpuContext.createTexture(
        gpu.StorageMode.devicePrivate,
        physW,
        physH,
        format: _colorFormat,
        enableRenderTargetUsage: true,
        enableShaderReadUsage: true,
      ),
      growable: false,
    );
    _colorRingCursor = 0;
    _fbWidth = physW;
    _fbHeight = physH;
  }

  /// Releases cached GPU buffers and render targets.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _meshCache.clear();
    _colorGlyphCache.clear();
    _colorRing = const [];
    _uploadedAtlas = null;
    _internalAccumulator = null;
  }

  void _checkNotDisposed() {
    if (_disposed) {
      throw StateError('SlugEngine has already been disposed.');
    }
  }
}
