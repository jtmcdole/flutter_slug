// C HarfBuzz Wasm export bindings match upstream snake_case symbol names.
// ignore_for_file: non_constant_identifier_names

import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import 'color_glyph.dart';
import 'font_variation.dart';
import 'harfbuzz_common.dart';
import 'shaping_types.dart';
import 'slug_font_face.dart';
import 'slug_glyph_key.dart';

/// Loads a [SlugFontFace] from raw font [bytes] backed by `harfbuzz.wasm`.
Future<SlugFontFace> loadFontFaceFromBytes(
  Uint8List bytes, {
  List<SlugFontVariation> variations = const [],
}) async {
  if (bytes.isEmpty) {
    throw ArgumentError('Font byte buffer must not be empty.');
  }
  final runtime = await _HarfBuzzWasmRuntime.instance();
  return _SlugHarfBuzzWasmFace.fromBytes(
    runtime,
    bytes,
    variations: variations,
  );
}

// --- WebAssembly JS interop bindings ---

@JS('WebAssembly.Module')
extension type _JsWasmModule._(JSObject _) implements JSObject {
  external factory _JsWasmModule(JSUint8Array bytes);
}

@JS('WebAssembly.Instance')
extension type _JsWasmInstance._(JSObject _) implements JSObject {
  external factory _JsWasmInstance(_JsWasmModule module, JSObject imports);
  external JSObject get exports;
}

@JS('WebAssembly.instantiate')
external JSPromise<_JsWasmInstantiateResult> _wasmInstantiateBuffer(
  JSArrayBuffer bytes,
  JSObject imports,
);

extension type _JsWasmInstantiateResult._(JSObject _) implements JSObject {
  external _JsWasmInstance get instance;
}

extension type _JsWasmMemory._(JSObject _) implements JSObject {
  external JSArrayBuffer get buffer;
  external int grow(int pages);
}

extension type _JsWasmTable._(JSObject _) implements JSObject {
  external int grow(int delta);
  external void set(int index, JSAny? value);
}

extension type _JsHbExports._(JSObject _) implements JSObject {
  external _JsWasmMemory get memory;
  @JS('__indirect_function_table')
  external _JsWasmTable get indirectFunctionTable;
  @JS('__wasm_call_ctors')
  external void wasmCallCtors();

  external int malloc(int size);
  external void free(int ptr);

  external int hb_blob_create(
    int data,
    int length,
    int mode,
    int userData,
    int destroy,
  );
  external void hb_blob_destroy(int blob);
  external int hb_blob_get_length(int blob);
  external int hb_blob_get_data(int blob, int lengthPtr);

  external int hb_face_create(int blob, int index);
  external void hb_face_destroy(int face);
  external int hb_face_get_upem(int face);

  external int hb_font_create(int face);
  external void hb_font_destroy(int font);
  external void hb_font_set_scale(int font, int xScale, int yScale);
  external void hb_font_set_variations(int font, int variations, int length);
  external int hb_font_get_h_extents(int font, int extentsPtr);
  external int hb_font_get_glyph_extents(int font, int glyph, int extentsPtr);
  external int hb_font_get_nominal_glyph(int font, int unicode, int glyphPtr);
  external int hb_font_get_variation_glyph(
    int font,
    int unicode,
    int variationSelector,
    int glyphPtr,
  );
  external void hb_font_draw_glyph(
    int font,
    int glyph,
    int drawFuncs,
    int drawData,
  );
  external void hb_font_paint_glyph(
    int font,
    int glyph,
    int paintFuncs,
    int paintData,
    int paletteIndex,
    int foreground,
  );

  external int hb_buffer_create();
  external void hb_buffer_destroy(int buffer);
  external void hb_buffer_clear_contents(int buffer);
  external void hb_buffer_set_cluster_level(int buffer, int level);
  external void hb_buffer_set_direction(int buffer, int direction);
  external void hb_buffer_set_script(int buffer, int script);
  external void hb_buffer_set_language(int buffer, int language);
  external void hb_buffer_add_utf8(
    int buffer,
    int text,
    int textLength,
    int itemOffset,
    int itemLength,
  );
  external void hb_buffer_guess_segment_properties(int buffer);
  external int hb_buffer_get_length(int buffer);
  external int hb_buffer_get_glyph_infos(int buffer, int lengthPtr);
  external int hb_buffer_get_glyph_positions(int buffer, int lengthPtr);
  external int hb_script_from_string(int strPtr, int len);
  external int hb_language_from_string(int strPtr, int len);
  external void hb_shape(int font, int buffer, int features, int numFeatures);

  external int hb_draw_funcs_create();
  external void hb_draw_funcs_set_move_to_func(
    int dfuncs,
    int func,
    int userData,
    int destroy,
  );
  external void hb_draw_funcs_set_line_to_func(
    int dfuncs,
    int func,
    int userData,
    int destroy,
  );
  external void hb_draw_funcs_set_quadratic_to_func(
    int dfuncs,
    int func,
    int userData,
    int destroy,
  );
  external void hb_draw_funcs_set_cubic_to_func(
    int dfuncs,
    int func,
    int userData,
    int destroy,
  );
  external void hb_draw_funcs_set_close_path_func(
    int dfuncs,
    int func,
    int userData,
    int destroy,
  );

