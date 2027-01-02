import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_slug/flutter_slug.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slug_font/slug_font.dart';

import 'font_loader.dart';

/// Step 3: `SlugDeformer.wave` with inverse-mapped deformed `GDEF` ligature
/// tap-to-caret hit-testing.
final class Step3WaveLigatures extends StatefulWidget {
  const Step3WaveLigatures({
    required this.engine,
    required this.fonts,
    required this.telemetry,
    super.key,
  });

  static const String sampleText = 'office waffle · a !== b => c 🔥';

  final SlugEngine? engine;
  final CodelabFonts fonts;
  final SlugTelemetryController telemetry;

  @override
  State<Step3WaveLigatures> createState() => _Step3WaveLigaturesState();
}

final class _Step3WaveLigaturesState extends State<Step3WaveLigatures>
    with SingleTickerProviderStateMixin {
  late final AnimationController _wave;
  bool _useCodeFont = true;
  int _caretOffset = 19; // Inside "!==" ligature by default.
  SlugHitTestResult? _lastHit;

  @override
  void initState() {
    super.initState();
    _wave = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 4),
    );
    unawaited(_wave.repeat());
  }

  @override
  void dispose() {
    _wave.dispose();
    super.dispose();
  }

  void _onHit(SlugHitTestResult hit) {
    setState(() {
      _lastHit = hit;
      _caretOffset = hit.caret.utf16Offset;
    });
  }

  @override
  Widget build(BuildContext context) {
    final hit = _lastHit;
    final readout = hit == null
        ? 'Tap anywhere along the wave (try inside "ffi" or "!==") · caret=$_caretOffset'
        : 'utf16=${hit.caret.utf16Offset}  cluster=${hit.clusterIndex}  '
              'ligatureSlot=${hit.ligatureComponentIndex}  '
              'inside=${hit.isInsideGlyphBounds}';

    return Padding(
      padding: const EdgeInsets.all(24.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 12.0,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ChoiceChip(
                key: const Key('step3_font_code'),
                selected: _useCodeFont,
                label: const Text('FiraCode (!== =>)'),
                onSelected: (_) => setState(() => _useCodeFont = true),
              ),
              ChoiceChip(
                key: const Key('step3_font_serif'),
                selected: !_useCodeFont,
                label: const Text('EB Garamond (ffi ffl)'),
                onSelected: (_) => setState(() => _useCodeFont = false),
              ),
              Text(
                readout,
                key: const Key('step3_hit_readout'),
                style: const TextStyle(
                  fontSize: 13.0,
                  color: Color(0xFF93C5FD),
                ),
              ),
            ],
          ),
          const SizedBox(height: 24.0),
          Expanded(
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(28.0),
              decoration: BoxDecoration(
                color: const Color(0xFF131A26),
                borderRadius: BorderRadius.circular(14.0),
                border: Border.all(color: const Color(0xFF273449)),
              ),
              child: widget.engine != null
                  ? AnimatedBuilder(
                      animation: _wave,
                      builder: (context, _) => SlugText(
                        Step3WaveLigatures.sampleText,
                        key: const Key('step3_slug_text'),
                        engine: widget.engine,
                        telemetry: widget.telemetry,
                        deformer: SlugDeformer.wave(
                          amplitude: 10.0,
                          wavelength: 220.0,
                          phase: _wave.value * math.pi * 2.0,
                        ),
                        contentOffset: const Offset(12.0, 48.0),
                        caretOffset: _caretOffset,
                        caretColor: const Color(0xFFFBBF24),
                        caretWidth: 2.5,
                        selection: TextRange(
                          start: (_caretOffset - 2).clamp(
                            0,
                            Step3WaveLigatures.sampleText.length,
                          ),
                          end: _caretOffset.clamp(
                            0,
                            Step3WaveLigatures.sampleText.length,
                          ),
                        ),
                        onTapDown: _onHit,
                        onPanUpdate: _onHit,
                        style: SlugTextStyle(
                          fontChain: _useCodeFont
                              ? widget.fonts.codeChain
                              : widget.fonts.serifChain,
                          fontSize: 34.0,
                          color: const Color(0xFFF8FAFC),
                          features: const SlugFontFeatures(
                            ligatures: .contextualAndStandard,
                          ),
                        ),
                      ),
                    )
                  : const Center(
                      child: Text(
                        'Enable Impeller + flutter_gpu for live GPU output',
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}
