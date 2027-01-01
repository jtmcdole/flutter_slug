import 'dart:math' as math;

import 'package:flutter_slug/flutter_slug.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slug_font/slug_font.dart';

import '../studio_assets.dart';
import '../studio_widgets.dart';

enum _HudSurfaceKind { flat, planar3D, curvedPanel, wave }

enum _MotionPreset { none, cascade, wordPop }

enum _CorpusKind { serifLigatures, codeLigatures }

/// Tab 3: Kinetic Motion, Curved XR HUD & Ligature Playground with interactive
/// click-and-drag text selection and fractional 1/3 & 2/3 ligature caret
/// stepping directly on deformed 3D surfaces.
final class KineticHudTab extends StatefulWidget {
  /// Creates Tab 3 of the gallery studio.
  const KineticHudTab({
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

  /// Active global rendering tuning.
  final SlugTuning tuning;

  /// Shared telemetry controller.
  final SlugTelemetryController telemetry;

  @override
  State<KineticHudTab> createState() => _KineticHudTabState();
}

final class _KineticHudTabState extends State<KineticHudTab>
    with SingleTickerProviderStateMixin {
  static const String _serifSample =
      'office waffle filigree 🔥\n'
      'difficult ffi & ffl ligatures ✨';
  static const String _codeSample =
      'if (a !== b) => ok 🚀\n'
      'encode <= 0.25ms -> 🎫';

  _HudSurfaceKind _surface = _HudSurfaceKind.curvedPanel;
  _MotionPreset _motionPreset = _MotionPreset.cascade;
  _CorpusKind _corpus = _CorpusKind.serifLigatures;

  double _cascadeProgress = 0.86;
  double _cascadeStagger = 0.03;
  double _curveArc = 0.85;
  double _waveAmplitude = 12.0;
  double _wavePhase = 0.65;
  double _planarYaw = 0.30;
  bool _animate = false;

  int? _selectionAnchor;
  TextRange? _selection = const TextRange(start: 2, end: 11);
  int _caretOffset = 2;
  SlugTextAffinity _caretAffinity = .downstream;
  SlugHitTestResult? _lastHit;

  late final AnimationController _loopController;

  @override
  void initState() {
    super.initState();
    _loopController =
        AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 3600),
        )..addListener(() {
          if (!mounted || !_animate) return;
          setState(() {
            final t = _loopController.value;
            _wavePhase = t * math.pi * 2.0;
            if (_motionPreset == _MotionPreset.cascade) {
              _cascadeProgress = 0.5 - 0.5 * math.cos(t * math.pi * 2.0);
            }
          });
        });
  }

  @override
  void dispose() {
    _loopController.dispose();
    super.dispose();
  }

  String get _activeText =>
      _corpus == _CorpusKind.serifLigatures ? _serifSample : _codeSample;

  SlugFontChain get _activeChain => _corpus == _CorpusKind.serifLigatures
      ? widget.fonts.serifEmojiChain
      : widget.fonts.codeEmojiChain;

  void _toggleAnimate(bool enabled) {
    setState(() => _animate = enabled);
    if (enabled) {
      _loopController.repeat();
    } else {
      _loopController.stop();
    }
  }

  void _switchCorpus(_CorpusKind next) {
    if (_corpus == next) return;
    setState(() {
      _corpus = next;
      _lastHit = null;
      if (next == _CorpusKind.serifLigatures) {
        // Slice 1/3 inside 'ffi' -> 2/3 inside 'ffl' ("office waffle").
        _selection = const TextRange(start: 2, end: 11);
        _caretOffset = 2;
      } else {
        // Slice 1/3 inside '!==' -> 1/2 inside '=>' ("if (a !== b) => ok").
        _selection = const TextRange(start: 7, end: 14);
        _caretOffset = 8;
      }
      _selectionAnchor = _caretOffset;
      _caretAffinity = .downstream;
    });
  }