  external int hb_ot_color_has_layers(int face);
  external int hb_ot_color_has_paint(int face);
  external int hb_ot_color_glyph_has_paint(int face, int glyph);
  external int hb_ot_color_glyph_get_layers(
    int face,
    int glyph,
    int startOffset,
    int layerCountPtr,
    int layersPtr,
  );
  external int hb_ot_color_palette_get_colors(
    int face,
    int paletteIndex,
    int startOffset,
    int colorCountPtr,
    int colorsPtr,
  );
  external int hb_ot_color_has_png(int face);
  external int hb_ot_color_glyph_reference_png(int font, int glyph);

  external int hb_paint_funcs_create();
  external void hb_paint_funcs_set_push_transform_func(
    int pfuncs,
    int func,
    int userData,
    int destroy,
  );
  external void hb_paint_funcs_set_pop_transform_func(
    int pfuncs,
    int func,
    int userData,
    int destroy,
  );
  external void hb_paint_funcs_set_color_glyph_func(
    int pfuncs,
    int func,
    int userData,
    int destroy,
  );
  external void hb_paint_funcs_set_push_clip_glyph_func(
    int pfuncs,
    int func,
    int userData,
    int destroy,
  );
  external void hb_paint_funcs_set_push_clip_rectangle_func(
    int pfuncs,
    int func,
    int userData,
    int destroy,
  );
  external void hb_paint_funcs_set_pop_clip_func(
    int pfuncs,
    int func,
    int userData,
    int destroy,
  );
  external void hb_paint_funcs_set_color_func(
    int pfuncs,
    int func,
    int userData,
    int destroy,
  );
  external void hb_paint_funcs_set_linear_gradient_func(
    int pfuncs,
    int func,
    int userData,
    int destroy,
  );
  external void hb_paint_funcs_set_radial_gradient_func(
    int pfuncs,
    int func,
    int userData,
    int destroy,
  );
  external void hb_paint_funcs_set_sweep_gradient_func(
    int pfuncs,
    int func,
    int userData,
    int destroy,
  );
  external void hb_paint_funcs_set_push_group_func(
    int pfuncs,
    int func,
    int userData,
    int destroy,
  );
  external void hb_paint_funcs_set_pop_group_func(
    int pfuncs,
    int func,
    int userData,
    int destroy,
  );
  external int hb_color_line_get_color_stops(
    int colorLine,
    int start,
    int countPtr,
    int stopsPtr,
  );
  external int hb_color_line_get_extend(int colorLine);

  external int hb_ot_layout_get_ligature_carets(
    int font,
    int direction,
    int glyph,
    int startOffset,
    int caretCountPtr,
    int caretArrayPtr,
  );
}

const int _hbMemoryModeReadonly = 1;
const int _hbClusterLevelMonotoneGraphemes = 0;
const Duration _wasmLoadTimeout = Duration(seconds: 15);

final class _HarfBuzzWasmRuntime {
  _HarfBuzzWasmRuntime._(this.exports) {
    _drawFuncs = exports.hb_draw_funcs_create();
    _registerDrawFuncs();
    _paintFuncs = exports.hb_paint_funcs_create();
    _registerPaintFuncs();
  }

  static Future<_HarfBuzzWasmRuntime>? _singletonFuture;

  static Future<_HarfBuzzWasmRuntime> instance() {
    final existing = _singletonFuture;
    if (existing != null) {
      return existing;
    }
    final future = _initialize();
    _singletonFuture = future;
    return future.catchError((Object error, StackTrace stackTrace) {
      if (identical(_singletonFuture, future)) {
        _singletonFuture = null;
      }
      Error.throwWithStackTrace(error, stackTrace);
    });
  }

  final _JsHbExports exports;
  late final int _drawFuncs;
  late final int _paintFuncs;

  // Synchronous per-call delegates (JS/Wasm execution is single-threaded).
  SlugOutlineBuilder? activeOutline;
  SlugColrV1PaintCollector? activePaint;

  int get drawFuncs => _drawFuncs;
  int get paintFuncs => _paintFuncs;

  // Always read fresh typed views from memory.buffer because malloc/grow can
  // detach prior ArrayBuffer views.
  ByteBuffer get _buffer => exports.memory.buffer.toDart;
  Uint8List get heapU8 => _buffer.asUint8List();
  Int32List get heapI32 => _buffer.asInt32List();
  Uint32List get heapU32 => _buffer.asUint32List();
  Float32List get heapF32 => _buffer.asFloat32List();

  static Future<_HarfBuzzWasmRuntime> _initialize() async {
    final wasmBuffer = await _fetchHarfBuzzWasm();
    late _JsWasmMemory memory;

    void onProcExit(int code) {
      throw StateError('harfbuzz.wasm exited with code $code');
    }

    void onAbort() {
      throw StateError('harfbuzz.wasm aborted.');
    }

    final wasi = JSObject();
    wasi['proc_exit'] = onProcExit.toJS;

    final env = JSObject();
    env['_emscripten_runtime_keepalive_clear'] = (() {}).toJS;
    env['_abort_js'] = onAbort.toJS;
    env['_setitimer_js'] = ((int _, double _) => 0).toJS;
    env['emscripten_resize_heap'] = ((int requestedSize) {
      final oldSize = memory.buffer.toDart.lengthInBytes;
      final needed = requestedSize - oldSize;
      if (needed <= 0) {
        return 1;
      }
      final pages = (needed + 65535) ~/ 65536;
      try {
        memory.grow(pages);
        return 1;
      } catch (_) {
        return 0;
      }
    }).toJS;

    final imports = JSObject();
    imports['wasi_snapshot_preview1'] = wasi;
    imports['env'] = env;

    final result = await _wasmInstantiateBuffer(wasmBuffer, imports).toDart
        .timeout(
          _wasmLoadTimeout,
          onTimeout: () => throw TimeoutException(
            'Timed out after ${_wasmLoadTimeout.inSeconds}s during '
            'WebAssembly.instantiate(harfbuzz.wasm)',
            _wasmLoadTimeout,
          ),
        );
    final exports = result.instance.exports as _JsHbExports;
    memory = exports.memory;
    exports.wasmCallCtors();
    return _HarfBuzzWasmRuntime._(exports);
  }

