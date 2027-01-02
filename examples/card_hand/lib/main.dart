import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_slug/flutter_slug.dart';
import 'package:slug_font/slug_font.dart';
import 'package:slug_test_fonts/slug_test_fonts.dart';

import 'src/card_deck.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  registerCardLicenses();
  runApp(const CardHandApp());
}

/// Top-level app showcasing 255-layer monotonic 8-bit hardware stencil culling.
final class CardHandApp extends StatelessWidget {
  const CardHandApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Card Hand — flutter_slug',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(useMaterial3: true).copyWith(
        scaffoldBackgroundColor: const Color(0xFF0E1A16),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFF34D399),
          secondary: Color(0xFFFBBF24),
          surface: Color(0xFF132620),
        ),
      ),
      home: const CardHandScreen(),
    );
  }
}

/// Interactive fanned 3D Balatro-style opaque card hand rendered in one pass.
final class CardHandScreen extends StatefulWidget {
  const CardHandScreen({super.key});

  @override
  State<CardHandScreen> createState() => _CardHandScreenState();
}

final class _CardHandScreenState extends State<CardHandScreen>
    with SingleTickerProviderStateMixin {
  final SlugTelemetryController _telemetry = SlugTelemetryController()
    ..startCapture();
  final ValueNotifier<double> _timeSec = ValueNotifier<double>(0.0);
  late final Ticker _ticker;

  SlugEngine? _engine;
  CardDeckController? _deck;
  Object? _gpuError;
  Object? _loadError;
  final List<SlugFontFace> _ownedFaces = [];

  int _cardCount = 12;
  double _zoom = 1.0;
  bool _showOverdraw = false;
  int? _hoveredCard;
  int? _selectedCard;
  Offset _pointerNorm = Offset.zero;
  Size _stageSize = const Size(1280.0, 720.0);

  @override
  void initState() {
    super.initState();
    registerCardLicenses();
    _ticker = createTicker((d) => _timeSec.value = d.inMicroseconds / 1e6)
      ..start();
    unawaited(_initialize());
  }

  Future<SlugFontFace> _loadFace(String fileName) async {
    final data = await rootBundle.load(SlugTestFonts.assetPath(fileName));
    return SlugFontFace.loadFromBytes(
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
    );
  }

  Future<void> _initialize() async {
    SlugEngine? engine;
    Object? gpuError;
    try {
      engine = await SlugEngine.create(
        tuning: const SlugTuning(
          renderPolicy: .alwaysLiveVector,
          maxCachedMeshes: 32,
        ),
      );
    } on Object catch (error, stackTrace) {
      gpuError = error;
      debugPrint('[card_hand] SlugEngine.create failed: $error\n$stackTrace');
    }

    try {
      final serif = await _loadFace(SlugTestFonts.ebGaramond);
      final serifBold = serif.withVariations(const [
        SlugFontVariation.weight(700),
      ]);
      final code = await _loadFace(SlugTestFonts.firaCode);
      final colrV1 = await _loadFace(SlugTestFonts.notoColrV1);
      final colrV0 = await _loadFace(SlugTestFonts.twemojiColrV0);

      if (!mounted) {
        engine?.dispose();
        for (final f in [serif, serifBold, code, colrV1, colrV0]) {
          f.dispose();
        }
        return;
      }

      final deck = CardDeckController(
        serifRegular: serif,
        serifBold: serifBold,
        codeFace: code,
        colrV1: colrV1,
        colrV0: colrV0,
      );
      if (engine != null) {
        deck.prewarmAll(engine);
      }

      _ownedFaces.addAll([serif, serifBold, code, colrV1, colrV0]);
      setState(() {
        _engine = engine;
        _gpuError = gpuError;
        _deck = deck;
      });
    } on Object catch (error, stackTrace) {
      engine?.dispose();
      debugPrint('[card_hand] Initialization failed: $error\n$stackTrace');
      if (mounted) {
        setState(() => _loadError = error);
      }
    }
  }

  int? get _activeIndex {
    final idx = _hoveredCard ?? _selectedCard;
    return (idx != null && idx < _cardCount) ? idx : null;
  }

  SlugCamera _cameraForStage() {
    if (_zoom <= 1.01) return const SlugCamera.identity();
    final deck = _deck;
    final active = _activeIndex;
    if (deck == null || active == null) {
      return SlugCamera(zoom: _zoom);
    }
    final t = _cardCount <= 1 ? 0.0 : (active / (_cardCount - 1)) * 2.0 - 1.0;
    final span = _stageSize.width * 0.72 < 920.0
        ? _stageSize.width * 0.72
        : 920.0;
    return SlugCamera(
      zoom: _zoom,
      center: Offset(
        _stageSize.width * 0.5 + t * span * 0.5,
        _stageSize.height * 0.48,
      ),
    );
  }

  void _handlePointer(Offset localPos, {required bool select}) {
    final deck = _deck;
    if (deck == null) return;
    final hit = deck.hitTestCard(
      widgetPoint: localPos,
      stageSize: _stageSize,
      camera: _cameraForStage(),
      count: _cardCount,
      timeSeconds: _timeSec.value,
      activeIndex: _activeIndex,
      pointerNorm: _pointerNorm,
    );
    final nx = ((localPos.dx / _stageSize.width) * 2.0 - 1.0).clamp(-1.0, 1.0);
    final ny = ((localPos.dy / _stageSize.height) * 2.0 - 1.0).clamp(-1.0, 1.0);
    setState(() {
      _pointerNorm = Offset(nx, ny);
      if (select) {
        _selectedCard = (_selectedCard == hit) ? null : hit;
      } else {
        _hoveredCard = hit;
      }
    });
  }

  @override
  void dispose() {
    _ticker.dispose();
    _timeSec.dispose();
    _engine?.dispose();
    for (final f in _ownedFaces) {
      f.dispose();
    }
    _telemetry.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_loadError case final err?) {
      return Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24.0),
            child: Text(
              'Failed to initialize card_hand: $err',
              key: const Key('card_hand_error_text'),
              style: const TextStyle(color: Color(0xFFFCA5A5)),
            ),
          ),
        ),
      );
    }

    final engine = _engine;
    final deck = _deck;
    if (deck == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    final tuning = SlugTuning(
      renderPolicy: .alwaysLiveVector,
      maxCachedMeshes: 32,
      debugOverlay: _showOverdraw ? .overdraw : .none,
    );

    return Scaffold(
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: 16.0,
              vertical: 10.0,
            ),
            color: const Color(0xFF0A1411),
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 16.0,
              runSpacing: 8.0,
              children: [
                Text(
                  'Cards: $_cardCount  (Stencil IDs 255..${256 - _cardCount})',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                SizedBox(
                  width: 170.0,
                  child: Slider(
                    key: const Key('card_count_slider'),
                    value: _cardCount.toDouble(),
                    min: 5.0,
                    max: 24.0,
                    divisions: 19,
                    onChanged: (v) => setState(() {
                      _cardCount = v.round();
                      if ((_selectedCard ?? -1) >= _cardCount) {
                        _selectedCard = null;
                      }
                    }),
                  ),
                ),
                Text('Zoom: ${_zoom.toStringAsFixed(1)}x'),
                SizedBox(
                  width: 160.0,
                  child: Slider(
                    key: const Key('card_zoom_slider'),
                    value: _zoom,
                    min: 1.0,
                    max: 6.0,
                    onChanged: (v) => setState(() => _zoom = v),
                  ),
                ),
                FilterChip(
                  key: const Key('card_overdraw_toggle'),
                  selected: _showOverdraw,
                  label: const Text('Overdraw / Stencil'),
                  onSelected: (v) => setState(() => _showOverdraw = v),
                ),
                ValueListenableBuilder<double>(
                  valueListenable: _timeSec,
                  builder: (context, _, _) {
                    final s = _telemetry.latest;
                    return Text(
                      key: const Key('card_telemetry_text'),
                      'draws=${s?.drawCallCount ?? 0}  '
                      'mesh=${(s?.meshBuildMs ?? 0.0).toStringAsFixed(2)}ms  '
                      'maxStencil=255',
                      style: const TextStyle(
                        fontSize: 12.0,
                        color: Color(0xFF94A3B8),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                _stageSize = constraints.biggest;
                return MouseRegion(
                  onHover: (e) =>
                      _handlePointer(e.localPosition, select: false),
                  onExit: (_) => setState(() => _hoveredCard = null),
                  child: GestureDetector(
                    key: const Key('card_hand_stage'),
                    behavior: HitTestBehavior.opaque,
                    onTapDown: (d) =>
                        _handlePointer(d.localPosition, select: true),
                    child: SizedBox.expand(
                      child: engine != null
                          ? ValueListenableBuilder<double>(
                              valueListenable: _timeSec,
                              builder: (context, t, _) => SizedBox.expand(
                                child: SlugScene(
                                  key: const Key('card_hand_slug_scene'),
                                  engine: engine,
                                  backgroundColor: const Color(0xFF0E1A16),
                                  camera: _cameraForStage(),
                                  tuning: tuning,
                                  telemetry: _telemetry,
                                  layers: deck.buildLayers(
                                    count: _cardCount,
                                    stageSize: _stageSize,
                                    timeSeconds: t,
                                    activeIndex: _activeIndex,
                                    pointerNorm: _pointerNorm,
                                  ),
                                ),
                              ),
                            )
                          : Center(
                              child: Padding(
                                padding: const EdgeInsets.all(24.0),
                                child: Text(
                                  'SlugEngine unavailable: $_gpuError\n'
                                  'Run with --enable-impeller --enable-flutter-gpu (native) or --wasm (web).',
                                  key: const Key('card_hand_gpu_notice'),
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    color: Color(0xFFFCD34D),
                                  ),
                                ),
                              ),
                            ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