  SlugDeformer _buildDeformer(Size surfaceSize) {
    switch (_surface) {
      case _HudSurfaceKind.flat:
        return const SlugDeformer.flat();
      case _HudSurfaceKind.planar3D:
        final cx = surfaceSize.width * 0.5;
        final cy = surfaceSize.height * 0.5;
        final matrix = Matrix4.identity()
          ..translateByDouble(cx, cy, 0.0, 1.0)
          ..setEntry(3, 2, 0.0012)
          ..rotateY(_planarYaw)
          ..rotateX(-0.14)
          ..translateByDouble(-cx, -cy, 0.0, 1.0);
        return SlugDeformer.planar3D(
          transform: matrix,
          specularIntensity: 0.28,
        );
      case _HudSurfaceKind.curvedPanel:
        return SlugDeformer.curvedPanel(
          radius: 340.0,
          arcRadians: _curveArc,
          verticalCurvature: 0.14,
        );
      case _HudSurfaceKind.wave:
        return SlugDeformer.wave(
          amplitude: _waveAmplitude,
          wavelength: 240.0,
          phase: _wavePhase,
          angleRadians: 0.12,
        );
    }
  }

  SlugGlyphMotionModifier _buildMotion(String text, double maxWidth) {
    switch (_motionPreset) {
      case _MotionPreset.none:
        return const SlugGlyphMotionModifier.none();
      case _MotionPreset.cascade:
        return SlugGlyphMotionModifier.cascade(
          progress: _cascadeProgress,
          stagger: _cascadeStagger,
          entryOffset: const Offset(0, 22),
          startScale: 0.72,
        );
      case _MotionPreset.wordPop:
        final layout = SlugTextLayout.layout(
          text: text,
          fontChain: _activeChain,
          fontSize: 34.0,
          maxWidth: maxWidth,
          lineHeight: 1.48,
        );
        final transforms = List<SlugClusterTransform>.generate(
          layout.clusters.length,
          (i) {
            final c = layout.clusters[i];
            if (c.ligatureComponentCount >= 2) {
              return const SlugClusterTransform(
                translation: Offset(0, -10),
                scale: 1.22,
                rotationRadians: -0.09,
                opacity: 1.0,
                tintOverride: Color(0xFFFBBF24),
              );
            }
            final slice = text.substring(c.utf16Start, c.utf16End);
            if (slice.runes.any((r) => r > 0x2600)) {
              return const SlugClusterTransform(
                translation: Offset(0, -12),
                scale: 1.28,
                rotationRadians: 0.14,
                opacity: 1.0,
              );
            }
            final pulse = math.sin(_wavePhase + i * 0.45);
            return SlugClusterTransform(
              translation: Offset(0, pulse * 3.0),
              scale: 1.0 + pulse * 0.04,
            );
          },
        );
        return SlugGlyphMotionModifier.clusters(transforms);
    }
  }

  void _stepCaret(int delta) {
    final next = (_caretOffset + delta).clamp(0, _activeText.length);
    setState(() {
      _caretOffset = next;
      _selectionAnchor = next;
      _selection = null;
      _caretAffinity = delta < 0 ? .downstream : .upstream;
    });
  }

  void _handleTapDown(SlugHitTestResult hit) {
    setState(() {
      _lastHit = hit;
      _caretOffset = hit.caret.utf16Offset;
      _caretAffinity = hit.caret.affinity;
      _selectionAnchor = hit.caret.utf16Offset;
      _selection = null;
    });
  }

  void _handlePanUpdate(SlugHitTestResult hit) {
    final anchor = _selectionAnchor ?? hit.caret.utf16Offset;
    final offset = hit.caret.utf16Offset;
    setState(() {
      _lastHit = hit;
      _caretOffset = offset;
      _caretAffinity = hit.caret.affinity;
      _selectionAnchor = anchor;
      _selection = anchor == offset
          ? null
          : TextRange(
              start: math.min(anchor, offset),
              end: math.max(anchor, offset),
            );
    });
  }

