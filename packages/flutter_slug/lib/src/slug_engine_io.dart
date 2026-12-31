import 'dart:collection';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_gpu/gpu.dart' as gpu;
import 'package:slug_font/slug_font.dart';
import 'package:vector_math/vector_math.dart' as vm;

import 'deformer.dart';
import 'glyph_motion.dart';
import 'slug_layer.dart';
import 'slug_mesh_builder.dart';
import 'slug_paint_table.dart';
import 'slug_render_plan.dart';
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
    deformerExtra: slot.getMemberOffsetInBytes('u_deformerExtra') ?? 112,
    sheetRect: slot.getMemberOffsetInBytes('u_sheetRect') ?? 128,
  );
}

SlugFragUniformOffsets _reflectSlugFragOffsets(gpu.UniformSlot slot) {
  final size = slot.sizeInBytes ?? SlugFragUniformOffsets.std140.totalSize;
  return SlugFragUniformOffsets(
    totalSize: math.max(size, SlugFragUniformOffsets.std140.totalSize),
    renderParams: slot.getMemberOffsetInBytes('u_renderParams') ?? 0,
    curlGeom: slot.getMemberOffsetInBytes('u_curlGeom') ?? 16,
    curlParams: slot.getMemberOffsetInBytes('u_curlParams') ?? 32,
  );
}

SpriteFragUniformOffsets _reflectSpriteFragOffsets(gpu.UniformSlot slot) {
  final size = slot.sizeInBytes ?? SpriteFragUniformOffsets.std140.totalSize;
  return SpriteFragUniformOffsets(
    totalSize: math.max(size, SpriteFragUniformOffsets.std140.totalSize),
    spriteParams: slot.getMemberOffsetInBytes('u_spriteParams') ?? 0,
    curlGeom: slot.getMemberOffsetInBytes('u_curlGeom') ?? 16,
    curlParams: slot.getMemberOffsetInBytes('u_curlParams') ?? 32,
  );
}

SheetFragUniformOffsets _reflectSheetFragOffsets(gpu.UniformSlot slot) {
  final size = slot.sizeInBytes ?? SheetFragUniformOffsets.std140.totalSize;
  return SheetFragUniformOffsets(
    totalSize: math.max(size, SheetFragUniformOffsets.std140.totalSize),
    sheetColor: slot.getMemberOffsetInBytes('u_sheetColor') ?? 0,
    borderColor: slot.getMemberOffsetInBytes('u_borderColor') ?? 16,
    sheetRect: slot.getMemberOffsetInBytes('u_sheetRect') ?? 32,
    sheetStyle: slot.getMemberOffsetInBytes('u_sheetStyle') ?? 48,
    curlGeom: slot.getMemberOffsetInBytes('u_curlGeom') ?? 64,
    curlParams: slot.getMemberOffsetInBytes('u_curlParams') ?? 80,
  );
}