  static Future<JSArrayBuffer> _fetchHarfBuzzWasm() async {
    final candidates = _candidateWasmUrls();
    final errors = <String>[];
    for (final url in candidates) {
      final controller = web.AbortController();
      try {
        final response = await web.window
            .fetch(url.toJS, web.RequestInit(signal: controller.signal))
            .toDart
            .timeout(
              _wasmLoadTimeout,
              onTimeout: () {
                controller.abort();
                throw TimeoutException(
                  'Timed out after ${_wasmLoadTimeout.inSeconds}s during fetch '
                  'for harfbuzz.wasm ($url)',
                  _wasmLoadTimeout,
                );
              },
            );
        if (response.ok) {
          final buf = await response.arrayBuffer().toDart.timeout(
            _wasmLoadTimeout,
            onTimeout: () {
              controller.abort();
              throw TimeoutException(
                'Timed out after ${_wasmLoadTimeout.inSeconds}s during '
                'arrayBuffer() for harfbuzz.wasm ($url)',
                _wasmLoadTimeout,
              );
            },
          );
          final header = buf.toDart.asUint8List();
          // Verify Wasm magic header: \0asm
          if (header.length >= 4 &&
              header[0] == 0x00 &&
              header[1] == 0x61 &&
              header[2] == 0x73 &&
              header[3] == 0x6D) {
            return buf;
          }
          errors.add('$url -> non-wasm payload (${header.length} bytes)');
        } else {
          errors.add('$url -> HTTP ${response.status}');
        }
      } catch (e) {
        errors.add('$url -> $e');
      }
    }
    throw StateError(
      'Unable to fetch harfbuzz.wasm from any candidate URL:\n'
      '${errors.join('\n')}',
    );
  }

  static List<String> _candidateWasmUrls() {
    final href = web.window.location.href;
    final origin = web.window.location.origin;
    final pathname = web.window.location.pathname;
    final urls = <String>[];
    final seen = <String>{};

    void addUrl(String candidate) {
      if (seen.add(candidate)) {
        urls.add(candidate);
      }
    }

    // Handle `dart test -p chrome` paths such as `/<token>/test/foo_test.html`.
    final testIdx = pathname.indexOf('/test/');
    if (testIdx >= 0) {
      final prefix = pathname.substring(0, testIdx);
      addUrl('$origin$prefix/packages/slug_font/src/wasm/harfbuzz.wasm');
    }

    for (final rel in const [
      'packages/slug_font/src/wasm/harfbuzz.wasm',
      '../packages/slug_font/src/wasm/harfbuzz.wasm',
      'assets/packages/slug_font/src/wasm/harfbuzz.wasm',
      'assets/packages/flutter_slug/assets/wasm/harfbuzz.wasm',
      'assets/packages/flutter_slug/harfbuzz/harfbuzz.wasm',
      'assets/assets/wasm/harfbuzz.wasm',
      'harfbuzz/harfbuzz.wasm',
    ]) {
      addUrl(web.URL(rel, href).href);
    }
    addUrl('$origin/packages/slug_font/src/wasm/harfbuzz.wasm');
    addUrl('$origin/assets/packages/slug_font/src/wasm/harfbuzz.wasm');
    addUrl('$origin/assets/packages/flutter_slug/assets/wasm/harfbuzz.wasm');
    return urls;
  }

  /// Wraps a JS function in a tiny typed Wasm trampoline and inserts it into
  /// `__indirect_function_table`, returning its function-table index.
  int _addTableFunction(JSFunction jsFunc, String sig) {
    List<int> ulebWithLen(List<int> data) {
      final n = data.length;
      return [
        (n & 0x7F) | (n >= 0x80 ? 0x80 : 0),
        if (n >= 0x80) n >> 7,
        ...data,
      ];
    }

    int typeCode(int charCode) => switch (charCode) {
      0x69 => 0x7F, // 'i' -> i32
      0x66 => 0x7D, // 'f' -> f32
      0x64 => 0x7C, // 'd' -> f64
      _ => throw ArgumentError('Unsupported Wasm signature char: $charCode'),
    };

    final paramTypes = [
      for (var i = 1; i < sig.length; i++) typeCode(sig.codeUnitAt(i)),
    ];
    final retTypes = sig.codeUnitAt(0) == 0x76 /* 'v' */
        ? const <int>[]
        : [typeCode(sig.codeUnitAt(0))];

    final typeSectionBody = [
      1, // 1 function type
      0x60, // func
      ...ulebWithLen(paramTypes),
      ...ulebWithLen(retTypes),
    ];

    final bytes = Uint8List.fromList([
      0x00, 0x61, 0x73, 0x6D, // \0asm
      0x01, 0x00, 0x00, 0x00, // version 1
      0x01, // type section
      ...ulebWithLen(typeSectionBody),
      0x02, 0x07, 0x01, 0x01, 0x65, 0x01, 0x66, 0x00, 0x00, // import e.f
      0x07, 0x05, 0x01, 0x01, 0x66, 0x00, 0x00, // export f
    ]);

    final env = JSObject();
    env['f'] = jsFunc;
    final imports = JSObject();
    imports['e'] = env;

    final module = _JsWasmModule(bytes.toJS);
    final instance = _JsWasmInstance(module, imports);
    final wrapped = instance.exports['f'];

    final table = exports.indirectFunctionTable;
    final index = table.grow(1);
    table.set(index, wrapped);
    return index;
  }

