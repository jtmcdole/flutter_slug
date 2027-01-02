import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_slug/flutter_slug.dart';

import 'font_loader.dart';

/// Step 2: Per-cluster kinetic cascade animation with zero mesh rebuilds
/// (`meshBuildMs == 0.0`).
final class Step2KineticCascade extends StatefulWidget {
  const Step2KineticCascade({
    required this.engine,
    required this.fonts,
    required this.telemetry,
    this.gpuError,
    super.key,
  });

  final SlugEngine? engine;
  final Object? gpuError;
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
        crossAxisAlignment: CrossAxisAlignment.stretch,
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
              padding: const EdgeInsets.all(24.0),
              decoration: BoxDecoration(
                color: const Color(0xFF131A26),
                borderRadius: BorderRadius.circular(14.0),
                border: Border.all(color: const Color(0xFF273449)),
              ),
              child: SizedBox.expand(
                child: widget.engine != null
                    ? AnimatedBuilder(
                        animation: _controller,
                        builder: (context, _) => SizedBox.expand(
                          child: SlugText(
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
                        ),
                      )
                    : Center(
                        child: Text(
                          'SlugEngine unavailable: ${widget.gpuError}',
                          key: const Key('step2_gpu_notice'),
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Color(0xFFFCD34D)),
                        ),
                      ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
