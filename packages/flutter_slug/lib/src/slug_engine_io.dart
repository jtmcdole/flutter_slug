/// @docImport 'slug_engine.dart';
library;

import 'dart:collection';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';
import 'package:flutter_gpu/gpu.dart' as gpu;
import 'package:slug_font/slug_font.dart';
import 'package:vector_math/vector_math.dart' as vm;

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
    motionHeader: slot.getMemberOffsetInBytes('u_motionHeader') ?? 144,
    camera: slot.getMemberOffsetInBytes('u_camera') ?? 160,
  );
}

SlugFragUniformOffsets _reflectSlugFragOffsets(gpu.UniformSlot slot) {
  final size = slot.sizeInBytes ?? SlugFragUniformOffsets.std140.totalSize;
  return SlugFragUniformOffsets(
    totalSize: math.max(size, SlugFragUniformOffsets.std140.totalSize),
    renderParams: slot.getMemberOffsetInBytes('u_renderParams') ?? 0,
    curlGeom: slot.getMemberOffsetInBytes('u_curlGeom') ?? 16,
    curlParams: slot.getMemberOffsetInBytes('u_curlParams') ?? 32,
    spreadParams: slot.getMemberOffsetInBytes('u_spreadParams') ?? 48,
  );
}

SpriteFragUniformOffsets _reflectSpriteFragOffsets(gpu.UniformSlot slot) {
  final size = slot.sizeInBytes ?? SpriteFragUniformOffsets.std140.totalSize;
  return SpriteFragUniformOffsets(
    totalSize: math.max(size, SpriteFragUniformOffsets.std140.totalSize),
    spriteParams: slot.getMemberOffsetInBytes('u_spriteParams') ?? 0,
    curlGeom: slot.getMemberOffsetInBytes('u_curlGeom') ?? 16,
    curlParams: slot.getMemberOffsetInBytes('u_curlParams') ?? 32,
    spreadParams: slot.getMemberOffsetInBytes('u_spreadParams') ?? 48,
  );
}

DecorFragUniformOffsets _reflectDecorFragOffsets(gpu.UniformSlot slot) {
  final size = slot.sizeInBytes ?? DecorFragUniformOffsets.std140.totalSize;
  return DecorFragUniformOffsets(
    totalSize: math.max(size, DecorFragUniformOffsets.std140.totalSize),
    decorParams: slot.getMemberOffsetInBytes('u_decorParams') ?? 0,
    curlGeom: slot.getMemberOffsetInBytes('u_curlGeom') ?? 16,
    curlParams: slot.getMemberOffsetInBytes('u_curlParams') ?? 32,
    spreadParams: slot.getMemberOffsetInBytes('u_spreadParams') ?? 48,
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
    spreadParams: slot.getMemberOffsetInBytes('u_spreadParams') ?? 96,
  );
}