  void _registerDrawFuncs() {
    final moveTo = _addTableFunction(
      ((int _, int _, int _, double toX, double toY, int _) {
        activeOutline?.moveTo(toX, toY);
      }).toJS,
      'viiiffi',
    );
    final lineTo = _addTableFunction(
      ((int _, int _, int _, double toX, double toY, int _) {
        activeOutline?.lineTo(toX, toY);
      }).toJS,
      'viiiffi',
    );
    final quadTo = _addTableFunction(
      ((
            int _,
            int _,
            int _,
            double cx,
            double cy,
            double toX,
            double toY,
            int _,
          ) {
            activeOutline?.quadraticTo(cx, cy, toX, toY);
          })
          .toJS,
      'viiiffffi',
    );
    final cubicTo = _addTableFunction(
      ((
            int _,
            int _,
            int _,
            double c1x,
            double c1y,
            double c2x,
            double c2y,
            double toX,
            double toY,
            int _,
          ) {
            activeOutline?.cubicTo(c1x, c1y, c2x, c2y, toX, toY);
          })
          .toJS,
      'viiiffffffi',
    );
    final closePath = _addTableFunction(
      ((int _, int _, int _, int _) {
        activeOutline?.closePath();
      }).toJS,
      'viiii',
    );

    exports.hb_draw_funcs_set_move_to_func(_drawFuncs, moveTo, 0, 0);
    exports.hb_draw_funcs_set_line_to_func(_drawFuncs, lineTo, 0, 0);
    exports.hb_draw_funcs_set_quadratic_to_func(_drawFuncs, quadTo, 0, 0);
    exports.hb_draw_funcs_set_cubic_to_func(_drawFuncs, cubicTo, 0, 0);
    exports.hb_draw_funcs_set_close_path_func(_drawFuncs, closePath, 0, 0);
  }

