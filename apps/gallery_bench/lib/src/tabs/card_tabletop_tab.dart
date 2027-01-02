import 'dart:math' as math;

import 'package:flutter_slug/flutter_slug.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slug_font/slug_font.dart';

import '../studio_assets.dart';
import '../studio_widgets.dart';

enum _CardFontMode { serifEmoji, codeVariable, colrV0, colrV1, cbdt, mixedAll }

final class _TabletopCardSpec {
  const _TabletopCardSpec({
    required this.id,
    required this.title,
    required this.body,
    required this.fontMode,
    required this.sheetColor,
    required this.borderColor,
    required this.inkColor,
  });

  final String id;
  final String title;
  final String body;
  final _CardFontMode fontMode;
  final Color sheetColor;
  final Color borderColor;
  final Color inkColor;
}

/// Tab 2: Interactive 3D Perspective Card Tabletop demonstrating live
/// `planar3D` hover/drag tilt with specular lighting while resting cards stay
/// promoted in `retainedCache` (`0` GPU draws).
final class CardTabletopTab extends StatefulWidget {
  /// Creates Tab 2 of the gallery studio.
  const CardTabletopTab({
    required this.engine,
    required this.fonts,
    required this.tuning,
    required this.telemetry,
    required this.onToggleCacheOverlay,
    super.key,
  });

  /// Shared GPU engine, or `null` in non-GPU headless test environments.
  final SlugEngine? engine;

  /// Bundled showcase fonts.
  final StudioFontBundle fonts;

  /// Active global rendering tuning.
  final SlugTuning tuning;

  /// Shared telemetry controller.
  final SlugTelemetryController telemetry;

  /// Convenience callback toggling `.cacheStatus` overlay on/off.
  final VoidCallback onToggleCacheOverlay;

  /// Canonical title for the `MULTI-FACE CHAIN` card.
  static const String multiFaceCardTitle = 'MULTI-FACE CHAIN 🌈';

  /// Canonical body text for the `MULTI-FACE CHAIN` card exercising four
  /// distinct font faces in a single [SlugFontChain]:
  /// - `EBGaramond` (`office` `ffi` / `waffle` `ffl` serif ligatures + prose)
  /// - `FiraCode` (`≢`, `⟹`, `✓` technical/math fallback glyphs)
  /// - `NotoColorEmoji` `COLRv1` (`🌈`, `🔥`, plus skin-tone & ZWJ clusters
  ///   `🧑🏾`, `👩🏽‍💻`, `🤝🏿`)
  /// - `TwemojiMozilla` `COLRv0` (`♥️` crimson flat-vector fallback)
  static const String multiFaceCardBody =
      'office \u{2262} waffle \u{27F9} \u{2713}\n'
      '\u{1F525} \u{1F9D1}\u{1F3FE} \u{1F469}\u{1F3FD}\u{200D}\u{1F4BB} '
      '\u{1F91D}\u{1F3FF} \u{00B7} \u{2665}\u{FE0F} v0\n'
      '4 faces \u{00B7} 4096 atlas';

  /// Full laid-out string rendered on the `MULTI-FACE CHAIN` card.
  static const String multiFaceCardText =
      '$multiFaceCardTitle\n\n$multiFaceCardBody';

  /// Canonical logical card width in layout units.
  static const double canonicalCardWidth = 380.0;

  /// Canonical logical card height in layout units.
  static const double canonicalCardHeight = 260.0;

  /// Canonical inner text wrap width inside each `380x260` tabletop card.
  static const double canonicalTextWidth = canonicalCardWidth - 64.0;

  /// Canonical font size for the serif-primary `MULTI-FACE CHAIN` card,
  /// visually matching `FiraCode` cards at `18.0` despite `EBGaramond`'s
  /// smaller x-height.
  static const double multiFaceCardFontSize = 20.0;

  /// Canonical line height multiplier for tabletop cards.
  static const double cardLineHeight = 1.42;

  /// Builds the ordered multi-face fallback chain used by `MULTI-FACE CHAIN`:
  /// variable serif -> variable monospace -> `COLRv1` -> `COLRv0` -> `CBDT`.
  static SlugFontChain buildMultiFaceChain({
    required SlugFontFace serif,
    required SlugFontFace code,
    required SlugFontFace colrV1,
    required SlugFontFace colrV0,
    required SlugFontFace cbdt,
  }) => SlugFontChain(primary: serif, fallbacks: [code, colrV1, colrV0, cbdt]);

  @override
  State<CardTabletopTab> createState() => _CardTabletopTabState();
}

