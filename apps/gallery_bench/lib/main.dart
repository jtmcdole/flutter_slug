import 'package:flutter_slug/flutter_slug.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slug_font/slug_font.dart';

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

final class _BootstrapSummary extends StatefulWidget {
  const _BootstrapSummary({required this.tuning});

  final SlugTuning tuning;

  @override
  State<_BootstrapSummary> createState() => _BootstrapSummaryState();
}

final class _BootstrapSummaryState extends State<_BootstrapSummary> {
  SlugEngine? _engine;
  SlugFontFace? _demoFont;
  String _status = 'Ready';

  @override
  void dispose() {
    _engine?.dispose();
    _demoFont?.dispose();
    super.dispose();
  }

  Future<void> _probeEngine() async {
    try {
      final created = await SlugEngine.create(tuning: widget.tuning);
      if (!mounted) {
        created.dispose();
        return;
      }
      _engine?.dispose();
      setState(() {
        _engine = created;
        _status = 'GPU Ready (${created.backend.name})';
      });
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _status = 'Init failed: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final font = _demoFont;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.auto_awesome, size: 36),
        const SizedBox(height: 12),
        Text(
          'flutter_slug Step 2 GPU Pipeline '
          '(${widget.tuning.bandCount} bands, '
          '${widget.tuning.colorRingSlots}-slot ring) — $_status',
        ),
        const SizedBox(height: 12),
        ElevatedButton(
          onPressed: _probeEngine,
          child: const Text('Probe GPU Backend'),
        ),
        if (font != null && _engine != null)
          SlugText(
            'flutter_slug',
            engine: _engine,
            style: SlugTextStyle(font: font, fontSize: 24),
          ),
      ],
    );
  }
}