  void _registerPaintFuncs() {
    final pushTransform = _addTableFunction(
      ((
            int _,
            int _,
            double xx,
            double yx,
            double xy,
            double yy,
            double dx,
            double dy,
            int _,
          ) {
            activePaint?.pushTransform(xx, yx, xy, yy, dx, dy);
          })
          .toJS,
      'viiffffffi',
    );
    final popTransform = _addTableFunction(
      ((int _, int _, int _) {
        activePaint?.popTransform();
      }).toJS,
      'viii',
    );
    final colorGlyph = _addTableFunction(
      ((int _, int _, int _, int _, int _) => 0).toJS,
      'iiiiii',
    );
    final pushClipGlyph = _addTableFunction(
      ((int _, int _, int glyph, int _, int _) {
        activePaint?.pushClipGlyph(glyph);
      }).toJS,
      'viiiii',
    );
    final pushClipRect = _addTableFunction(
      ((int _, int _, double _, double _, double _, double _, int _) {
        activePaint?.pushClipRectangle();
      }).toJS,
      'viiffffi',
    );
    final popClip = _addTableFunction(
      ((int _, int _, int _) {
        activePaint?.popClip();
      }).toJS,
      'viii',
    );
    final paintColor = _addTableFunction(
      ((int _, int _, int isForeground, int color, int _) {
        activePaint?.paintColor(
          isForeground: isForeground != 0,
          hbColor: color & 0xFFFFFFFF,
        );
      }).toJS,
      'viiiii',
    );
    final linearGrad = _addTableFunction(
      ((
            int _,
            int _,
            int colorLine,
            double x0,
            double y0,
            double x1,
            double y1,
            double x2,
            double y2,
            int _,
          ) {
            final collector = activePaint;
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
                exports.hb_color_line_get_extend(colorLine),
              ),
            );
          })
          .toJS,
      'viiiffffffi',
    );
    final radialGrad = _addTableFunction(
      ((
            int _,
            int _,
            int colorLine,
            double x0,
            double y0,
            double r0,
            double x1,
            double y1,
            double r1,
            int _,
          ) {
            final collector = activePaint;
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
                exports.hb_color_line_get_extend(colorLine),
              ),
            );
          })
          .toJS,
      'viiiffffffi',
    );
    final sweepGrad = _addTableFunction(
      ((
            int _,
            int _,
            int colorLine,
            double x0,
            double y0,
            double startAngle,
            double endAngle,
            int _,
          ) {
            final collector = activePaint;
            if (collector == null) return;
            collector.paintSweepGradient(
              x0: x0,
              y0: y0,
              startAngleRadians: startAngle,
              endAngleRadians: endAngle,
              stops: _readColorStops(colorLine),
              extend: gradientExtendFromHbInt(
                exports.hb_color_line_get_extend(colorLine),
              ),
            );
          })
          .toJS,
      'viiiffffi',
    );
    final pushGroup = _addTableFunction(
      ((int _, int _, int _) {
        activePaint?.pushGroup();
      }).toJS,
      'viii',
    );
    final popGroup = _addTableFunction(
      ((int _, int _, int mode, int _) {
        activePaint?.popGroup(mode);
      }).toJS,
      'viiii',
    );

    exports.hb_paint_funcs_set_push_transform_func(
      _paintFuncs,
      pushTransform,
      0,
      0,
    );
    exports.hb_paint_funcs_set_pop_transform_func(
      _paintFuncs,
      popTransform,
      0,
      0,
    );
    exports.hb_paint_funcs_set_color_glyph_func(_paintFuncs, colorGlyph, 0, 0);
    exports.hb_paint_funcs_set_push_clip_glyph_func(
      _paintFuncs,
      pushClipGlyph,
      0,
      0,
    );
    exports.hb_paint_funcs_set_push_clip_rectangle_func(
      _paintFuncs,
      pushClipRect,
      0,
      0,
    );
    exports.hb_paint_funcs_set_pop_clip_func(_paintFuncs, popClip, 0, 0);
    exports.hb_paint_funcs_set_color_func(_paintFuncs, paintColor, 0, 0);
    exports.hb_paint_funcs_set_linear_gradient_func(
      _paintFuncs,
      linearGrad,
      0,
      0,
    );
    exports.hb_paint_funcs_set_radial_gradient_func(
      _paintFuncs,
      radialGrad,
      0,
      0,
    );
    exports.hb_paint_funcs_set_sweep_gradient_func(
      _paintFuncs,
      sweepGrad,
      0,
      0,
    );
    exports.hb_paint_funcs_set_push_group_func(_paintFuncs, pushGroup, 0, 0);
    exports.hb_paint_funcs_set_pop_group_func(_paintFuncs, popGroup, 0, 0);
  }

  List<SlugColorStop> _readColorStops(int colorLine) {
    final total = exports.hb_color_line_get_color_stops(colorLine, 0, 0, 0);
    if (total == 0) {
      return const [];
    }
    final countPtr = exports.malloc(4);
    // hb_color_stop_t: float offset (4) + hb_bool_t is_foreground (4) + hb_color_t color (4) = 12 bytes
    final stopsPtr = exports.malloc(total * 12);
    try {
      heapU32[countPtr >> 2] = total;
      exports.hb_color_line_get_color_stops(colorLine, 0, countPtr, stopsPtr);
      final count = heapU32[countPtr >> 2];
      final f32 = heapF32;
      final u32 = heapU32;
      final baseWord = stopsPtr >> 2;
      return List<SlugColorStop>.generate(count, (i) {
        final w = baseWord + i * 3;
        final offset = f32[w];
        final rawColor = u32[w + 2];
        final rgba = unpackHbColor(rawColor);
        return SlugColorStop(
          offset: offset,
          color: rgba,
          alpha: rgba.a / 255.0,
        );
      }, growable: false);
    } finally {
      exports.free(stopsPtr);
      exports.free(countPtr);
    }
  }
}

final class _SharedWasmFace {
  _SharedWasmFace({
    required this.runtime,
    required this.dataPtr,
    required this.blobPtr,
    required this.facePtr,
    required this.upem,
    required this.hasPaint,
    required this.hasLayers,
    required this.hasPng,
  });

  final _HarfBuzzWasmRuntime runtime;
  final int dataPtr;
  final int blobPtr;
  final int facePtr;
  final int upem;
  final bool hasPaint;
  final bool hasLayers;
  final bool hasPng;

  int _refCount = 1;

  void retain() {
    if (_refCount <= 0) {
      throw StateError('Cannot retain a disposed Wasm HarfBuzz face.');
    }
    _refCount++;
  }

  void release() {
    _refCount--;
    if (_refCount == 0) {
      final ex = runtime.exports;
      ex.hb_face_destroy(facePtr);
      ex.hb_blob_destroy(blobPtr);
      ex.free(dataPtr);
    }
  }
}

final class _SlugHarfBuzzWasmFace implements SlugLigatureCaretFace {
  _SlugHarfBuzzWasmFace._({
    required this.faceId,
    required _SharedWasmFace shared,
    required int fontPtr,
    required this.metrics,
    required List<SlugFontVariation> variations,
  }) : _shared = shared,
       _runtime = shared.runtime,
       _fontPtr = fontPtr,
       _invUpem = 1.0 / shared.upem,
       variations = List<SlugFontVariation>.unmodifiable(variations) {
    _bufferPtr = _runtime.exports.hb_buffer_create();
  }