  @override
  Widget build(BuildContext context) {
    final engine = widget.engine;
    final text = _activeText;
    final selection = _selection;
    final selectedPreview =
        selection != null && selection.isValid && !selection.isCollapsed
        ? text
              .substring(
                selection.start.clamp(0, text.length),
                selection.end.clamp(0, text.length),
              )
              .replaceAll('\n', '↵')
        : '(none)';

    final hitInfo = _lastHit == null
        ? 'caret=$_caretOffset · selection="$selectedPreview"'
        : 'caret=${_lastHit!.caret.utf16Offset} · cluster=${_lastHit!.clusterIndex} '
              '· ligatureComp=${_lastHit!.ligatureComponentIndex} '
              '· sel="$selectedPreview"';

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 900;

        final stage = Expanded(
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: const Color(0xFF0B1120),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: const Color(0xFF28354D)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: SlugLabel(
                          hitInfo,
                          engine: engine,
                          fontChain: widget.fonts.codeEmojiChain,
                          fontSize: 13.0,
                          color: const Color(0xFF7DD3FC),
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton(
                        key: const Key('hud_caret_left'),
                        tooltip: 'Step caret left (1 code unit)',
                        onPressed: () => _stepCaret(-1),
                        icon: const Icon(Icons.arrow_back, size: 18),
                      ),
                      IconButton(
                        key: const Key('hud_caret_right'),
                        tooltip: 'Step caret right (1 code unit)',
                        onPressed: () => _stepCaret(1),
                        icon: const Icon(Icons.arrow_forward, size: 18),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1, color: Color(0xFF1E293B)),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, stageConstraints) {
                      final surfaceSize = Size(
                        math.max(120.0, stageConstraints.maxWidth),
                        math.max(140.0, stageConstraints.maxHeight),
                      );
                      final contentOffset = Offset(
                        math.max(24.0, surfaceSize.width * 0.08),
                        math.max(36.0, surfaceSize.height * 0.22),
                      );
                      final maxWidth = math.max(
                        120.0,
                        surfaceSize.width - contentOffset.dx * 2.0,
                      );
                      final deformer = _buildDeformer(surfaceSize);
                      final motion = _buildMotion(text, maxWidth);

                      return Center(
                        child: SizedBox(
                          width: surfaceSize.width,
                          height: surfaceSize.height,
                          child: engine != null && !engine.isDisposed
                              ? SlugText(
                                  text,
                                  key: const Key('hud_interactive_slug_text'),
                                  engine: engine,
                                  deformer: deformer,
                                  motion: motion,
                                  tuning: widget.tuning,
                                  telemetry: widget.telemetry,
                                  contentOffset: contentOffset,
                                  selection: _selection,
                                  selectionColor: const Color(0x7038BDF8),
                                  caretOffset: _caretOffset,
                                  caretAffinity: _caretAffinity,
                                  caretColor: const Color(0xFFF59E0B),
                                  caretWidth: 2.5,
                                  onTapDown: _handleTapDown,
                                  onPanUpdate: _handlePanUpdate,
                                  style: SlugTextStyle(
                                    fontChain: _activeChain,
                                    fontSize: 34.0,
                                    color: const Color(0xFFF8FAFC),
                                    lineHeight: 1.48,
                                  ),
                                )
                              : Padding(
                                  padding: const EdgeInsets.all(24),
                                  child: Text(
                                    text,
                                    style: const TextStyle(
                                      fontSize: 24,
                                      color: Color(0xFFF8FAFC),
                                    ),
                                  ),
                                ),
                        ),
                      );
                    },
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 6, 14, 12),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (_corpus == _CorpusKind.serifLigatures) ...[
                        ActionChip(
                          key: const Key('hud_slice_ffi_third'),
                          label: const Text('Slice 1/3 ffi'),
                          onPressed: () => setState(() {
                            _selection = const TextRange(start: 1, end: 2);
                            _caretOffset = 2;
                            _selectionAnchor = 1;
                          }),
                        ),
                        ActionChip(
                          key: const Key('hud_slice_ffl_two_thirds'),
                          label: const Text('Slice 2/3 ffl'),
                          onPressed: () => setState(() {
                            _selection = const TextRange(start: 9, end: 11);
                            _caretOffset = 11;
                            _selectionAnchor = 9;
                          }),
                        ),
                      ] else ...[
                        ActionChip(
                          key: const Key('hud_slice_neq_two_thirds'),
                          label: const Text('Slice 2/3 !=='),
                          onPressed: () => setState(() {
                            _selection = const TextRange(start: 6, end: 8);
                            _caretOffset = 8;
                            _selectionAnchor = 6;
                          }),
                        ),
                        ActionChip(
                          key: const Key('hud_slice_arrow_half'),
                          label: const Text('Slice 1/2 =>'),
                          onPressed: () => setState(() {
                            _selection = const TextRange(start: 13, end: 14);
                            _caretOffset = 14;
                            _selectionAnchor = 13;
                          }),
                        ),
                      ],
                      const Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 6,
                        ),
                        child: Text(
                          'Click or drag directly on the 3D text surface to hit-test ligature thirds',
                          style: TextStyle(
                            fontSize: 11,
                            color: Color(0xFF94A3B8),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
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
                    'Surface & Motion Controls',
                    engine: engine,
                    fontChain: widget.fonts.codeEmojiChain,
                    fontSize: 14.0,
                    color: const Color(0xFFF8FAFC),
                  ),
                  const SizedBox(height: 10),
                  const Text(
                    'Deformer Surface',
                    style: TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final kind in _HudSurfaceKind.values)
                        ChoiceChip(
                          key: Key('hud_surface_${kind.name}'),
                          label: Text(kind.name),
                          selected: _surface == kind,
                          onSelected: (_) => setState(() => _surface = kind),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Ligature Sample',
                    style: TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      ChoiceChip(
                        key: const Key('hud_corpus_serif'),
                        label: const Text('Serif ffi / ffl'),
                        selected: _corpus == _CorpusKind.serifLigatures,
                        onSelected: (_) =>
                            _switchCorpus(_CorpusKind.serifLigatures),
                      ),
                      ChoiceChip(
                        key: const Key('hud_corpus_code'),
                        label: const Text('FiraCode !== / =>'),
                        selected: _corpus == _CorpusKind.codeLigatures,
                        onSelected: (_) =>
                            _switchCorpus(_CorpusKind.codeLigatures),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Cluster Motion Modifier',
                    style: TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final preset in _MotionPreset.values)
                        ChoiceChip(
                          key: Key('hud_motion_${preset.name}'),
                          label: Text(preset.name),
                          selected: _motionPreset == preset,
                          onSelected: (_) =>
                              setState(() => _motionPreset = preset),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (_motionPreset == _MotionPreset.cascade) ...[
                    StudioSliderRow(
                      label: 'Cascade Progress',
                      valueLabel: _cascadeProgress.toStringAsFixed(2),
                      value: _cascadeProgress,
                      min: 0.0,
                      max: 1.0,
                      onChanged: (v) => setState(() => _cascadeProgress = v),
                    ),
                    StudioSliderRow(
                      label: 'Cluster Stagger',
                      valueLabel: _cascadeStagger.toStringAsFixed(3),
                      value: _cascadeStagger,
                      min: 0.0,
                      max: 0.12,
                      onChanged: (v) => setState(() => _cascadeStagger = v),
                    ),
                  ],
                  if (_surface == _HudSurfaceKind.curvedPanel)
                    StudioSliderRow(
                      label: 'Curved Panel Arc',
                      valueLabel: '${_curveArc.toStringAsFixed(2)} rad',
                      value: _curveArc,
                      min: -1.3,
                      max: 1.3,
                      onChanged: (v) => setState(() => _curveArc = v),
                    ),
                  if (_surface == _HudSurfaceKind.wave) ...[
                    StudioSliderRow(
                      label: 'Wave Amplitude',
                      valueLabel: '${_waveAmplitude.round()} px',
                      value: _waveAmplitude,
                      min: 0.0,
                      max: 24.0,
                      onChanged: (v) => setState(() => _waveAmplitude = v),
                    ),
                    StudioSliderRow(
                      label: 'Wave Phase',
                      valueLabel: _wavePhase.toStringAsFixed(2),
                      value: _wavePhase,
                      min: 0.0,
                      max: math.pi * 2.0,
                      onChanged: (v) => setState(() => _wavePhase = v),
                    ),
                  ],
                  if (_surface == _HudSurfaceKind.planar3D)
                    StudioSliderRow(
                      label: 'Planar3D Yaw',
                      valueLabel: '${_planarYaw.toStringAsFixed(2)} rad',
                      value: _planarYaw,
                      min: -0.6,
                      max: 0.6,
                      onChanged: (v) => setState(() => _planarYaw = v),
                    ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: const Text(
                      'Animate Motion / Wave',
                      style: TextStyle(fontSize: 13),
                    ),
                    value: _animate,
                    onChanged: _toggleAnimate,
                  ),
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