/// Native `flutter_gpu` (Impeller) GPU rendering backend for [SlugEngine].
///
/// Enforces all hardware invariants:
/// - Bounded `tuning.colorRingSlots` (`StorageMode.devicePrivate`) color ring
///   (never `GpuImageSurface`) paired with a single transient depth-stencil
///   attachment tracking framebuffer resizes without leaking textures.
/// - Front-to-back disjoint-bit hardware stencil culling for opaque sheets so
///   occluded background pixels never run `slug_text.frag`'s 16-band loops.
/// - 4096-wide `RGBA32F` curve and `RGBA8` band atlases with incremental
///   `copyBufferToTexture` row-range sub-uploads.
/// - Premultiplied source-over blending (`src = One`, `dst = OneMinusSrcAlpha`).
/// - Safe `defaultColorFormat` and `defaultDepthStencilFormat` fallbacks.
final class SlugEngineBackend {
  SlugEngineBackend._({
    required SlugTuning tuning,
    required gpu.ShaderLibrary shaderLibrary,
    required gpu.RenderPipeline slugPipeline,
    required gpu.RenderPipeline spritePipeline,
    required gpu.RenderPipeline sheetPipeline,
    required gpu.DeviceBuffer flatSheetVerts,
    required gpu.DeviceBuffer flatSheetIndices,
    required int flatSheetIndexCount,
    required gpu.DeviceBuffer gridSheetVerts,
    required gpu.DeviceBuffer gridSheetIndices,
    required int gridSheetIndexCount,
    required gpu.PixelFormat colorFormat,
    required gpu.PixelFormat depthStencilFormat,
    required gpu.Texture curveTexture,
    required gpu.Texture bandTexture,
    required gpu.Texture paintTexture,
    required gpu.Texture spriteTexture,
  }) : _tuning = tuning,
       _shaderLibrary = shaderLibrary,
       _slugPipeline = slugPipeline,
       _spritePipeline = spritePipeline,
       _sheetPipeline = sheetPipeline,
       _flatSheetVerts = flatSheetVerts,
       _flatSheetIndices = flatSheetIndices,
       _flatSheetIndexCount = flatSheetIndexCount,
       _gridSheetVerts = gridSheetVerts,
       _gridSheetIndices = gridSheetIndices,
       _gridSheetIndexCount = gridSheetIndexCount,
       _colorFormat = colorFormat,
       _depthStencilFormat = depthStencilFormat,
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
       _sheetVertUniformSlot = sheetPipeline.vertexShader.getUniformSlot(
         'VertUniforms',
       ),
       _sheetFragUniformSlot = sheetPipeline.fragmentShader.getUniformSlot(
         'SheetFragUniforms',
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
       ),
       _sheetFragOffsets = _reflectSheetFragOffsets(
         sheetPipeline.fragmentShader.getUniformSlot('SheetFragUniforms'),
       ) {
    _vertScratch = ByteData(_vertOffsets.totalSize);
    _slugFragScratch = ByteData(_slugFragOffsets.totalSize);
    _spriteFragScratch = ByteData(_spriteFragOffsets.totalSize);
    _sheetFragScratch = ByteData(_sheetFragOffsets.totalSize);
    _rebuildSlugBindingSet();
    _rebuildSpriteBindingSet();
  }

  static const String _packageShaderBundlePath =
      'packages/flutter_slug/build/shaderbundles/flutter_slug.shaderbundle';
  static const String _localShaderBundlePath =
      'build/shaderbundles/flutter_slug.shaderbundle';

  static const int _sheetGridSubdivisions = 64;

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

  static final gpu.StencilConfig _disabledStencilConfig = gpu.StencilConfig(
    compareFunction: gpu.CompareFunction.always,
    readMask: 0x00,
    writeMask: 0x00,
    depthStencilPassOperation: gpu.StencilOperation.keep,
  );