  factory _SlugHarfBuzzWasmFace.fromBytes(
    _HarfBuzzWasmRuntime runtime,
    Uint8List bytes, {
    List<SlugFontVariation> variations = const [],
  }) {
    final ex = runtime.exports;
    final dataPtr = ex.malloc(bytes.length);
    if (dataPtr == 0) {
      throw StateError('HarfBuzz Wasm malloc failed for font buffer.');
    }
    runtime.heapU8.setRange(dataPtr, dataPtr + bytes.length, bytes);

    final blobPtr = ex.hb_blob_create(
      dataPtr,
      bytes.length,
      _hbMemoryModeReadonly,
      0,
      0,
    );
    if (blobPtr == 0) {
      ex.free(dataPtr);
      throw StateError('HarfBuzz Wasm failed to create blob from font bytes.');
    }

    final facePtr = ex.hb_face_create(blobPtr, 0);
    if (facePtr == 0) {
      ex.hb_blob_destroy(blobPtr);
      ex.free(dataPtr);
      throw StateError('HarfBuzz Wasm failed to create face from blob.');
    }

    final upem = ex.hb_face_get_upem(facePtr);
    if (upem <= 0) {
      ex.hb_face_destroy(facePtr);
      ex.hb_blob_destroy(blobPtr);
      ex.free(dataPtr);
      throw StateError('Invalid font UPEM: $upem');
    }

    final shared = _SharedWasmFace(
      runtime: runtime,
      dataPtr: dataPtr,
      blobPtr: blobPtr,
      facePtr: facePtr,
      upem: upem,
      hasPaint: ex.hb_ot_color_has_paint(facePtr) != 0,
      hasLayers: ex.hb_ot_color_has_layers(facePtr) != 0,
      hasPng: ex.hb_ot_color_has_png(facePtr) != 0,
    );

    try {
      return _createForShared(shared, variations: variations);
    } catch (_) {
      shared.release();
      rethrow;
    }
  }

  static _SlugHarfBuzzWasmFace _createForShared(
    _SharedWasmFace shared, {
    required List<SlugFontVariation> variations,
  }) {
    final runtime = shared.runtime;
    final ex = runtime.exports;
    final fontPtr = ex.hb_font_create(shared.facePtr);
    if (fontPtr == 0) {
      throw StateError('HarfBuzz Wasm failed to create font from face.');
    }
    try {
      ex.hb_font_set_scale(fontPtr, shared.upem, shared.upem);

      if (variations.isNotEmpty) {
        // hb_variation_t: uint32 tag (4 bytes) + float value (4 bytes) = 8 bytes.
        final varsPtr = ex.malloc(variations.length * 8);
        if (varsPtr == 0) {
          throw StateError('HarfBuzz Wasm malloc failed for variations.');
        }
        try {
          final u32 = runtime.heapU32;
          final f32 = runtime.heapF32;
          final baseWord = varsPtr >> 2;
          for (var i = 0; i < variations.length; i++) {
            final v = variations[i];
            u32[baseWord + i * 2] = v.tag.hbTag;
            f32[baseWord + i * 2 + 1] = v.value;
          }
          ex.hb_font_set_variations(fontPtr, varsPtr, variations.length);
        } finally {
          ex.free(varsPtr);
        }
      }

      final invUpem = 1.0 / shared.upem;
      var ascender = 0.85;
      var descender = -0.25;
      var lineGap = 0.1;
      final extPtr = ex.malloc(48);
      if (extPtr != 0) {
        try {
          if (ex.hb_font_get_h_extents(fontPtr, extPtr) != 0) {
            final i32 = runtime.heapI32;
            final base = extPtr >> 2;
            ascender = i32[base] * invUpem;
            descender = i32[base + 1] * invUpem;
            lineGap = i32[base + 2] * invUpem;
          }
        } finally {
          ex.free(extPtr);
        }
      }

      final faceId = allocateSlugFaceId();
      return _SlugHarfBuzzWasmFace._(
        faceId: faceId,
        shared: shared,
        fontPtr: fontPtr,
        metrics: SlugFontMetrics(
          upem: shared.upem,
          ascender: ascender,
          descender: descender,
          lineGap: lineGap,
        ),
        variations: variations,
      );
    } catch (_) {
      ex.hb_font_destroy(fontPtr);
      rethrow;
    }
  }

  @override
  final int faceId;

  @override
  final SlugFontMetrics metrics;

  @override
  final List<SlugFontVariation> variations;

  final _SharedWasmFace _shared;
  final _HarfBuzzWasmRuntime _runtime;
  final int _fontPtr;
  final double _invUpem;
  late final int _bufferPtr;

  final Map<int, SlugGlyphOutline> _outlineCache = {};
  final Map<int, List<SlugRgbaColor>> _paletteCache = {};
  bool _disposed = false;

