import 'package:flutter_slug/flutter_slug.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  runApp(const GalleryBenchApp());
}

/// Showcase and Perfetto benchmark shell for `flutter_slug`.
final class GalleryBenchApp extends StatelessWidget {
  /// Creates the gallery and benchmark application root.
  const GalleryBenchApp({super.key});

  @override
  Widget build(BuildContext context) {
    const tuning = SlugTuning.autoRetained;
    return MaterialApp(
      title: 'flutter_slug Gallery & Bench',
      theme: ThemeData.dark(useMaterial3: true),
      home: const Scaffold(
        body: Center(
          child: ColoredBox(
            color: Color(0xFF1E1A16),
            child: Padding(
              padding: EdgeInsets.all(24),
              child: _BootstrapSummary(tuning: tuning),
            ),
          ),
        ),
      ),
    );
  }
}

final class _BootstrapSummary extends StatelessWidget {
  const _BootstrapSummary({required this.tuning});

  final SlugTuning tuning;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.auto_awesome, size: 36),
        const SizedBox(height: 12),
        Text(
          'flutter_slug Step 0 Bootstrap '
          '(${tuning.bandCount} bands, ${tuning.colorRingSlots}-slot ring)',
        ),
      ],
    );
  }
}
