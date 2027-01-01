import 'package:flutter_slug/flutter_slug.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slug_font/slug_font.dart';

/// Renders crisp GPU typography through [SlugText] whenever [engine] and
/// [fontChain] are available, falling back to a plain Flutter [Text] widget
/// only when running inside a non-GPU headless test runner.
final class SlugLabel extends StatelessWidget {
  /// Creates a GPU-backed studio label.
  const SlugLabel(
    this.text, {
    required this.engine,
    required this.fontChain,
    this.fontSize = 14.0,
    this.color = const Color(0xFFF1F5F9),
    this.features = const SlugFontFeatures(),
    this.variations = const [],
    this.tuning = SlugTuning.autoRetained,
    super.key,
  });

  /// Display text rendered by Slug.
  final String text;

  /// Active shared GPU engine, or `null` while loading / in non-GPU tests.
  final SlugEngine? engine;

  /// Font chain backing this label, or `null` while loading.
  final SlugFontChain? fontChain;

  /// Font size in logical pixels.
  final double fontSize;

  /// Ink color.
  final Color color;

  /// OpenType feature switches.
  final SlugFontFeatures features;

  /// Variable font axis overrides.
  final List<SlugFontVariation> variations;

  /// Rendering policy for this label (defaults to `autoRetained` so static
  /// studio titles and telemetry strips cost zero fragment ALU when idle).
  final SlugTuning tuning;

  @override
  Widget build(BuildContext context) {
    final activeEngine = engine;
    final chain = fontChain;
    if (activeEngine == null || activeEngine.isDisposed || chain == null) {
      return Text(
        text,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: fontSize, color: color),
      );
    }

    return SlugText(
      text,
      engine: activeEngine,
      tuning: tuning,
      style: SlugTextStyle(
        fontChain: chain,
        fontSize: fontSize,
        color: color,
        features: features,
        variations: variations,
      ),
    );
  }
}

/// Compact dark control panel container shared across showcase tabs.
final class StudioControlCard extends StatelessWidget {
  /// Creates a styled studio control card.
  const StudioControlCard({
    required this.child,
    this.padding = const EdgeInsets.all(14),
    super.key,
  });

  /// Content inside the control panel.
  final Widget child;

  /// Inner card padding.
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xFF171C26),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: Color(0xFF2B3548)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(padding: padding, child: child),
    );
  }
}

/// Labeled slider row for studio controls.
final class StudioSliderRow extends StatelessWidget {
  /// Creates a compact labeled slider control.
  const StudioSliderRow({
    required this.label,
    required this.valueLabel,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.divisions,
    this.sliderKey,
    super.key,
  });

  /// Parameter name.
  final String label;

  /// Formatted numeric readout.
  final String valueLabel;

  /// Active slider value.
  final double value;

  /// Minimum slider value.
  final double min;

  /// Maximum slider value.
  final double max;

  /// Optional discrete division count.
  final int? divisions;

  /// Callback invoked on drag/change.
  final ValueChanged<double>? onChanged;

  /// Optional widget key applied to the inner [Slider].
  final Key? sliderKey;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12,
                  color: Color(0xFF94A3B8),
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              valueLabel,
              style: const TextStyle(
                fontSize: 12,
                color: Color(0xFFE2E8F0),
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 3,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
            overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
          ),
          child: Slider(
            key: sliderKey,
            value: value.clamp(min, max),
            min: min,
            max: max,
            divisions: divisions,
            onChanged: onChanged,
          ),
        ),
      ],
    );
  }
}
