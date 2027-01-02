import 'dart:async';

import 'package:flutter_slug/flutter_slug.dart';
import 'package:material_ui/material_ui.dart';

import 'font_loader.dart';

/// Step 2: Per-cluster kinetic cascade animation with zero mesh rebuilds
/// (`meshBuildMs == 0.0`).
final class Step2KineticCascade extends StatefulWidget {
  const Step2KineticCascade({
    required this.engine,
    required this.fonts,
    required this.telemetry,
    super.key,
  });

  final SlugEngine? engine;
  final CodelabFonts fonts;
  final SlugTelemetryController telemetry;

  @override
  State<Step2KineticCascade> createState() => _Step2KineticCascadeState();
}

final class _Step2KineticCascadeState extends State<Step2KineticCascade>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    );
    unawaited(_controller.forward());
  }

  void _replay() {
    unawaited(_controller.forward(from: 0.0));
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(24.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              FilledButton.icon(
                key: const Key('step2_replay_btn'),
                onPressed: _replay,
                icon: const Icon(Icons.replay, size: 18.0),
                label: const Text('Replay Cascade'),
              ),
              const SizedBox(width: 16.0),
              Expanded(
                child: AnimatedBuilder(
                  animation: _controller,
                  builder: (context, _) => Slider(
                    key: const Key('step2_progress_slider'),
                    value: _controller.value,
                    onChanged: (v) {
                      _controller.stop();
                      _controller.value = v;
                    },
                  ),
                ),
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
                  ? AnimatedBuilder(
                      animation: _controller,
                      builder: (context, _) => SlugText(
                        'Per-cluster GPU motion 🔥\n'
                        'Zero vertex buffer rebuilds (meshBuildMs == 0.0)!',
                        key: const Key('step2_slug_text'),
                        engine: widget.engine,
                        telemetry: widget.telemetry,
                        motion: SlugGlyphMotionModifier.cascade(
                          progress: _controller.value,
                          stagger: 0.03,
                          entryOffset: const Offset(0.0, 22.0),
                          startScale: 0.72,
                        ),
                        style: SlugTextStyle(
                          fontChain: widget.fonts.serifChain,
                          fontSize: 32.0,
                          lineHeight: 1.45,
                          color: const Color(0xFFE0F2FE),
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