final class _CardTabletopTabState extends State<CardTabletopTab> {
  static const List<_TabletopCardSpec> _cards = [
    _TabletopCardSpec(
      id: 'serif',
      title: 'SERIF LIGATURES ✨',
      body: 'Office waffle filigree\nffi · ffl · fi · fl 🔥\nEB Garamond wght',
      fontMode: _CardFontMode.serifEmoji,
      sheetColor: Color(0xFFFAF6EE),
      borderColor: Color(0xFFD97706),
      inkColor: Color(0xFF1E1A16),
    ),
    _TabletopCardSpec(
      id: 'code',
      title: 'FIRACODE VAR 🚀',
      body: 'if (a !== b) => ok\nfn <= 0.25ms -> 🔥\nVariable wght axis',
      fontMode: _CardFontMode.codeVariable,
      sheetColor: Color(0xFF132033),
      borderColor: Color(0xFF38BDF8),
      inkColor: Color(0xFFE0F2FE),
    ),
    _TabletopCardSpec(
      id: 'colrv0',
      title: 'COLRv0 LAYERS ♠️',
      body: 'Twemoji flat vector\n🚀 ❤️ ♠️ ✨ 🔥\nZero sprite raster',
      fontMode: _CardFontMode.colrV0,
      sheetColor: Color(0xFF1F2436),
      borderColor: Color(0xFFA78BFA),
      inkColor: Color(0xFFF1F5F9),
    ),
    _TabletopCardSpec(
      id: 'colrv1',
      title: 'COLRv1 GRADIENTS 🎫',
      body: 'Noto affine & radial\n🔥 🚀 🎫 🌈 🎨\nLive RGBA32F paint',
      fontMode: _CardFontMode.colrV1,
      sheetColor: Color(0xFF1B2B29),
      borderColor: Color(0xFF34D399),
      inkColor: Color(0xFFECFDF5),
    ),
    _TabletopCardSpec(
      id: 'cbdt',
      title: 'CBDT PNG STRIKES ❤️',
      body: 'Synchronous frame-1\n🔥 🚀 😀 ❤️\nPremul sprite atlas',
      fontMode: _CardFontMode.cbdt,
      sheetColor: Color(0xFF2B1F2A),
      borderColor: Color(0xFFF472B6),
      inkColor: Color(0xFFFDF2F8),
    ),
    _TabletopCardSpec(
      id: 'mixed',
      title: CardTabletopTab.multiFaceCardTitle,
      body: CardTabletopTab.multiFaceCardBody,
      fontMode: _CardFontMode.mixedAll,
      sheetColor: Color(0xFF24211D),
      borderColor: Color(0xFFFBBF24),
      inkColor: Color(0xFFFEF3C7),
    ),
  ];

  double _weight = 500.0;
  int? _activeCardIndex;
  Offset _tiltNormalized = Offset.zero;
  bool _lockTiltPreview = false;

  // Canonical card logical coordinates projected through SlugCamera so cards
  // scale cleanly to any monitor size at full native physical pixel density
  // with zero mesh rebuilds on window resize.
  static const double _cardWidth = CardTabletopTab.canonicalCardWidth;
  static const double _cardHeight = CardTabletopTab.canonicalCardHeight;
  static const Rect _canonicalSheetRect = Rect.fromLTWH(
    14.0,
    12.0,
    _cardWidth - 28.0,
    _cardHeight - 24.0,
  );
  static const Offset _canonicalContentOffset = Offset(32.0, 30.0);
  static const double _canonicalTextWidth = CardTabletopTab.canonicalTextWidth;

  // Cache derived variable-weight faces by quantized weight (step 25) so
  // slider scrubbing reuses existing faceIds & baked atlas rows cleanly.
  final Map<int, SlugFontFace> _firaWeights = {};
  final Map<int, SlugFontFace> _ebWeights = {};
  final Map<(String, int), SlugParagraphLayout> _layoutCache = {};

  @override
  void dispose() {
    for (final face in _firaWeights.values) {
      face.dispose();
    }
    for (final face in _ebWeights.values) {
      face.dispose();
    }
    super.dispose();
  }

  int get _quantizedWeight => ((_weight / 25.0).round() * 25).clamp(300, 700);

  SlugFontFace _firaForWeight(int weight) {
    if (weight == 400) return widget.fonts.firaCode;
    if (weight == 500) return widget.fonts.firaCodeMedium;
    if (weight == 700) return widget.fonts.firaCodeBold;
    return _firaWeights.putIfAbsent(
      weight,
      () => widget.fonts.firaCode.withVariations([
        SlugFontVariation.weight(weight.toDouble()),
      ]),
    );
  }