  @override
  bool hasGlyph(int rune, {int? variationSelector}) {
    _checkNotDisposed();
    if (rune < 0 || rune > 0x10FFFF) {
      return false;
    }
    final ex = _runtime.exports;
    final glyphPtr = ex.malloc(4);
    try {
      final ok = variationSelector != null
          ? ex.hb_font_get_variation_glyph(
              _fontPtr,
              rune,
              variationSelector,
              glyphPtr,
            )
          : ex.hb_font_get_nominal_glyph(_fontPtr, rune, glyphPtr);
      return ok != 0 && _runtime.heapU32[glyphPtr >> 2] != 0;
    } finally {
      ex.free(glyphPtr);
    }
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

    final ex = _runtime.exports;
    ex.hb_buffer_clear_contents(_bufferPtr);
    ex.hb_buffer_set_cluster_level(
      _bufferPtr,
      _hbClusterLevelMonotoneGraphemes,
    );

    final textPtr = ex.malloc(utf8Bytes.length);
    if (textPtr == 0) {
      throw StateError('HarfBuzz Wasm malloc failed for UTF-8 text.');
    }
    var featuresPtr = 0;
    try {
      _runtime.heapU8.setRange(textPtr, textPtr + utf8Bytes.length, utf8Bytes);
      ex.hb_buffer_add_utf8(
        _bufferPtr,
        textPtr,
        utf8Bytes.length,
        0,
        utf8Bytes.length,
      );

      if (options.direction != .auto) {
        ex.hb_buffer_set_direction(
          _bufferPtr,
          directionToHbInt(options.direction),
        );
      }
      if (options.script case final scriptTag?) {
        final ascii = scriptTag.toAscii();
        final sPtr = ex.malloc(4);
        try {
          final u8 = _runtime.heapU8;
          for (var i = 0; i < 4; i++) {
            u8[sPtr + i] = ascii.codeUnitAt(i);
          }
          final hbScript = ex.hb_script_from_string(sPtr, 4);
          ex.hb_buffer_set_script(_bufferPtr, hbScript);
        } finally {
          ex.free(sPtr);
        }
      }
      if (options.language case final lang? when lang.isNotEmpty) {
        final langBytes = encodeUtf8WithClusterMaps(lang).utf8Bytes;
        final lPtr = ex.malloc(langBytes.length);
        try {
          _runtime.heapU8.setRange(lPtr, lPtr + langBytes.length, langBytes);
          final hbLang = ex.hb_language_from_string(lPtr, langBytes.length);
          ex.hb_buffer_set_language(_bufferPtr, hbLang);
        } finally {
          ex.free(lPtr);
        }
      }

      ex.hb_buffer_guess_segment_properties(_bufferPtr);

      final compiledFeatures = options.features.toOpenTypeFeatures();
      if (compiledFeatures.isNotEmpty) {
        // hb_feature_t: 4 uint32 words (16 bytes).
        featuresPtr = ex.malloc(compiledFeatures.length * 16);
        final u32 = _runtime.heapU32;
        final baseWord = featuresPtr >> 2;
        for (var i = 0; i < compiledFeatures.length; i++) {
          final f = compiledFeatures[i];
          final w = baseWord + i * 4;
          u32[w] = f.tag.hbTag;
          u32[w + 1] = f.value;
          u32[w + 2] = mapFeatureBoundaryToUtf8(f.start, utf16ToUtf8);
          u32[w + 3] = mapFeatureBoundaryToUtf8(f.end, utf16ToUtf8);
        }
      }

      ex.hb_shape(_fontPtr, _bufferPtr, featuresPtr, compiledFeatures.length);
    } finally {
      if (featuresPtr != 0) {
        ex.free(featuresPtr);
      }
      ex.free(textPtr);
    }

    final count = ex.hb_buffer_get_length(_bufferPtr);
    if (count == 0) {
      return const [];
    }

    final infoWord = ex.hb_buffer_get_glyph_infos(_bufferPtr, 0) >> 2;
    final posWord = ex.hb_buffer_get_glyph_positions(_bufferPtr, 0) >> 2;
    final u32 = _runtime.heapU32;
    final i32 = _runtime.heapI32;

    // Each hb_glyph_info_t and hb_glyph_position_t is 5 words (20 bytes).
    return List<SlugShapedGlyph>.generate(count, (i) {
      final iw = infoWord + i * 5;
      final pw = posWord + i * 5;
      return SlugShapedGlyph(
        glyphId: u32[iw],
        cluster: mapUtf8ClusterToUtf16(u32[iw + 2], utf8ToUtf16),
        xAdvance: i32[pw] * _invUpem,
        yAdvance: i32[pw + 1] * _invUpem,
        xOffset: i32[pw + 2] * _invUpem,
        yOffset: i32[pw + 3] * _invUpem,
      );
    }, growable: false);
  }

