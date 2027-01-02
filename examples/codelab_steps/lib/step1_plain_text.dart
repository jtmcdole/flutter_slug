import 'package:flutter_slug/flutter_slug.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slug_font/slug_font.dart';

import 'font_loader.dart';

/// Step 1: Plain GPU vector text using `SlugTuning.autoRetained` (0 GPU draws
/// on Frame 2+).
final class Step1PlainText extends StatefulWidget {
  const Step1PlainText({
    required this.engine,
    required this.fonts,
    required this.telemetry,
    super.key,
  });

  final SlugEngine? engine;
  final CodelabFonts fonts;
  final SlugTelemetryController telemetry;

  @override
  State<Step1PlainText> createState() => _Step1PlainTextState();
}

final class _Step1PlainTextState extends State<Step1PlainText> {
  bool _showCacheOverlay = true;
  int _repaintNonce = 0;

  @override
  void initState() {
    super.initState();
    // Trigger one follow-up frame so the telemetry bar displays Frame 2's
    // retainedCache promotion (0 GPU draws) immediately on arrival.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _repaintNonce++);
    });
  }

  @override
  Widget build(BuildContext context) {
    final tuning = SlugTuning(
      renderPolicy: .autoRetained,
      debugOverlay: _showCacheOverlay ? .cacheStatus : .none,
    );
    return Padding(
      padding: const EdgeInsets.all(24.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 12.0,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FilterChip(
                key: const Key('step1_cache_overlay_toggle'),
                selected: _showCacheOverlay,
                label: const Text('Show Cache Status Overlay'),
                onSelected: (v) => setState(() => _showCacheOverlay = v),
              ),
              OutlinedButton(
                key: const Key('step1_present_frame_btn'),
                onPressed: () => setState(() => _repaintNonce++),
                child: Text('Present Next Frame (#${_repaintNonce + 1})'),
              ),
            ],
          ),
          const SizedBox(height: 24.0),
          Expanded(
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(24.0),
              decoration: BoxDecoration(
                color: const Color(0xFF131A26),
                borderRadius: BorderRadius.circular(14.0),
                border: Border.all(color: const Color(0xFF273449)),
              ),
              child: widget.engine != null
                  ? SlugText(
                      'office waffle · 0123456789 🔥✨\n'
                      'Frame 1 evaluates quadratic Beziers on the GPU.\n'
                      'Frame 2+ presents from retainedCache with 0 GPU draws.',
                      key: const Key('step1_slug_text'),
                      engine: widget.engine,
                      tuning: tuning,
                      telemetry: widget.telemetry,
                      style: SlugTextStyle(
                        fontChain: widget.fonts.serifChain,
                        fontSize: 30.0,
                        lineHeight: 1.45,
                        color: const Color(0xFFF8FAFC),
                        features: const SlugFontFeatures(
                          ligatures: .contextualAndStandard,
                          numericFigure: .liningTabular,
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