  SlugFontFace _ebForWeight(int weight) {
    if (weight == 400) return widget.fonts.ebGaramond;
    return _ebWeights.putIfAbsent(
      weight,
      () => widget.fonts.ebGaramond.withVariations([
        SlugFontVariation.weight(weight.toDouble()),
      ]),
    );
  }

  SlugFontChain _chainFor(_CardFontMode mode, int weight) => switch (mode) {
    _CardFontMode.serifEmoji => SlugFontChain(
      primary: _ebForWeight(weight),
      fallbacks: [widget.fonts.notoColrV1, widget.fonts.twemojiV0],
    ),
    _CardFontMode.codeVariable => SlugFontChain(
      primary: _firaForWeight(weight),
      fallbacks: [widget.fonts.notoColrV1, widget.fonts.twemojiV0],
    ),
    _CardFontMode.colrV0 => SlugFontChain(
      primary: _firaForWeight(weight),
      fallbacks: [widget.fonts.twemojiV0, widget.fonts.notoColrV1],
    ),
    _CardFontMode.colrV1 => SlugFontChain(
      primary: _firaForWeight(weight),
      fallbacks: [widget.fonts.notoColrV1, widget.fonts.twemojiV0],
    ),
    _CardFontMode.cbdt => SlugFontChain(
      primary: _firaForWeight(weight),
      fallbacks: [widget.fonts.notoCbdt, widget.fonts.notoColrV1],
    ),
    _CardFontMode.mixedAll => CardTabletopTab.buildMultiFaceChain(
      serif: _ebForWeight(weight),
      code: _firaForWeight(weight),
      colrV1: widget.fonts.notoColrV1,
      colrV0: widget.fonts.twemojiV0,
      cbdt: widget.fonts.notoCbdt,
    ),
  };

  SlugParagraphLayout _layoutForCard(_TabletopCardSpec spec, int weight) {
    return _layoutCache.putIfAbsent(
      (spec.id, weight),
      () => SlugTextLayout.layout(
        text: '${spec.title}\n\n${spec.body}',
        fontChain: _chainFor(spec.fontMode, weight),
        fontSize: switch (spec.fontMode) {
          _CardFontMode.serifEmoji => 21.0,
          _CardFontMode.mixedAll => CardTabletopTab.multiFaceCardFontSize,
          _ => 18.0,
        },
        maxWidth: _canonicalTextWidth,
        lineHeight: CardTabletopTab.cardLineHeight,
      ),
    );
  }

  void _updateTilt(int index, Offset localPosition, Size size) {
    final nx = ((localPosition.dx / size.width) * 2.0 - 1.0).clamp(-1.0, 1.0);
    final ny = ((localPosition.dy / size.height) * 2.0 - 1.0).clamp(-1.0, 1.0);
    setState(() {
      _activeCardIndex = index;
      _tiltNormalized = Offset(nx, ny);
    });
  }

