import 'dart:math' as math;

import 'package:flutter/physics.dart';
import 'package:flutter_slug/flutter_slug.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slug_font/slug_font.dart';

import '../studio_assets.dart';
import '../studio_widgets.dart';

enum _CurlShowcaseMode { bookReader, stickerPeel }

/// Tab 1: Interactive 3D Book Page Turn & Diagonal Sticker Peel backed by
/// [SlugScene] and [SlugCylinderFoldDeformer] with spring physics and 1x/3x/6x
/// horizon zoom inspection.
final class BookCurlTab extends StatefulWidget {
  /// Creates Tab 1 of the gallery studio.
  const BookCurlTab({
    required this.engine,
    required this.fonts,
    required this.tuning,
    required this.telemetry,
    super.key,
  });

  /// Shared GPU engine, or `null` in non-GPU headless test environments.
  final SlugEngine? engine;

  /// Bundled showcase fonts.
  final StudioFontBundle fonts;

  /// Active global rendering tuning (overlay, policy, optical stem boost).
  final SlugTuning tuning;

  /// Shared live telemetry controller.
  final SlugTelemetryController telemetry;

  @override
  State<BookCurlTab> createState() => _BookCurlTabState();
}

final class _BookCurlTabState extends State<BookCurlTab>
    with SingleTickerProviderStateMixin {
  _CurlShowcaseMode _mode = _CurlShowcaseMode.bookReader;
  int _pageIndex = 0;
  double _progress = 0.34;
  double _radius = 48.0;
  double _angleDegrees = 12.0;
  double _zoom = 1.0;
  bool _showVerso = true;
  bool _turningBackward = false;
  bool _panLensMode = false;
  Offset _zoomPan = Offset.zero;

  late final AnimationController _springController;
  bool _springCompletesTurn = false;
  double _springTarget = 0.0;
  bool _dragDirectionLocked = false;
  double _dragAccumDx = 0.0;

  double _lastEffectiveZoom = 1.0;

  final Map<(int, bool), SlugParagraphLayout> _layoutCache = {};
  (int, int)? _stickerTopKey;
  SlugParagraphLayout? _stickerTopLayout;

  static const double _bookWidth = 540.0;
  static const double _bookHeight = 740.0;
  static const double _bookMarginX = 48.0;
  static const double _bookMarginY = 46.0;

  static const double _stickerWidth = 520.0;
  static const double _stickerHeight = 300.0;
  static const double _stickerPadX = 34.0;
  static const double _stickerPadY = 28.0;

  @override
  void initState() {
    super.initState();
    _springController = AnimationController.unbounded(vsync: this)
      ..addListener(_onSpringTick);
  }

  @override
  void dispose() {
    _springController.dispose();
    super.dispose();
  }

  int get _pageCount => MalteseFalconCorpus.pages.length;

  void _onSpringTick() {
    if (!mounted) return;
    final raw = _springController.value;
    final clamped = raw.clamp(0.0, 1.0);
    setState(() {
      _progress = clamped;
    });

    final done = _springCompletesTurn
        ? (raw >= 0.992 ||
              ((clamped - _springTarget).abs() < 0.005 &&
                  _springController.velocity.abs() < 0.08))
        : (raw <= 0.008 ||
              ((clamped - _springTarget).abs() < 0.005 &&
                  _springController.velocity.abs() < 0.08));
    if (!done) return;

    _springController.stop();
    setState(() {
      if (_mode == _CurlShowcaseMode.bookReader && _springCompletesTurn) {
        final delta = _turningBackward ? -1 : 1;
        _pageIndex = (_pageIndex + delta).clamp(0, _pageCount - 1);
        _progress = 0.0;
      } else {
        _progress = _springTarget;
      }
      _springCompletesTurn = false;
      _turningBackward = false;
      _dragDirectionLocked = false;
    });
  }

  void _animateSpringTo(
    double target, {
    required bool completesTurn,
    double velocity = 0.0,
    double stiffness = 280.0,
  }) {
    _springTarget = target;
    _springCompletesTurn = completesTurn;
    final spring = SpringDescription.withDampingRatio(
      mass: 1.0,
      stiffness: stiffness,
      ratio: 1.0,
    );
    _springController.animateWith(
      SpringSimulation(spring, _progress, target, velocity),
    );
  }

  void _triggerPageTurn({required bool backward}) {
    if (_mode != _CurlShowcaseMode.bookReader) return;
    final canTurn = backward ? _pageIndex > 0 : _pageIndex < _pageCount - 1;
    if (!canTurn) return;
    _springController.stop();
    setState(() {
      _turningBackward = backward;
      _progress = _progress > 0.04 ? _progress : 0.04;
      _angleDegrees = backward ? -10.0 : 12.0;
    });
    _animateSpringTo(1.0, completesTurn: true, velocity: 2.2, stiffness: 300.0);
  }

  void _setMode(_CurlShowcaseMode next) {
    if (_mode == next) return;
    _springController.stop();
    setState(() {
      _mode = next;
      _turningBackward = false;
      _springCompletesTurn = false;
      _zoom = 1.0;
      _zoomPan = Offset.zero;
      _panLensMode = false;
      if (next == _CurlShowcaseMode.bookReader) {
        _progress = 0.34;
        _radius = 48.0;
        _angleDegrees = 12.0;
      } else {
        _progress = 0.38;
        _radius = 28.0;
        _angleDegrees = 35.0;
      }
    });
  }

  void _onDragStart(DragStartDetails details) {
    if (_zoom > 1.05 && _panLensMode) return;
    _springController.stop();
    _springCompletesTurn = false;
    _dragAccumDx = 0.0;
    _dragDirectionLocked = _progress > 0.03;
  }

  void _onDragUpdate(DragUpdateDetails details, Size viewport) {
    if (_zoom > 1.05 && _panLensMode) {
      setState(() {
        _zoomPan -= details.delta / math.max(_lastEffectiveZoom, 0.1);
      });
      return;
    }

    final dx = details.delta.dx;
    if (_mode == _CurlShowcaseMode.stickerPeel) {
      final span = math.max(viewport.width * 0.55, 180.0);
      final deltaT = (-dx - details.delta.dy * 0.45) / span;
      setState(() {
        _progress = (_progress + deltaT).clamp(0.0, 0.92);
      });
      return;
    }

    if (!_dragDirectionLocked) {
      _dragAccumDx += dx;
      if (_dragAccumDx.abs() < 2.0) return;
      if (_dragAccumDx < 0.0) {
        if (_pageIndex >= _pageCount - 1) return;
        _turningBackward = false;
      } else {
        if (_pageIndex <= 0) return;
        _turningBackward = true;
      }
      _dragDirectionLocked = true;
    }

    final span = math.max(viewport.width * 0.56, 180.0);
    final deltaT = _turningBackward ? (dx / span) : (-dx / span);
    final normY = (details.localPosition.dy / math.max(viewport.height, 1.0))
        .clamp(0.0, 1.0);
    final targetAngle = ((normY - 0.5) * 44.0).clamp(-26.0, 26.0);

    setState(() {
      _progress = (_progress + deltaT).clamp(0.0, 1.0);
      _angleDegrees = _angleDegrees * 0.8 + targetAngle * 0.2;
    });
  }

  void _onDragEnd(DragEndDetails details, Size viewport) {
    if (_zoom > 1.05 && _panLensMode) return;
    final span = math.max(viewport.width * 0.56, 180.0);

    if (_mode == _CurlShowcaseMode.stickerPeel) {
      final vx = -details.velocity.pixelsPerSecond.dx / span;
      final peelOpen = _progress > 0.36 || vx > 1.2;
      _animateSpringTo(
        peelOpen ? 0.78 : 0.14,
        completesTurn: false,
        velocity: vx.clamp(-4.0, 4.0),
        stiffness: 320.0,
      );
      return;
    }

    if (!_dragDirectionLocked) return;
    final vx = details.velocity.pixelsPerSecond.dx;
    final signedVx = _turningBackward ? vx : -vx;
    final velocityInT = (signedVx / span).clamp(-6.0, 6.0);
    final canComplete = _turningBackward
        ? _pageIndex > 0
        : _pageIndex < _pageCount - 1;
    final complete =
        canComplete &&
        (signedVx > 260.0 || (_progress > 0.35 && signedVx > -240.0));

    if (complete) {
      _animateSpringTo(
        1.0,
        completesTurn: true,
        velocity: math.max(velocityInT, 1.8),
        stiffness: 300.0,
      );
    } else {
      _animateSpringTo(
        0.0,
        completesTurn: false,
        velocity: velocityInT,
        stiffness: 340.0,
      );
    }
  }

  SlugParagraphLayout _cachedLayout({
    required int keyId,
    required String text,
    required SlugFontChain chain,
    required double fontSize,
    required double maxWidth,
    required double lineHeight,
    required bool isVerso,
    SlugTextAlign textAlign = .start,
  }) {
    final cacheKey = (keyId, isVerso);
    return _layoutCache.putIfAbsent(
      cacheKey,
      () => SlugTextLayout.layout(
        text: text,
        fontChain: chain,
        fontSize: fontSize,
        maxWidth: maxWidth,
        lineHeight: lineHeight,
        textAlign: textAlign,
      ),
    );
  }

  ({List<SlugLayer> layers, SlugCamera camera, double effectiveZoom})
  _buildBookScene(Size viewport) {
    const sheetRect = Rect.fromLTWH(0.0, 0.0, _bookWidth, _bookHeight);
    const maxWidth = _bookWidth - _bookMarginX * 2.0;
    const contentOffset = Offset(_bookMarginX, _bookMarginY);

    final availW = math.max(1.0, viewport.width * 0.90);
    final availH = math.max(1.0, viewport.height * 0.90);
    final fitScale = math.min(
      availW / (_bookWidth * 1.16),
      availH / _bookHeight,
    );
    final effectiveZoom = math.max(0.1, fitScale * _zoom);

    final foldProgress = _progress.clamp(0.0, 1.0);
    const baseCenter = Offset(_bookWidth * 0.5, _bookHeight * 0.5);
    var camCenter = baseCenter;
    if (_zoom > 1.05) {
      final blend = ((_zoom - 1.0) / 1.5).clamp(0.0, 1.0);
      // Aim the horizon zoom lens straight at the active rolling cylinder
      // crest where front serif prose and overturned verso text meet.
      final ridgeX = foldProgress > 0.01
          ? (_turningBackward
                ? _bookWidth * foldProgress.clamp(0.12, 0.88)
                : _bookWidth * (1.0 - foldProgress.clamp(0.12, 0.88)))
          : baseCenter.dx;
      final target = Offset(ridgeX, _bookHeight * 0.36);
      camCenter = Offset(
        baseCenter.dx + (target.dx - baseCenter.dx) * blend + _zoomPan.dx,
        baseCenter.dy + (target.dy - baseCenter.dy) * blend + _zoomPan.dy,
      );
    }

    final frontIdx = _turningBackward
        ? math.max(0, _pageIndex - 1)
        : _pageIndex;
    final backIdx = _turningBackward
        ? _pageIndex
        : math.min(_pageCount - 1, _pageIndex + 1);
    final frontPage = MalteseFalconCorpus.pages[frontIdx];
    final backPage = MalteseFalconCorpus.pages[backIdx];

    final frontLayout = _cachedLayout(
      keyId: frontIdx * 10 + 1,
      text: frontPage.frontText,
      chain: widget.fonts.serifEmojiChain,
      fontSize: 17.5,
      maxWidth: maxWidth,
      lineHeight: 1.42,
      isVerso: false,
      textAlign: .justify,
    );
    final versoLayout = _showVerso
        ? _cachedLayout(
            keyId: frontIdx * 10 + 2,
            text: frontPage.versoText,
            chain: widget.fonts.serifEmojiChain,
            fontSize: 16.5,
            maxWidth: maxWidth,
            lineHeight: 1.44,
            isVerso: true,
            textAlign: .justify,
          )
        : null;
    final backLayout = _cachedLayout(
      keyId: backIdx * 10 + 1,
      text: backPage.frontText,
      chain: widget.fonts.serifEmojiChain,
      fontSize: 17.5,
      maxWidth: maxWidth,
      lineHeight: 1.42,
      isVerso: false,
      textAlign: .justify,
    );

    return (
      layers: [
        SlugLayer(
          deformer: const SlugDeformer.flat(),
          layout: backLayout,
          inkColor: const Color(0xFF1E1A16),
          contentOffset: contentOffset,
          sheetColor: const Color(0xFFFAF6EE),
          sheetRect: sheetRect,
          sheetBorderWidth: 1.0,
          sheetBorderColor: const Color(0xFFD6CEC0),
          paperGrainIntensity: 0.75,
          meshCacheKey: 'book_recto_$backIdx',
        ),
        SlugLayer(
          deformer: SlugDeformer.pageTurn(
            progress: foldProgress,
            radius: _radius,
            tiltDegrees: _angleDegrees,
            reverseDirection: _turningBackward,
          ),
          layout: frontLayout,
          versoLayout: versoLayout,
          inkColor: const Color(0xFF1E1A16),
          versoInkColor: const Color(0xFF332B24),
          contentOffset: contentOffset,
          sheetColor: const Color(0xFFFAF6EE),
          backSheetColor: const Color(0xFFF1E8DA),
          sheetRect: sheetRect,
          sheetBorderWidth: 1.0,
          sheetBorderColor: const Color(0xFFCBBFA8),
          paperGrainIntensity: 0.75,
          meshCacheKey: 'book_recto_$frontIdx',
          versoMeshCacheKey: 'book_verso_$frontIdx',
        ),
      ],
      camera: SlugCamera(zoom: effectiveZoom, center: camCenter),
      effectiveZoom: effectiveZoom,
    );
  }

  ({List<SlugLayer> layers, SlugCamera camera, double effectiveZoom})
  _buildStickerScene(Size viewport) {
    const sheetRect = Rect.fromLTWH(0.0, 0.0, _stickerWidth, _stickerHeight);
    const maxWidth = _stickerWidth - _stickerPadX * 2.0;
    const contentOffset = Offset(_stickerPadX, _stickerPadY);

    final availW = math.max(1.0, viewport.width * 0.84);
    final availH = math.max(1.0, viewport.height * 0.82);
    final fitScale = math.min(
      availW / (_stickerWidth * 1.12),
      availH / (_stickerHeight * 1.12),
    );
    final effectiveZoom = math.max(0.1, fitScale * _zoom);

    const baseCenter = Offset(_stickerWidth * 0.5, _stickerHeight * 0.5);
    var camCenter = baseCenter;
    if (_zoom > 1.05) {
      final blend = ((_zoom - 1.0) / 1.5).clamp(0.0, 1.0);
      final peelT = _progress.clamp(0.10, 0.90);
      final target = Offset(
        _stickerWidth * (1.0 - peelT * 0.65),
        _stickerHeight * (1.0 - peelT * 0.55),
      );
      camCenter = Offset(
        baseCenter.dx + (target.dx - baseCenter.dx) * blend + _zoomPan.dx,
        baseCenter.dy + (target.dy - baseCenter.dy) * blend + _zoomPan.dy,
      );
    }

    final underLayout = _cachedLayout(
      keyId: 9001,
      text:
          'UNLOCKED UNDERNEATH\n'
          'status === ready -> 🚀\n'
          'stencil: 0x04  depth: 0px\n'
          'REVEALED SURFACE ❤️🔥',
      chain: widget.fonts.codeV0Chain,
      fontSize: 21.0,
      maxWidth: maxWidth,
      lineHeight: 1.46,
      isVerso: false,
    );

    final radiusTag = _radius.round();
    final angleTag = _angleDegrees.round();
    final stickerKey = (radiusTag, angleTag);
    final SlugParagraphLayout stickerLayout;
    if (_stickerTopKey == stickerKey && _stickerTopLayout != null) {
      stickerLayout = _stickerTopLayout!;
    } else {
      stickerLayout = SlugTextLayout.layout(
        text:
            '🚀 SLUG 🎫 BADGE\n'
            'a !== b => peel\n'
            '✨ fn -> vector\n'
            'R=${radiusTag}px  $angleTag° 🔥',
        fontChain: widget.fonts.codeBoldEmojiChain,
        fontSize: 23.0,
        maxWidth: maxWidth,
        lineHeight: 1.42,
      );
      _stickerTopKey = stickerKey;
      _stickerTopLayout = stickerLayout;
    }

    return (
      layers: [
        SlugLayer(
          deformer: const SlugDeformer.flat(),
          layout: underLayout,
          inkColor: const Color(0xFFCBD5E1),
          contentOffset: contentOffset,
          sheetColor: const Color(0xFF1E293B),
          sheetRect: sheetRect,
          sheetCornerRadius: 22.0,
          sheetBorderWidth: 2.0,
          sheetBorderColor: const Color(0xFF38BDF8),
          meshCacheKey: 'sticker_under',
        ),
        SlugLayer(
          deformer: SlugDeformer.stickerPeel(
            progress: _progress.clamp(0.0, 1.0),
            radius: _radius,
            peelAngleDegrees: _angleDegrees,
          ),
          layout: stickerLayout,
          inkColor: const Color(0xFF111827),
          contentOffset: contentOffset,
          sheetColor: const Color(0xFFFFF4D6),
          backSheetColor: const Color(0xFFE6DFD3),
          sheetRect: sheetRect,
          sheetCornerRadius: 22.0,
          sheetBorderWidth: 2.5,
          sheetBorderColor: const Color(0xFFD97706),
          meshCacheKey: 'sticker_top_${radiusTag}_$angleTag',
        ),
      ],
      camera: SlugCamera(zoom: effectiveZoom, center: camCenter),
      effectiveZoom: effectiveZoom,
    );
  }

  @override
  Widget build(BuildContext context) {
    final activePage = MalteseFalconCorpus.pages[_pageIndex];
    final engine = widget.engine;

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 880;
        final stage = Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: _mode == _CurlShowcaseMode.bookReader
                    ? const Color(0xFF1F1B17)
                    : const Color(0xFF101622),
                border: Border.all(color: const Color(0xFF2D3648)),
                borderRadius: BorderRadius.circular(16),
              ),
              child: LayoutBuilder(
                builder: (context, stageConstraints) {
                  final viewport = Size(
                    math.max(1.0, stageConstraints.maxWidth),
                    math.max(1.0, stageConstraints.maxHeight),
                  );
                  final scene = _mode == _CurlShowcaseMode.bookReader
                      ? _buildBookScene(viewport)
                      : _buildStickerScene(viewport);
                  _lastEffectiveZoom = scene.effectiveZoom;

                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onPanStart: _onDragStart,
                    onPanUpdate: (d) => _onDragUpdate(d, viewport),
                    onPanEnd: (d) => _onDragEnd(d, viewport),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (engine != null && !engine.isDisposed)
                          SlugScene(
                            key: const Key('book_curl_slug_scene'),
                            engine: engine,
                            layers: scene.layers,
                            camera: scene.camera,
                            backgroundColor:
                                _mode == _CurlShowcaseMode.bookReader
                                ? const Color(0xFF1F1B17)
                                : const Color(0xFF101622),
                            tuning: widget.tuning,
                            telemetry: widget.telemetry,
                          )
                        else
                          Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Text(
                                '${activePage.folio}\n\n${activePage.frontText}',
                                style: const TextStyle(
                                  color: Color(0xFFE2E8F0),
                                ),
                              ),
                            ),
                          ),
                        Positioned(
                          left: 14,
                          top: 12,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: const Color(0xCC0F172A),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: const Color(0xFF334155),
                              ),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 6,
                              ),
                              child: SlugLabel(
                                _mode == _CurlShowcaseMode.bookReader
                                    ? '${activePage.folio}  ·  ${_zoom.toStringAsFixed(0)}x Horizon'
                                    : 'Diagonal Sticker Peel  ·  ${_zoom.toStringAsFixed(0)}x',
                                engine: engine,
                                fontChain: widget.fonts.codeEmojiChain,
                                fontSize: 12.0,
                                color: const Color(0xFFBAE6FD),
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          right: 14,
                          bottom: 12,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: const Color(0xCC0F172A),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 6,
                              ),
                              child: Text(
                                _zoom > 1.05 && _panLensMode
                                    ? 'Drag to pan horizon lens'
                                    : 'Drag across surface to curl with spring physics',
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: Color(0xFF94A3B8),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        );

        final controls = SizedBox(
          width: wide ? 310 : double.infinity,
          child: SingleChildScrollView(
            child: StudioControlCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  SlugLabel(
                    'Cylinder Fold Controls',
                    engine: engine,
                    fontChain: widget.fonts.codeEmojiChain,
                    fontSize: 14.0,
                    color: const Color(0xFFF8FAFC),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      ChoiceChip(
                        key: const Key('book_mode_reader'),
                        label: const Text('Page Turn Reader'),
                        selected: _mode == _CurlShowcaseMode.bookReader,
                        onSelected: (_) =>
                            _setMode(_CurlShowcaseMode.bookReader),
                      ),
                      ChoiceChip(
                        key: const Key('book_mode_sticker'),
                        label: const Text('Diagonal Sticker Peel'),
                        selected: _mode == _CurlShowcaseMode.stickerPeel,
                        onSelected: (_) =>
                            _setMode(_CurlShowcaseMode.stickerPeel),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  StudioSliderRow(
                    sliderKey: const Key('book_progress_slider'),
                    label: 'Fold Progress',
                    valueLabel: _progress.toStringAsFixed(2),
                    value: _progress,
                    min: 0.0,
                    max: 1.0,
                    onChanged: (v) {
                      _springController.stop();
                      setState(() => _progress = v);
                    },
                  ),
                  StudioSliderRow(
                    sliderKey: const Key('book_radius_slider'),
                    label: 'Cylinder Radius',
                    valueLabel: '${_radius.round()} px',
                    value: _radius,
                    min: 18.0,
                    max: 96.0,
                    onChanged: (v) => setState(() => _radius = v),
                  ),
                  StudioSliderRow(
                    sliderKey: const Key('book_angle_slider'),
                    label: 'Axis Tilt Angle',
                    valueLabel: '${_angleDegrees.round()}°',
                    value: _angleDegrees,
                    min: -35.0,
                    max: 55.0,
                    onChanged: (v) => setState(() => _angleDegrees = v),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Horizon Zoom Inspector (Live Vector)',
                    style: TextStyle(
                      fontSize: 12,
                      color: Color(0xFF94A3B8),
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final z in const [1.0, 3.0, 6.0])
                        ChoiceChip(
                          key: Key('book_zoom_${z.round()}x'),
                          label: Text('${z.round()}x'),
                          selected: (_zoom - z).abs() < 0.05,
                          onSelected: (_) => setState(() {
                            _zoom = z;
                            _zoomPan = Offset.zero;
                            if (z <= 1.01) _panLensMode = false;
                          }),
                        ),
                      if (_zoom > 1.05)
                        FilterChip(
                          label: const Text('Pan Lens'),
                          selected: _panLensMode,
                          onSelected: (v) => setState(() => _panLensMode = v),
                        ),
                    ],
                  ),
                  if (_mode == _CurlShowcaseMode.bookReader) ...[
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            key: const Key('book_prev_page'),
                            onPressed: _pageIndex > 0
                                ? () => _triggerPageTurn(backward: true)
                                : null,
                            icon: const Icon(Icons.chevron_left, size: 18),
                            label: const Text('Prev'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: FilledButton.icon(
                            key: const Key('book_next_page'),
                            onPressed: _pageIndex < _pageCount - 1
                                ? () => _triggerPageTurn(backward: false)
                                : null,
                            icon: const Icon(Icons.chevron_right, size: 18),
                            label: const Text('Turn Page'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: const Text(
                        'Double-Sided Verso Sheet Text',
                        style: TextStyle(fontSize: 13),
                      ),
                      value: _showVerso,
                      onChanged: (v) => setState(() => _showVerso = v),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );

        if (wide) {
          return Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [stage, const SizedBox(width: 14), controls],
            ),
          );
        }
        return Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            children: [
              stage,
              const SizedBox(height: 12),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 260),
                child: controls,
              ),
            ],
          ),
        );
      },
    );
  }
}