  /// Creates and initializes the native `flutter_gpu` backend.
  static Future<SlugEngineBackend> create({required SlugTuning tuning}) async {
    final lib = await _loadShaderLibrary();
    final slugVert = lib['SlugTextVertex'];
    final slugFrag = lib['SlugTextFragment'];
    final spriteVert = lib['EmojiSpriteVertex'];
    final spriteFrag = lib['EmojiSpriteFragment'];
    final sheetVert = lib['SheetSurfaceVertex'];
    final sheetFrag = lib['SheetSurfaceFragment'];

    if (slugVert == null ||
        slugFrag == null ||
        spriteVert == null ||
        spriteFrag == null ||
        sheetVert == null ||
        sheetFrag == null) {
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
    final sheetPipeline = gpu.gpuContext.createRenderPipeline(
      sheetVert,
      sheetFrag,
      vertexLayout: _sheetVertexLayout(),
    );

    final (flatVertsData, flatIdxData) = SlugMeshBuilder.buildSheetGrid(1, 1);
    final flatSheetVerts = gpu.gpuContext.createDeviceBufferWithCopy(
      flatVertsData.buffer.asByteData(),
    );
    final flatSheetIndices = gpu.gpuContext.createDeviceBufferWithCopy(
      flatIdxData.buffer.asByteData(),
    );

    final (gridVertsData, gridIdxData) = SlugMeshBuilder.buildSheetGrid(
      _sheetGridSubdivisions,
      _sheetGridSubdivisions,
    );
    final gridSheetVerts = gpu.gpuContext.createDeviceBufferWithCopy(
      gridVertsData.buffer.asByteData(),
    );
    final gridSheetIndices = gpu.gpuContext.createDeviceBufferWithCopy(
      gridIdxData.buffer.asByteData(),
    );

    final rawColor = gpu.gpuContext.defaultColorFormat;
    final colorFormat = rawColor == gpu.PixelFormat.unknown
        ? gpu.PixelFormat.r8g8b8a8UNormInt
        : rawColor;

    final rawDepthStencil = gpu.gpuContext.defaultDepthStencilFormat;
    final depthStencilFormat = rawDepthStencil != gpu.PixelFormat.unknown
        ? rawDepthStencil
        : (gpu.gpuContext.defaultStencilFormat != gpu.PixelFormat.unknown
              ? gpu.gpuContext.defaultStencilFormat
              : gpu.PixelFormat.d32FloatS8UInt);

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
      sheetPipeline: sheetPipeline,
      flatSheetVerts: flatSheetVerts,
      flatSheetIndices: flatSheetIndices,
      flatSheetIndexCount: flatIdxData.length,
      gridSheetVerts: gridSheetVerts,
      gridSheetIndices: gridSheetIndices,
      gridSheetIndexCount: gridIdxData.length,
      colorFormat: colorFormat,
      depthStencilFormat: depthStencilFormat,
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

  static gpu.VertexLayout _sheetVertexLayout() {
    return const gpu.VertexLayout(
      buffers: [
        gpu.VertexBuffer(
          strideInBytes: 8,
          attributes: [
            gpu.VertexAttribute(
              name: 'a_uv',
              format: gpu.VertexFormat.float32x2,
              offsetInBytes: 0,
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
  final gpu.RenderPipeline _sheetPipeline;

  final gpu.DeviceBuffer _flatSheetVerts;
  final gpu.DeviceBuffer _flatSheetIndices;
  final int _flatSheetIndexCount;

  final gpu.DeviceBuffer _gridSheetVerts;
  final gpu.DeviceBuffer _gridSheetIndices;
  final int _gridSheetIndexCount;

  final gpu.PixelFormat _colorFormat;
  final gpu.PixelFormat _depthStencilFormat;
  final gpu.HostBuffer _hostBuffer;

  final gpu.UniformSlot _slugVertUniformSlot;
  final gpu.UniformSlot _slugFragUniformSlot;
  final gpu.UniformSlot _spriteVertUniformSlot;
  final gpu.UniformSlot _spriteFragUniformSlot;
  final gpu.UniformSlot _sheetVertUniformSlot;
  final gpu.UniformSlot _sheetFragUniformSlot;
  final gpu.UniformSlot _curveTexSlot;
  final gpu.UniformSlot _bandTexSlot;
  final gpu.UniformSlot _paintTexSlot;
  final gpu.UniformSlot _spriteTexSlot;

  final VertUniformOffsets _vertOffsets;
  final SlugFragUniformOffsets _slugFragOffsets;
  final SpriteFragUniformOffsets _spriteFragOffsets;
  final SheetFragUniformOffsets _sheetFragOffsets;

  late final ByteData _vertScratch;
  late final ByteData _slugFragScratch;
  late final ByteData _spriteFragScratch;
  late final ByteData _sheetFragScratch;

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
  gpu.Texture? _depthStencilTexture;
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

  /// Number of depth-stencil textures currently retained (`0` or `1`).
  int get stencilTextureCount => _depthStencilTexture != null ? 1 : 0;

  /// Physical width of the active depth-stencil texture (`0` if unallocated).
  int get stencilTextureWidth => _depthStencilTexture?.width ?? 0;

  /// Physical height of the active depth-stencil texture (`0` if unallocated).
  int get stencilTextureHeight => _depthStencilTexture?.height ?? 0;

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

  /// Renders a single Slug layer into the next color-ring slot.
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
      ),
    ],
    backgroundColor: backgroundColor,
    tuning: tuning,
    telemetry: telemetry,
  );

  /// Renders an ordered back-to-front stack of [SlugLayer]s in a single
  /// front-to-back hardware-stenciled GPU render pass.
  ui.Image? renderLayers({
    required ui.Size logicalSize,
    required double devicePixelRatio,
    required List<SlugLayer> layers,
    ui.Color backgroundColor = const ui.Color(0x00000000),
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

      final plan = SlugRenderPlan.build(
        layers: layers,
        logicalSize: logicalSize,
      );

      // Build/resolve all glyph meshes BEFORE opening the render pass so any
      // newly discovered COLRv1 gradients or emoji sprites upload cleanly first.
      var meshBuildMs = 0.0;
      final subPassMeshes = List<_GpuMeshBuffers?>.filled(
        plan.subPasses.length,
        null,
      );
      final atlas = _uploadedAtlas;
      if (atlas != null) {
        for (var i = 0; i < plan.subPasses.length; i++) {
          final sp = plan.subPasses[i];
          final layout = sp.inkLayout;
          if (layout == null || layout.glyphs.isEmpty) continue;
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
        }
      }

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
        depthStencilAttachment: gpu.DepthStencilAttachment(
          texture: _depthStencilTexture!,
          depthLoadAction: gpu.LoadAction.clear,
          depthStoreAction: gpu.StoreAction.dontCare,
          depthClearValue: 1.0,
          stencilLoadAction: gpu.LoadAction.clear,
          stencilStoreAction: gpu.StoreAction.dontCare,
          stencilClearValue: 0,
        ),
      );

      var drawCallCount = 0;
      var totalGlyphCount = 0;
      var totalTriangleCount = 0;

      SlugTimelineSpans.traceSync(SlugTimelineSpans.encodePass, () {
        final pass = cmd.createRenderPass(renderTarget);
        pass.setViewport(gpu.Viewport(x: 0, y: 0, width: physW, height: physH));
        pass.setDepthWriteEnable(false);
        pass.setDepthCompareOperation(gpu.CompareFunction.always);
        pass.setCullMode(gpu.CullMode.none);
        pass.setPrimitiveType(gpu.PrimitiveType.triangle);

        for (var i = 0; i < plan.subPasses.length; i++) {
          final sp = plan.subPasses[i];
          final gpuMesh = subPassMeshes[i];
          final hasSheet = sp.sheetColor != null && sp.sheetColor!.a > 0.001;
          final hasMesh =
              gpuMesh != null &&
              (gpuMesh.hasVectorGeometry || gpuMesh.hasSpriteGeometry);
          if (!hasSheet && !hasMesh) continue;

          SlugUniformPacking.packVertUniforms(
            data: _vertScratch,
            offsets: _vertOffsets,
            logicalSize: logicalSize,
            physWidth: physW,
            physHeight: physH,
            deformer: sp.deformer,
            sheetRect: sp.sheetRect,
            cylinderFold: sp.cylinderFold,
          );
          final vertUniformView = _hostBuffer.emplace(_vertScratch);

          if (hasSheet) {
            SlugUniformPacking.packSheetFragUniforms(
              data: _sheetFragScratch,
              offsets: _sheetFragOffsets,
              deformer: sp.deformer,
              sheetColor: sp.sheetColor!,
              sheetRect: sp.sheetRect,
              cornerRadius: sp.sheetCornerRadius,
              borderWidth: sp.sheetBorderWidth,
              borderColor: sp.sheetBorderColor,
              curlShadow: sp.curlShadow,
              curlActive: sp.curlActive,
              layerMode: sp.layerMode,
            );
            final sheetFragView = _hostBuffer.emplace(_sheetFragScratch);

            _applyStencil(pass, sp.sheetStencil);
            pass.clearBindings();
            pass.bindPipeline(_sheetPipeline);
            if (sp.sheetOpaque) {
              pass.setColorBlendEnable(false);
            } else {
              pass.setColorBlendEnable(true);
              pass.setColorBlendEquation(_premultipliedSourceOver);
            }
            final verts = sp.sheetUsesGrid ? _gridSheetVerts : _flatSheetVerts;
            final indices = sp.sheetUsesGrid
                ? _gridSheetIndices
                : _flatSheetIndices;
            final idxCount = sp.sheetUsesGrid
                ? _gridSheetIndexCount
                : _flatSheetIndexCount;

            pass.bindVertexBuffer(
              gpu.BufferView(
                verts,
                offsetInBytes: 0,
                lengthInBytes: verts.sizeInBytes,
              ),
            );
            pass.bindIndexBuffer(
              gpu.BufferView(
                indices,
                offsetInBytes: 0,
                lengthInBytes: indices.sizeInBytes,
              ),
              gpu.IndexType.int16,
            );
            pass.bindUniform(_sheetVertUniformSlot, vertUniformView);
            pass.bindUniform(_sheetFragUniformSlot, sheetFragView);
            pass.drawIndexed(idxCount);
            drawCallCount++;
            totalTriangleCount += idxCount ~/ 3;
          }

          if (hasMesh) {
            _applyStencil(pass, sp.inkStencil);
            totalGlyphCount += gpuMesh.glyphCount;

            if (gpuMesh.hasVectorGeometry) {
              SlugUniformPacking.packSlugFragUniforms(
                data: _slugFragScratch,
                offsets: _slugFragOffsets,
                deformer: sp.deformer,
                tuning: tuning,
                curlShadow: sp.curlShadow,
                curlActive: sp.curlActive,
                layerMode: sp.layerMode,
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
              totalTriangleCount += gpuMesh.vectorTriangleCount;
            }

            if (gpuMesh.hasSpriteGeometry) {
              SlugUniformPacking.packSpriteFragUniforms(
                data: _spriteFragScratch,
                offsets: _spriteFragOffsets,
                deformer: sp.deformer,
                curlShadow: sp.curlShadow,
                curlActive: sp.curlActive,
                layerMode: sp.layerMode,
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
              totalTriangleCount += gpuMesh.spriteTriangleCount;
            }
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
            glyphCount: totalGlyphCount,
            triangleCount: totalTriangleCount,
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

  void _applyStencil(gpu.RenderPass pass, SlugStencilState st) {
    switch (st.mode) {
      case .none:
        pass.setStencilReference(0);
        pass.setStencilConfig(_disabledStencilConfig);
      case .stampOpaqueSheet:
        pass.setStencilReference(st.reference);
        pass.setStencilConfig(
          gpu.StencilConfig(
            compareFunction: st.readMask == 0
                ? gpu.CompareFunction.always
                : gpu.CompareFunction.equal,
            readMask: st.readMask,
            writeMask: st.writeMask,
            depthStencilPassOperation: gpu.StencilOperation.setToReferenceValue,
          ),
        );
      case .matchSheetBit:
        pass.setStencilReference(st.reference);
        pass.setStencilConfig(
          gpu.StencilConfig(
            compareFunction: gpu.CompareFunction.equal,
            readMask: st.readMask,
            writeMask: 0x00,
            depthStencilPassOperation: gpu.StencilOperation.keep,
          ),
        );
      case .rejectHigherOpaque:
        pass.setStencilReference(0);
        pass.setStencilConfig(
          gpu.StencilConfig(
            compareFunction: gpu.CompareFunction.equal,
            readMask: st.readMask,
            writeMask: 0x00,
            depthStencilPassOperation: gpu.StencilOperation.keep,
          ),
        );
    }
  }

  (_GpuMeshBuffers, double) _resolveOrBuildMesh({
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
        ? (explicitCacheKey, lod, mirrorAxisX, inkColor.toARGB32(), _atlasEpoch)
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

  _GpuMeshBuffers? _lookupMesh(Object key, int maxCachedMeshes) {
    final existing = _meshCache.remove(key);
    if (existing == null) return null;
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

  gpu.Texture _createDepthStencilTexture(int physW, int physH) {
    try {
      return gpu.gpuContext.createTexture(
        gpu.StorageMode.deviceTransient,
        physW,
        physH,
        format: _depthStencilFormat,
        enableRenderTargetUsage: true,
        enableShaderReadUsage: false,
      );
    } on Exception {
      return gpu.gpuContext.createTexture(
        gpu.StorageMode.devicePrivate,
        physW,
        physH,
        format: _depthStencilFormat,
        enableRenderTargetUsage: true,
        enableShaderReadUsage: false,
      );
    }
  }

  void _ensureRenderTargets(int physW, int physH, int ringSlots) {
    if (_colorRing.length == ringSlots &&
        _depthStencilTexture != null &&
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
    _depthStencilTexture = _createDepthStencilTexture(physW, physH);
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
    _depthStencilTexture = null;
    _uploadedAtlas = null;
    _internalAccumulator = null;
  }

  void _checkNotDisposed() {
    if (_disposed) {
      throw StateError('SlugEngine has already been disposed.');
    }
  }
}