  @override
  SlugGlyphOutline extractOutline(int glyphId) {
    _checkNotDisposed();
    final cached = _outlineCache[glyphId];
    if (cached != null) {
      return cached;
    }

    final builder = SlugOutlineBuilder(_invUpem);
    _runtime.activeOutline = builder;
    try {
      _runtime.exports.hb_font_draw_glyph(
        _fontPtr,
        glyphId,
        _runtime.drawFuncs,
        0,
      );
    } finally {
      _runtime.activeOutline = null;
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
    final ex = _runtime.exports;
    if (_shared.hasPaint &&
        ex.hb_ot_color_glyph_has_paint(_shared.facePtr, glyphId) != 0) {
      return .colrV1PaintGraph;
    }
    if (_shared.hasLayers) {
      final total = ex.hb_ot_color_glyph_get_layers(
        _shared.facePtr,
        glyphId,
        0,
        0,
        0,
      );
      if (total > 0) {
        return .colrV0Layers;
      }
    }
    if (_shared.hasPng) {
      final blob = ex.hb_ot_color_glyph_reference_png(_fontPtr, glyphId);
      if (blob != 0) {
        final len = ex.hb_blob_get_length(blob);
        ex.hb_blob_destroy(blob);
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
    final ex = _runtime.exports;
    final hbDir = direction == .auto ? 4 : directionToHbInt(direction);
    final total = ex.hb_ot_layout_get_ligature_carets(
      _fontPtr,
      hbDir,
      glyphId,
      0,
      0,
      0,
    );
    if (total == 0) {
      return const [];
    }
    final countPtr = ex.malloc(4);
    final caretsPtr = ex.malloc(total * 4);
    try {
      _runtime.heapU32[countPtr >> 2] = total;
      ex.hb_ot_layout_get_ligature_carets(
        _fontPtr,
        hbDir,
        glyphId,
        0,
        countPtr,
        caretsPtr,
      );
      final count = _runtime.heapU32[countPtr >> 2];
      final i32 = _runtime.heapI32;
      final base = caretsPtr >> 2;
      return List<double>.generate(
        count,
        (i) => i32[base + i] * _invUpem,
        growable: false,
      );
    } finally {
      ex.free(caretsPtr);
      ex.free(countPtr);
    }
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
    final ex = _runtime.exports;
    ex.hb_buffer_destroy(_bufferPtr);
    ex.hb_font_destroy(_fontPtr);
    _shared.release();
  }

  SlugColrV0Glyph? _extractColrV0(int glyphId, int paletteIndex) {
    final palette = _getPalette(paletteIndex);
    final ex = _runtime.exports;
    final total = ex.hb_ot_color_glyph_get_layers(
      _shared.facePtr,
      glyphId,
      0,
      0,
      0,
    );
    if (total == 0) {
      return null;
    }
    final countPtr = ex.malloc(4);
    // hb_ot_color_layer_t: uint32 glyph + uint32 color_index = 8 bytes.
    final layersPtr = ex.malloc(total * 8);
    try {
      _runtime.heapU32[countPtr >> 2] = total;
      ex.hb_ot_color_glyph_get_layers(
        _shared.facePtr,
        glyphId,
        0,
        countPtr,
        layersPtr,
      );
      final count = _runtime.heapU32[countPtr >> 2];
      final u32 = _runtime.heapU32;
      final base = layersPtr >> 2;
      final layers = <SlugColorLayer>[];
      for (var i = 0; i < count; i++) {
        final layerGid = u32[base + i * 2];
        final colorIndex = u32[base + i * 2 + 1];
        final layerKey = SlugGlyphKey(faceId, layerGid);
        if (colorIndex == 0xFFFF || colorIndex >= palette.length) {
          layers.add(
            SlugColorLayer(glyphKey: layerKey, useForegroundColor: true),
          );
        } else {
          layers.add(
            SlugColorLayer(glyphKey: layerKey, color: palette[colorIndex]),
          );
        }
      }
      return SlugColrV0Glyph(
        baseKey: SlugGlyphKey(faceId, glyphId),
        layers: layers,
      );
    } finally {
      ex.free(layersPtr);
      ex.free(countPtr);
    }
  }

  List<SlugRgbaColor> _getPalette(int paletteIndex) {
    final cached = _paletteCache[paletteIndex];
    if (cached != null) {
      return cached;
    }
    final ex = _runtime.exports;
    final total = ex.hb_ot_color_palette_get_colors(
      _shared.facePtr,
      paletteIndex,
      0,
      0,
      0,
    );
    if (total == 0) {
      _paletteCache[paletteIndex] = const [];
      return const [];
    }
    final countPtr = ex.malloc(4);
    final colorsPtr = ex.malloc(total * 4);
    try {
      _runtime.heapU32[countPtr >> 2] = total;
      ex.hb_ot_color_palette_get_colors(
        _shared.facePtr,
        paletteIndex,
        0,
        countPtr,
        colorsPtr,
      );
      final count = _runtime.heapU32[countPtr >> 2];
      final u32 = _runtime.heapU32;
      final base = colorsPtr >> 2;
      final colors = List<SlugRgbaColor>.generate(
        count,
        (i) => unpackHbColor(u32[base + i]),
        growable: false,
      );
      _paletteCache[paletteIndex] = colors;
      return colors;
    } finally {
      ex.free(colorsPtr);
      ex.free(countPtr);
    }
  }

  SlugColrV1Glyph? _extractColrV1(int glyphId, int paletteIndex) {
    final collector = SlugColrV1PaintCollector(
      faceId: faceId,
      baseGlyphId: glyphId,
      invUpem: _invUpem,
    );
    _runtime.activePaint = collector;
    try {
      _runtime.exports.hb_font_paint_glyph(
        _fontPtr,
        glyphId,
        _runtime.paintFuncs,
        0,
        paletteIndex,
        kHbOpaqueBlackColor,
      );
    } finally {
      _runtime.activePaint = null;
    }
    return collector.build();
  }

  SlugBitmapGlyph? _extractBitmapPng(int glyphId) {
    final ex = _runtime.exports;
    final blob = ex.hb_ot_color_glyph_reference_png(_fontPtr, glyphId);
    if (blob == 0) {
      return null;
    }
    final lenPtr = ex.malloc(4);
    final extPtr = ex.malloc(16);
    try {
      final dataPtr = ex.hb_blob_get_data(blob, lenPtr);
      final length = _runtime.heapU32[lenPtr >> 2];
      if (dataPtr == 0 || length == 0) {
        return null;
      }
      final bytes = _runtime.heapU8.sublist(dataPtr, dataPtr + length);
      final dims = parsePngDimensions(bytes);
      if (dims == null) {
        return null;
      }
      var bearingX = 0.0;
      var bearingY = metrics.ascender;
      if (ex.hb_font_get_glyph_extents(_fontPtr, glyphId, extPtr) != 0) {
        final i32 = _runtime.heapI32;
        final base = extPtr >> 2;
        bearingX = i32[base] * _invUpem;
        bearingY = i32[base + 1] * _invUpem;
      }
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
      ex.free(extPtr);
      ex.free(lenPtr);
      ex.hb_blob_destroy(blob);
    }
  }

  void _checkNotDisposed() {
    if (_disposed) {
      throw StateError('SlugFontFace(faceId: $faceId) has been disposed.');
    }
  }
}