/// Native `flutter_gpu` (Impeller) GPU rendering backend for [SlugEngine].
///
/// Enforces all hardware invariants:
/// - Bounded `tuning.colorRingSlots` (`StorageMode.devicePrivate`) color ring
///   (never `GpuImageSurface`) paired with a single transient depth-stencil
///   attachment tracking framebuffer resizes without leaking textures.
/// - Front-to-back monotonic 8-bit hardware stencil culling (`255 -> 1`) for
///   opaque sheets so occluded background pixels never run `slug_text.frag`'s
///   16-band loops (up to 255 mutually occluding opaque layers).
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
    required gpu.RenderPipeline decorPipeline,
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
    required gpu.Texture identityMotionTexture,
    required gpu.Texture motionTexture,
    required List<Object> initialInFlightResources,
  }) : _tuning = tuning,
       _shaderLibrary = shaderLibrary,
       _slugPipeline = slugPipeline,
       _spritePipeline = spritePipeline,
       _sheetPipeline = sheetPipeline,
       _decorPipeline = decorPipeline,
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
       _identityMotionTexture = identityMotionTexture,
       _motionTexture = motionTexture,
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
       _decorVertUniformSlot = decorPipeline.vertexShader.getUniformSlot(
         'VertUniforms',
       ),
       _decorFragUniformSlot = decorPipeline.fragmentShader.getUniformSlot(
         'DecorFragUniforms',
       ),
       _slugMotionTexSlot = slugPipeline.vertexShader.getUniformSlot(
         'u_motionTex',
       ),
       _spriteMotionTexSlot = spritePipeline.vertexShader.getUniformSlot(
         'u_motionTex',
       ),
       _curveTexSlot = slugPipeline.fragmentShader.getUniformSlot('u_curveTex'),
       _bandTexSlot = slugPipeline.fragmentShader.getUniformSlot('u_bandTex'),
       _paintTexSlot = slugPipeline.fragmentShader.getUniformSlot('u_paintTex'),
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
       ),
       _decorFragOffsets = _reflectDecorFragOffsets(
         decorPipeline.fragmentShader.getUniformSlot('DecorFragUniforms'),
       ) {
    _vertScratch = ByteData(_vertOffsets.totalSize);
    _slugFragScratch = ByteData(_slugFragOffsets.totalSize);
    _spriteFragScratch = ByteData(_spriteFragOffsets.totalSize);
    _sheetFragScratch = ByteData(_sheetFragOffsets.totalSize);
    _decorFragScratch = ByteData(_decorFragOffsets.totalSize);
    _inFlightResources[0].addAll(initialInFlightResources);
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

  static final gpu.ColorBlendEquation _additiveOverdraw =
      gpu.ColorBlendEquation(
        colorBlendOperation: gpu.BlendOperation.add,
        sourceColorBlendFactor: gpu.BlendFactor.one,
        destinationColorBlendFactor: gpu.BlendFactor.one,
        alphaBlendOperation: gpu.BlendOperation.add,
        sourceAlphaBlendFactor: gpu.BlendFactor.one,
        destinationAlphaBlendFactor: gpu.BlendFactor.one,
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
    final decorVert = lib['DecorQuadVertex'];
    final decorFrag = lib['DecorQuadFragment'];

    if (slugVert == null ||
        slugFrag == null ||
        spriteVert == null ||
        spriteFrag == null ||
        sheetVert == null ||
        sheetFrag == null ||
        decorVert == null ||
        decorFrag == null) {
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
    final decorPipeline = gpu.gpuContext.createRenderPipeline(
      decorVert,
      decorFrag,
      vertexLayout: _decorVertexLayout(),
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
    final initialInFlight = <Object>[];
    final curveTex = _createTextureWithBytes(
      width: 1,
      height: 1,
      format: gpu.PixelFormat.r32g32b32a32Float,
      bytes: Float32List(4).buffer.asByteData(),
      retainInFlight: initialInFlight.add,
    );
    final bandTex = _createTextureWithBytes(
      width: 1,
      height: 1,
      format: gpu.PixelFormat.r8g8b8a8UNormInt,
      bytes: Uint8List(4).buffer.asByteData(),
      retainInFlight: initialInFlight.add,
    );
    final paintTex = _createTextureWithBytes(
      width: kSlugPaintTexWidth,
      height: 1,
      format: gpu.PixelFormat.r32g32b32a32Float,
      bytes: Float32List(kSlugPaintTexWidth * 4).buffer.asByteData(),
      retainInFlight: initialInFlight.add,
    );
    final spriteTex = _createTextureWithBytes(
      width: kSlugSpriteAtlasWidth,
      height: 1,
      format: gpu.PixelFormat.r8g8b8a8UNormInt,
      bytes: Uint8List(kSlugSpriteAtlasWidth * 4).buffer.asByteData(),
      retainInFlight: initialInFlight.add,
    );
    final identityMotionData = Float32List.fromList([0.0, 0.0, 1.0, 0.0]);
    final identityMotionTex = _createTextureWithBytes(
      width: 1,
      height: 1,
      format: gpu.PixelFormat.r32g32b32a32Float,
      bytes: identityMotionData.buffer.asByteData(),
      retainInFlight: initialInFlight.add,
    );
    final motionTex = _createTextureWithBytes(
      width: kSlugMotionTexWidth,
      height: 1,
      format: gpu.PixelFormat.r32g32b32a32Float,
      bytes: Float32List(kSlugMotionTexWidth * 4).buffer.asByteData(),
      retainInFlight: initialInFlight.add,
    );

    return SlugEngineBackend._(
      tuning: tuning,
      shaderLibrary: lib,
      slugPipeline: slugPipeline,
      spritePipeline: spritePipeline,
      sheetPipeline: sheetPipeline,
      decorPipeline: decorPipeline,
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
      identityMotionTexture: identityMotionTex,
      motionTexture: motionTex,
      initialInFlightResources: initialInFlight,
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
            gpu.VertexAttribute(
              name: 'a_clusterMeta',
              format: gpu.VertexFormat.float32x4,
              offsetInBytes: 112,
            ),
            gpu.VertexAttribute(
              name: 'a_gridCoord',
              format: gpu.VertexFormat.float32x4,
              offsetInBytes: 128,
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
            gpu.VertexAttribute(
              name: 'a_clusterMeta',
              format: gpu.VertexFormat.float32x4,
              offsetInBytes: 32,
            ),
            gpu.VertexAttribute(
              name: 'a_gridCoord',
              format: gpu.VertexFormat.float32x4,
              offsetInBytes: 48,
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

  static gpu.VertexLayout _decorVertexLayout() {
    return const gpu.VertexLayout(
      buffers: [
        gpu.VertexBuffer(
          strideInBytes: SlugBuiltMesh.decorBytesPerVertex,
          attributes: [
            gpu.VertexAttribute(
              name: 'a_localPos',
              format: gpu.VertexFormat.float32x2,
              offsetInBytes: 0,
            ),
            gpu.VertexAttribute(
              name: 'a_color',
              format: gpu.VertexFormat.float32x4,
              offsetInBytes: 8,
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
    void Function(Object resource)? retainInFlight,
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
        gpu.BufferView(
          stage,
          offsetInBytes: 0,
          lengthInBytes: stage.sizeInBytes,
        ),
        gpu.TextureRegion(tex),
      );
      cmd.submit();
      if (retainInFlight != null) {
        retainInFlight(stage);
        retainInFlight(cmd);
      }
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
  final gpu.RenderPipeline _decorPipeline;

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
  final gpu.UniformSlot _decorVertUniformSlot;
  final gpu.UniformSlot _decorFragUniformSlot;
  final gpu.UniformSlot _slugMotionTexSlot;
  final gpu.UniformSlot _spriteMotionTexSlot;
  final gpu.UniformSlot _curveTexSlot;
  final gpu.UniformSlot _bandTexSlot;
  final gpu.UniformSlot _paintTexSlot;
  final gpu.UniformSlot _spriteTexSlot;

  final VertUniformOffsets _vertOffsets;
  final SlugFragUniformOffsets _slugFragOffsets;
  final SpriteFragUniformOffsets _spriteFragOffsets;
  final SheetFragUniformOffsets _sheetFragOffsets;
  final DecorFragUniformOffsets _decorFragOffsets;

  late final ByteData _vertScratch;
  late final ByteData _slugFragScratch;
  late final ByteData _spriteFragScratch;
  late final ByteData _sheetFragScratch;
  late final ByteData _decorFragScratch;

  gpu.Texture _curveTexture;
  gpu.Texture _bandTexture;
  gpu.Texture _paintTexture;
  gpu.Texture _spriteTexture;
  final gpu.Texture _identityMotionTexture;
  gpu.Texture _motionTexture;
  late gpu.BindingSet _slugTextureBindingSet;
  late gpu.BindingSet _spriteTextureBindingSet;

  SlugAtlas? _uploadedAtlas;
  int _curveTexHeight = 0;
  int _bandTexHeight = 0;
  int _atlasEpoch = 0;

  SlugAtlasAccumulator? _internalAccumulator;
  final SlugPaintTable _paintTable = SlugPaintTable();
  final SlugSpriteAtlas _spriteAtlas = SlugSpriteAtlas();
  final SlugMotionTable _motionTable = SlugMotionTable();
  final Map<(SlugGlyphKey, int), SlugColorGlyph?> _colorGlyphCache = {};

  final LinkedHashMap<Object, _GpuMeshBuffers> _meshCache =
      LinkedHashMap<Object, _GpuMeshBuffers>();

  List<gpu.Texture> _colorRing = const [];
  gpu.Texture? _depthStencilTexture;
  int _colorRingCursor = 0;
  int _colorRingUsesThisFrame = 0;
  int _fbWidth = 0;
  int _fbHeight = 0;
  int _activeRetainedSnapshotCount = 0;
  int _hostBufferBytesThisCycle = 0;
  bool _postFrameResetScheduled = false;

  // Keeps transient staging DeviceBuffers, CommandBuffers, replaced Textures /
  // BindingSets, and evicted mesh buffers alive in Dart across 4 frame cycles
  // (matching HostBuffer._kFrameCount) so Dart GC never finalizes a native
  // flutter_gpu handle while Impeller's GPU queue is still executing it.
  final List<List<Object>> _inFlightResources = List<List<Object>>.generate(
    4,
    (_) => <Object>[],
    growable: false,
  );
  final List<List<ui.Image>> _inFlightRetainedDisposals =
      List<List<ui.Image>>.generate(4, (_) => <ui.Image>[], growable: false);
  int _inFlightCursor = 0;
  int _lastRingRotateUs = 0;
  bool _hasSlugBindingSet = false;
  bool _hasSpriteBindingSet = false;

  static const int _hostBufferSafeCycleBytes = 512 * 1024;
  static const int _minRingRotateIntervalUs = 16000;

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

  /// Monotonic full-atlas epoch counter.
  int get atlasEpoch => _atlasEpoch;

  /// Number of color render targets allocated in the bounded ring.
  int get colorRingTextureCount => _colorRing.length;

  /// Number of live ring-isolated retained surface snapshots.
  int get retainedSnapshotCount => _activeRetainedSnapshotCount;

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

  void _retainInFlight(Object resource) {
    _inFlightResources[_inFlightCursor].add(resource);
  }

  void _rotateInFlightRing() {
    _inFlightCursor = (_inFlightCursor + 1) % _inFlightResources.length;
    _inFlightResources[_inFlightCursor].clear();
    final staleImages = _inFlightRetainedDisposals[_inFlightCursor];
    for (final img in staleImages) {
      img.dispose();
    }
    staleImages.clear();
    _lastRingRotateUs = _clock.elapsedMicroseconds;
  }

  void _rebuildSlugBindingSet() {
    if (_hasSlugBindingSet) {
      _retainInFlight(_slugTextureBindingSet);
    }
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
    _hasSlugBindingSet = true;
  }

  void _rebuildSpriteBindingSet() {
    if (_hasSpriteBindingSet) {
      _retainInFlight(_spriteTextureBindingSet);
    }
    _spriteTextureBindingSet = gpu.gpuContext.createBindingSet(
      textures: {
        _spriteTexSlot: gpu.TextureBinding(
          _spriteTexture,
          sampler: _linearSampler,
        ),
      },
    );
    _hasSpriteBindingSet = true;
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

      _retainInFlight(_curveTexture);
      _retainInFlight(_bandTexture);
      _curveTexture = _createTextureWithBytes(
        width: atlas.curveTexWidth,
        height: atlas.curveTexHeight,
        format: gpu.PixelFormat.r32g32b32a32Float,
        bytes: curveBytes,
        retainInFlight: _retainInFlight,
      );
      _bandTexture = _createTextureWithBytes(
        width: atlas.bandTexWidth,
        height: atlas.bandTexHeight,
        format: gpu.PixelFormat.r8g8b8a8UNormInt,
        bytes: bandBytes,
        retainInFlight: _retainInFlight,
      );

      _uploadedAtlas = atlas;
      _curveTexHeight = atlas.curveTexHeight;
      _bandTexHeight = atlas.bandTexHeight;
      _atlasEpoch++;
      _fullAtlasUploadCount++;
      for (final evicted in _meshCache.values) {
        _retainInFlight(evicted);
      }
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
        _retainInFlight(_curveTexture);
        _curveTexture = _createTextureWithBytes(
          width: atlas.curveTexWidth,
          height: atlas.curveTexHeight,
          format: gpu.PixelFormat.r32g32b32a32Float,
          bytes: fullBytes,
          retainInFlight: _retainInFlight,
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
          _retainInFlight(stage);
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
        _retainInFlight(_bandTexture);
        _bandTexture = _createTextureWithBytes(
          width: atlas.bandTexWidth,
          height: atlas.bandTexHeight,
          format: gpu.PixelFormat.r8g8b8a8UNormInt,
          bytes: fullBytes,
          retainInFlight: _retainInFlight,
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
          _retainInFlight(stage);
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

      if (batchCmd != null) {
        batchCmd!.submit();
        _retainInFlight(batchCmd!);
      }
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

  /// Renders a single Slug layer into the next color-ring slot (or an isolated
  /// retained texture when [isolateOutput] is `true`).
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
  /// front-to-back hardware-stenciled GPU render pass.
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

      final physW = math.max(
        1,
        (logicalSize.width * devicePixelRatio - 1e-6).ceil(),
      );
      final physH = math.max(
        1,
        (logicalSize.height * devicePixelRatio - 1e-6).ceil(),
      );

      final plan = SlugRenderPlan.build(
        layers: layers,
        logicalSize: logicalSize,
      );

      final gpu.Texture colorTexture;
      final gpu.DepthStencilAttachment? depthStencilAttachment;

      final bool inFlutterFramePaint = _isInFlutterFramePaint();
      if (inFlutterFramePaint) {
        _schedulePostFrameReset();
      }

      if (isolateOutput) {
        // Dedicated widget-owned texture NEVER aliases the shared 4-slot
        // _colorRing (Hardware Invariant #3 + Ring-Isolation Rule).
        colorTexture = gpu.gpuContext.createTexture(
          gpu.StorageMode.devicePrivate,
          physW,
          physH,
          format: _colorFormat,
          enableRenderTargetUsage: true,
          enableShaderReadUsage: true,
        );
        _retainInFlight(colorTexture);
        if (plan.usesStencil) {
          _ensureDepthStencil(physW, physH);
          depthStencilAttachment = gpu.DepthStencilAttachment(
            texture: _depthStencilTexture!,
            depthLoadAction: gpu.LoadAction.clear,
            depthStoreAction: gpu.StoreAction.dontCare,
            depthClearValue: 1.0,
            stencilLoadAction: gpu.LoadAction.clear,
            stencilStoreAction: gpu.StoreAction.dontCare,
            stencilClearValue: 0,
          );
        } else {
          depthStencilAttachment = null;
        }
      } else {
        _ensureRenderTargets(physW, physH, tuning.colorRingSlots);
        if (inFlutterFramePaint &&
            _colorRingUsesThisFrame >= _colorRing.length) {
          // More than `colorRingSlots` live surfaces of the exact same size
          // painted inside one Flutter frame before DisplayList execution:
          // emit a one-shot transient texture so earlier pending DisplayList
          // draws in this frame are never overwritten while keeping
          // `_colorRing` strictly bounded at `colorRingSlots`.
          colorTexture = gpu.gpuContext.createTexture(
            gpu.StorageMode.devicePrivate,
            physW,
            physH,
            format: _colorFormat,
            enableRenderTargetUsage: true,
            enableShaderReadUsage: true,
          );
          _retainInFlight(colorTexture);
        } else {
          colorTexture = _colorRing[_colorRingCursor];
          _colorRingCursor = (_colorRingCursor + 1) % _colorRing.length;
          if (inFlutterFramePaint) {
            _colorRingUsesThisFrame++;
          }
        }
        depthStencilAttachment = gpu.DepthStencilAttachment(
          texture: _depthStencilTexture!,
          depthLoadAction: gpu.LoadAction.clear,
          depthStoreAction: gpu.StoreAction.dontCare,
          depthClearValue: 1.0,
          stencilLoadAction: gpu.LoadAction.clear,
          stencilStoreAction: gpu.StoreAction.dontCare,
          stencilClearValue: 0,
        );
      }

      // Build/resolve all glyph meshes, motion slices, and selection/caret
      // decoration geometry BEFORE opening the render pass.
      var meshBuildMs = 0.0;
      final subPassMeshes = List<_GpuMeshBuffers?>.filled(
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
      // Rotate HostBuffer once per Flutter frame (via post-frame callback) or
      // when approaching the safe per-block budget so multiple SlugText widgets
      // sharing one engine within a single frame NEVER overwrite each other's
      // in-flight uniform buffer ranges.
      if (!inFlutterFramePaint &&
          _hostBufferBytesThisCycle >= _hostBufferSafeCycleBytes) {
        _hostBuffer.reset();
        _hostBufferBytesThisCycle = 0;
        _rotateInFlightRing();
      }

      final activeMotionTexture = _motionTable.isActive
          ? _motionTexture
          : _identityMotionTexture;
      final isOverdraw = tuning.debugOverlay == .overdraw;
      final inkBlendEquation = isOverdraw
          ? _additiveOverdraw
          : _premultipliedSourceOver;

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
        depthStencilAttachment: depthStencilAttachment,
      );

      final hasDepthStencil = depthStencilAttachment != null;
      var drawCallCount = 0;
      var totalGlyphCount = 0;
      var totalTriangleCount = 0;

      SlugTimelineSpans.traceSync(SlugTimelineSpans.encodePass, () {
        final pass = cmd.createRenderPass(renderTarget);
        _retainInFlight(pass);
        pass.setViewport(gpu.Viewport(x: 0, y: 0, width: physW, height: physH));
        if (hasDepthStencil) {
          pass.setDepthWriteEnable(false);
          pass.setDepthCompareOperation(gpu.CompareFunction.always);
        }
        pass.setCullMode(gpu.CullMode.none);
        pass.setPrimitiveType(gpu.PrimitiveType.triangle);

        for (var i = 0; i < plan.subPasses.length; i++) {
          final sp = plan.subPasses[i];
          final gpuMesh = subPassMeshes[i];
          final decorMesh = subPassDecors[i];
          final motionSlice = subPassMotions[i];
          final hasSheet = sp.sheetColor != null && sp.sheetColor!.a > 0.001;
          final hasDecor = decorMesh != null && decorMesh.indices.isNotEmpty;
          final hasMesh =
              gpuMesh != null &&
              (gpuMesh.hasVectorGeometry || gpuMesh.hasSpriteGeometry);
          if (!hasSheet && !hasDecor && !hasMesh) continue;

          SlugUniformPacking.packVertUniforms(
            data: _vertScratch,
            offsets: _vertOffsets,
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
          final vertUniformView = _emplaceHost(_vertScratch);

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
              spineX: sp.spineX,
              gutterStrength: sp.gutterShadowStrength,
              landingBlend: sp.landingBlend,
              paperGrainIntensity: sp.paperGrainIntensity,
            );
            final sheetFragView = _emplaceHost(_sheetFragScratch);

            if (hasDepthStencil) {
              _applyStencil(pass, sp.sheetStencil);
            }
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

          if (hasDecor) {
            SlugUniformPacking.packDecorFragUniforms(
              data: _decorFragScratch,
              offsets: _decorFragOffsets,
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
            final decorFragView = _emplaceHost(_decorFragScratch);
            final decorVertBuf = gpu.gpuContext.createDeviceBufferWithCopy(
              decorMesh.vertices.buffer.asByteData(
                decorMesh.vertices.offsetInBytes,
                decorMesh.vertices.lengthInBytes,
              ),
            );
            final decorIdxBuf = gpu.gpuContext.createDeviceBufferWithCopy(
              decorMesh.indices.buffer.asByteData(
                decorMesh.indices.offsetInBytes,
                decorMesh.indices.lengthInBytes,
              ),
            );
            _retainInFlight(decorVertBuf);
            _retainInFlight(decorIdxBuf);
            final decorVertView = gpu.BufferView(
              decorVertBuf,
              offsetInBytes: 0,
              lengthInBytes: decorVertBuf.sizeInBytes,
            );
            final decorIdxView = gpu.BufferView(
              decorIdxBuf,
              offsetInBytes: 0,
              lengthInBytes: decorIdxBuf.sizeInBytes,
            );

            if (hasDepthStencil) {
              _applyStencil(pass, sp.inkStencil);
            }
            pass.clearBindings();
            pass.bindPipeline(_decorPipeline);
            pass.setColorBlendEnable(true);
            pass.setColorBlendEquation(inkBlendEquation);
            pass.bindVertexBuffer(decorVertView);
            pass.bindIndexBuffer(decorIdxView, gpu.IndexType.int32);
            pass.bindUniform(_decorVertUniformSlot, vertUniformView);
            pass.bindUniform(_decorFragUniformSlot, decorFragView);
            pass.drawIndexed(decorMesh.indices.length);
            drawCallCount++;
            totalTriangleCount += decorMesh.triangleCount;
          }

          if (hasMesh) {
            if (hasDepthStencil) {
              _applyStencil(pass, sp.inkStencil);
            }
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
                spineX: sp.spineX,
                invSpineBand: sp.invSpineBand,
                gutterStrength: sp.gutterShadowStrength,
                landingBlend: sp.landingBlend,
              );
              final fragUniformView = _emplaceHost(_slugFragScratch);

              pass.clearBindings();
              pass.bindPipeline(_slugPipeline);
              pass.setColorBlendEnable(true);
              pass.setColorBlendEquation(inkBlendEquation);
              pass.bindSet(_slugTextureBindingSet);
              pass.bindTexture(
                _slugMotionTexSlot,
                activeMotionTexture,
                sampler: _nearestSampler,
              );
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
                tuning: tuning,
                curlShadow: sp.curlShadow,
                curlActive: sp.curlActive,
                layerMode: sp.layerMode,
                spineX: sp.spineX,
                invSpineBand: sp.invSpineBand,
                gutterStrength: sp.gutterShadowStrength,
                landingBlend: sp.landingBlend,
              );
              final spriteUniformView = _emplaceHost(_spriteFragScratch);

              pass.clearBindings();
              pass.bindPipeline(_spritePipeline);
              pass.setColorBlendEnable(true);
              pass.setColorBlendEquation(inkBlendEquation);
              pass.bindSet(_spriteTextureBindingSet);
              pass.bindTexture(
                _spriteMotionTexSlot,
                activeMotionTexture,
                sampler: _nearestSampler,
              );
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
        _retainInFlight(cmd);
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

      final image = colorTexture.asImage();
      if (isolateOutput) {
        _activeRetainedSnapshotCount++;
      }
      return image;
    });
  }

  /// Releases an isolated retained snapshot, deferring `ui.Image.dispose()`
  /// through the 4-frame in-flight ring so Impeller's rasterizer finishes any
  /// pending `DisplayList` referencing the image before native teardown.
  void releaseRetainedImage(ui.Image image) {
    if (_activeRetainedSnapshotCount > 0) {
      _activeRetainedSnapshotCount--;
    }
    if (_disposed) {
      image.dispose();
      return;
    }
    _inFlightRetainedDisposals[_inFlightCursor].add(image);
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
          backend: .flutterGpuImpeller,
        ),
      );
    }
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
            compareFunction: gpu.CompareFunction.greater,
            readMask: st.readMask,
            writeMask: st.writeMask,
            depthStencilPassOperation: gpu.StencilOperation.setToReferenceValue,
          ),
        );
      case .matchSheetId:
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
        pass.setStencilReference(st.reference);
        pass.setStencilConfig(
          gpu.StencilConfig(
            compareFunction: gpu.CompareFunction.greaterEqual,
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

  _GpuMeshBuffers? _lookupMesh(Object key, int maxCachedMeshes) {
    final existing = _meshCache.remove(key);
    if (existing == null) return null;
    if (existing.hasSpriteGeometry &&
        existing.spriteAtlasHeightSnapshot != _spriteAtlas.height) {
      _retainInFlight(existing);
      return null;
    }
    _meshCache[key] = existing;
    while (_meshCache.length > maxCachedMeshes) {
      final evicted = _meshCache.remove(_meshCache.keys.first);
      if (evicted != null) {
        _retainInFlight(evicted);
      }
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
      final evicted = _meshCache.remove(_meshCache.keys.first);
      if (evicted != null) {
        _retainInFlight(evicted);
      }
    }
    _meshCache[cacheKey] = gpuMesh;
    return gpuMesh;
  }

  void _syncAuxTextures() {
    if (_paintTable.hasPendingUpload) {
      final data = _paintTable.data;
      if (_paintTable.resized || _paintTexture.height != _paintTable.height) {
        _retainInFlight(_paintTexture);
        _paintTexture = _createTextureWithBytes(
          width: _paintTable.width,
          height: _paintTable.height,
          format: gpu.PixelFormat.r32g32b32a32Float,
          bytes: data.buffer.asByteData(data.offsetInBytes, data.lengthInBytes),
          retainInFlight: _retainInFlight,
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
            _retainInFlight(stage);
            _retainInFlight(cmd);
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
        _retainInFlight(_spriteTexture);
        _spriteTexture = _createTextureWithBytes(
          width: _spriteAtlas.width,
          height: _spriteAtlas.height,
          format: gpu.PixelFormat.r8g8b8a8UNormInt,
          bytes: pixels.buffer.asByteData(
            pixels.offsetInBytes,
            pixels.lengthInBytes,
          ),
          retainInFlight: _retainInFlight,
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
            _retainInFlight(stage);
            _retainInFlight(cmd);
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

  void _syncMotionTexture() {
    if (!_motionTable.isActive) {
      return;
    }
    final data = _motionTable.data;
    final neededHeight = _motionTable.capacityHeight;
    final activeRows = _motionTable.activeHeight;

    if (_motionTexture.height < neededHeight) {
      _retainInFlight(_motionTexture);
      _motionTexture = _createTextureWithBytes(
        width: _motionTable.width,
        height: neededHeight,
        format: gpu.PixelFormat.r32g32b32a32Float,
        bytes: data.buffer.asByteData(data.offsetInBytes, data.lengthInBytes),
        retainInFlight: _retainInFlight,
      );
      return;
    }

    final rowBytes = _motionTable.width * 16;
    final sliceBytes = data.buffer.asByteData(
      data.offsetInBytes,
      activeRows * rowBytes,
    );
    if (_motionTexture.storageMode == gpu.StorageMode.devicePrivate) {
      final stage = gpu.gpuContext.createDeviceBufferWithCopy(sliceBytes);
      final cmd = gpu.gpuContext.createCommandBuffer();
      cmd.copyBufferToTexture(
        gpu.BufferView(
          stage,
          offsetInBytes: 0,
          lengthInBytes: stage.sizeInBytes,
        ),
        gpu.TextureRegion(
          _motionTexture,
          x: 0,
          y: 0,
          width: _motionTable.width,
          height: activeRows,
        ),
      );
      cmd.submit();
      _retainInFlight(stage);
      _retainInFlight(cmd);
    } else {
      _motionTexture.overwrite(
        data.buffer.asByteData(
          data.offsetInBytes,
          _motionTexture.height * rowBytes,
        ),
      );
    }
  }

  void _ensureDepthStencil(int physW, int physH) {
    final existing = _depthStencilTexture;
    if (existing != null &&
        existing.width == physW &&
        existing.height == physH) {
      return;
    }
    if (existing != null) {
      _retainInFlight(existing);
    }
    _depthStencilTexture = _createDepthStencilTexture(physW, physH);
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
        _fbWidth == physW &&
        _fbHeight == physH) {
      _ensureDepthStencil(physW, physH);
      return;
    }

    // Bounded round-robin color ring keeps VRAM fixed and avoids Flutter 3.50
    // GpuImageSurface unbounded pool growth (flutter/flutter#197643).
    for (final oldTex in _colorRing) {
      _retainInFlight(oldTex);
    }
    final oldDs = _depthStencilTexture;
    if (oldDs != null) {
      _retainInFlight(oldDs);
    }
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
    _colorRingUsesThisFrame = 0;
    _fbWidth = physW;
    _fbHeight = physH;
  }

  gpu.BufferView _emplaceHost(ByteData bytes) {
    final aligned = ((bytes.lengthInBytes + 255) ~/ 256) * 256;
    if (_hostBufferBytesThisCycle + aligned >= _hostBufferSafeCycleBytes) {
      _hostBuffer.reset();
      _hostBufferBytesThisCycle = 0;
      _rotateInFlightRing();
    }
    _hostBufferBytesThisCycle += aligned;
    return _hostBuffer.emplace(bytes);
  }

  static bool _isInFlutterFramePaint() {
    try {
      return SchedulerBinding.instance.schedulerPhase ==
          SchedulerPhase.persistentCallbacks;
    } on Object {
      return false;
    }
  }

  void _schedulePostFrameReset() {
    if (_postFrameResetScheduled) {
      return;
    }
    _postFrameResetScheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _postFrameResetScheduled = false;
      if (_disposed) return;
      _colorRingUsesThisFrame = 0;
      final elapsedUs = _clock.elapsedMicroseconds - _lastRingRotateUs;
      if (_hostBufferBytesThisCycle >= _hostBufferSafeCycleBytes ||
          (_hostBufferBytesThisCycle > 0 &&
              elapsedUs >= _minRingRotateIntervalUs)) {
        _hostBuffer.reset();
        _hostBufferBytesThisCycle = 0;
        _rotateInFlightRing();
      }
    });
  }

  /// Releases cached GPU buffers and render targets.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _meshCache.clear();
    _colorGlyphCache.clear();
    for (final slot in _inFlightResources) {
      slot.clear();
    }
    for (final slot in _inFlightRetainedDisposals) {
      for (final img in slot) {
        img.dispose();
      }
      slot.clear();
    }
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
