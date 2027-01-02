// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_slug/flutter_slug.dart';
import 'package:slug_font/slug_font.dart';

import 'font_loader.dart';

/// Step 4: Two-layer hardware-stenciled `SlugScene` with `SlugDeformer.pageTurn`
/// and `1x..6x` live-vector `SlugCamera` magnification.
final class Step4StenciledCurl extends StatefulWidget {
  const Step4StenciledCurl({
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
  State<Step4StenciledCurl> createState() => _Step4StenciledCurlState();
}

final class _Step4StenciledCurlState extends State<Step4StenciledCurl> {
  double _curl = 0.34;
  double _zoom = 1.0;

  late final SlugParagraphLayout _frontPage;
  late final SlugParagraphLayout _versoPage;
  late final SlugParagraphLayout _underPage;

  @override
  void initState() {
    super.initState();
    _frontPage = SlugTextLayout.layout(
      text:
          'Chapter I — Hardware Stenciled Page Curl\n\n'
          'Opaque sheets stamp monotonic 8-bit stencil IDs (255 -> 1) front to '
          'back so occluded background pixels skip fragment curve loops.\n\n'
          'Scrub the curl slider or zoom 6x along the curved cylinder horizon!',
      fontChain: widget.fonts.serifChain,
      fontSize: 19.0,
      maxWidth: 360.0,
      lineHeight: 1.42,
      textAlign: .justify,
    );
    _versoPage = SlugTextLayout.layout(
      text:
          'Verso — Mirrored Back Face\n\n'
          'Double-sided cylinder folds render independent verso typography on '
          'the overturned flap with exact screen-space Jacobians.',
      fontChain: widget.fonts.serifChain,
      fontSize: 18.0,
      maxWidth: 360.0,
      lineHeight: 1.42,
    );
    _underPage = SlugTextLayout.layout(
      text:
          'Page 2 — Underneath Layer\n\n'
          'Every pixel covered by the opaque page above is hardware-culled '
          'before slug_text.frag runs, keeping 6x vector zoom effortless 🔥',
      fontChain: widget.fonts.serifChain,
      fontSize: 19.0,
      maxWidth: 360.0,
      lineHeight: 1.42,
      textAlign: .justify,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(24.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 16.0,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text('Curl: ${(_curl * 100).round()}%'),
              SizedBox(
                width: 190.0,
                child: Slider(
                  key: const Key('step4_curl_slider'),
                  value: _curl,
                  onChanged: (v) => setState(() => _curl = v),
                ),
              ),
              Text('Zoom: ${_zoom.toStringAsFixed(1)}x'),
              SizedBox(
                width: 190.0,
                child: Slider(
                  key: const Key('step4_zoom_slider'),
                  value: _zoom,
                  min: 1.0,
                  max: 6.0,
                  onChanged: (v) => setState(() => _zoom = v),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16.0),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final size = constraints.biggest;
                const pageW = 420.0;
                const pageH = 340.0;
                final pageRect = Rect.fromLTWH(
                  (size.width - pageW) * 0.5,
                  (size.height - pageH) * 0.5,
                  pageW,
                  pageH,
                );
                final textOffset = pageRect.topLeft + const Offset(30.0, 28.0);
                return ClipRRect(
                  borderRadius: BorderRadius.circular(14.0),
                  child: SizedBox.expand(
                    child: widget.engine != null
                        ? SlugScene(
                            key: const Key('step4_slug_scene'),
                            engine: widget.engine,
                            backgroundColor: const Color(0xFF1A1714),
                            camera: SlugCamera(
                              zoom: _zoom,
                              center: pageRect.center,
                            ),
                            telemetry: widget.telemetry,
                            layers: [
                              SlugLayer(
                                deformer: const SlugDeformer.flat(),
                                layout: _underPage,
                                contentOffset: textOffset,
                                sheetColor: const Color(0xFFFAF6EE),
                                sheetRect: pageRect,
                                sheetCornerRadius: 6.0,
                                paperGrainIntensity: 0.45,
                                meshCacheKey: 'codelab_under',
                              ),
                              SlugLayer(
                                deformer: SlugDeformer.pageTurn(
                                  progress: _curl,
                                  radius: 48.0,
                                  tiltDegrees: 12.0,
                                ),
                                layout: _frontPage,
                                versoLayout: _versoPage,
                                contentOffset: textOffset,
                                sheetColor: const Color(0xFFFAF6EE),
                                backSheetColor: const Color(0xFFF0E7D8),
                                sheetRect: pageRect,
                                sheetCornerRadius: 6.0,
                                paperGrainIntensity: 0.45,
                                meshCacheKey: 'codelab_front',
                                versoMeshCacheKey: 'codelab_verso',
                              ),
                            ],
                          )
                        : ColoredBox(
                            color: const Color(0xFF1A1714),
                            child: Center(
                              child: Text(
                                'SlugEngine unavailable: ${widget.gpuError}',
                                key: const Key('step4_gpu_notice'),
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  color: Color(0xFFFCD34D),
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