  void _clearTilt(int index) {
    if (_lockTiltPreview) return;
    if (_activeCardIndex == index) {
      setState(() {
        _activeCardIndex = null;
        _tiltNormalized = Offset.zero;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final weight = _quantizedWeight;
    final engine = widget.engine;
    final cacheOverlayOn = widget.tuning.debugOverlay == .cacheStatus;

    return Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          StudioControlCard(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 16,
              runSpacing: 8,
              children: [
                SizedBox(
                  width: 260,
                  child: StudioSliderRow(
                    sliderKey: const Key('tabletop_weight_slider'),
                    label: 'Variable Font Weight (wght)',
                    valueLabel: '$weight',
                    value: _weight,
                    min: 300.0,
                    max: 700.0,
                    divisions: 16,
                    onChanged: (v) => setState(() => _weight = v),
                  ),
                ),
                FilterChip(
                  key: const Key('tabletop_cache_status_toggle'),
                  avatar: Icon(
                    cacheOverlayOn ? Icons.layers : Icons.layers_outlined,
                    size: 16,
                  ),
                  label: Text(
                    cacheOverlayOn
                        ? '.cacheStatus ON (Emerald=Cached, Amber=Live)'
                        : 'Enable .cacheStatus Overlay',
                  ),
                  selected: cacheOverlayOn,
                  onSelected: (_) => widget.onToggleCacheOverlay(),
                ),
                FilterChip(
                  key: const Key('tabletop_demo_tilt_toggle'),
                  avatar: const Icon(Icons.threesixty, size: 16),
                  label: const Text('Tilt Active Card'),
                  selected: _lockTiltPreview,
                  onSelected: (v) => setState(() {
                    _lockTiltPreview = v;
                    if (v) {
                      _activeCardIndex ??= 0;
                      _tiltNormalized = const Offset(0.75, -0.55);
                    } else {
                      _activeCardIndex = null;
                      _tiltNormalized = Offset.zero;
                    }
                  }),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final columns = constraints.maxWidth >= 980
                    ? 3
                    : (constraints.maxWidth >= 600 ? 2 : 1);
                return GridView.builder(
                  itemCount: _cards.length,
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    mainAxisSpacing: 14,
                    crossAxisSpacing: 14,
                    childAspectRatio: columns == 1 ? 1.85 : 1.38,
                  ),
                  itemBuilder: (context, index) {
                    final spec = _cards[index];
                    final isActive = _activeCardIndex == index;

                    return LayoutBuilder(
                      builder: (context, cardConstraints) {
                        final cardSize = Size(
                          math.max(1.0, cardConstraints.maxWidth),
                          math.max(1.0, cardConstraints.maxHeight),
                        );
                        final fitScale = math.max(
                          0.1,
                          math.min(
                            cardSize.width / _cardWidth,
                            cardSize.height / _cardHeight,
                          ),
                        );
                        final cardCamera = SlugCamera(
                          zoom: fitScale,
                          center: const Offset(
                            _cardWidth * 0.5,
                            _cardHeight * 0.5,
                          ),
                        );
                        final layout = _layoutForCard(spec, weight);

                        final SlugDeformer deformer;
                        if (isActive) {
                          const cx = _cardWidth * 0.5;
                          const cy = _cardHeight * 0.5;
                          final matrix = Matrix4.identity()
                            ..translateByDouble(cx, cy, 0.0, 1.0)
                            ..setEntry(3, 2, 0.0014)
                            ..rotateY(_tiltNormalized.dx * 0.34)
                            ..rotateX(-_tiltNormalized.dy * 0.24)
                            ..translateByDouble(-cx, -cy, 0.0, 1.0);
                          deformer = SlugDeformer.planar3D(
                            transform: matrix,
                            specularIntensity: 0.38,
                          );
                        } else {
                          deformer = const SlugDeformer.flat();
                        }

                        return MouseRegion(
                          onHover: (event) =>
                              _updateTilt(index, event.localPosition, cardSize),
                          onExit: (_) => _clearTilt(index),
                          child: GestureDetector(
                            key: Key('tabletop_card_${spec.id}'),
                            behavior: HitTestBehavior.opaque,
                            onTapDown: (d) =>
                                _updateTilt(index, d.localPosition, cardSize),
                            onPanUpdate: (d) =>
                                _updateTilt(index, d.localPosition, cardSize),
                            onPanEnd: (_) => _clearTilt(index),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(14),
                              child: engine != null && !engine.isDisposed
                                  ? SlugScene(
                                      key: Key(
                                        'tabletop_slug_scene_${spec.id}',
                                      ),
                                      engine: engine,
                                      camera: cardCamera,
                                      backgroundColor: const Color(0xFF0E131D),
                                      tuning: widget.tuning,
                                      telemetry: widget.telemetry,
                                      layers: [
                                        SlugLayer(
                                          deformer: deformer,
                                          layout: layout,
                                          inkColor: spec.inkColor,
                                          contentOffset:
                                              _canonicalContentOffset,
                                          sheetColor: spec.sheetColor,
                                          sheetRect: _canonicalSheetRect,
                                          sheetCornerRadius: 16.0,
                                          sheetBorderWidth: isActive
                                              ? 2.5
                                              : 1.5,
                                          sheetBorderColor: spec.borderColor,
                                          meshCacheKey:
                                              'card_${spec.id}_w$weight',
                                        ),
                                      ],
                                    )
                                  : DecoratedBox(
                                      decoration: BoxDecoration(
                                        color: spec.sheetColor,
                                        borderRadius: BorderRadius.circular(14),
                                        border: Border.all(
                                          color: spec.borderColor,
                                        ),
                                      ),
                                      child: Padding(
                                        padding: const EdgeInsets.all(16),
                                        child: Text(
                                          '${spec.title}\n\n${spec.body}',
                                          style: TextStyle(
                                            color: spec.inkColor,
                                          ),
                                        ),
                                      ),
                                    ),
                            ),
                          ),
                        );
                      },
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
