import 'dart:async';

import 'package:flutter_slug/flutter_slug.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slug_font/slug_font.dart';

import '../font_file_loader.dart';
import '../studio_assets.dart';
import '../studio_widgets.dart';

/// Tab 4: Runtime `.ttf`/`.otf` Font Loader & OpenType Feature Lab.
///
/// Lets users drop or load any font bytes into [SlugFontFace.loadFromBytes],
/// compose emoji fallback chains, and toggle strongly-typed [SlugFontFeatures]
/// and variable font axes (`wght`, `slnt`, `GRAD`).
final class FontLabTab extends StatefulWidget {
  /// Creates Tab 4 of the gallery studio.
  const FontLabTab({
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
  State<FontLabTab> createState() => _FontLabTabState();
}

final class _FontLabTabState extends State<FontLabTab> {
  final TextEditingController _sampleController = TextEditingController(
    text:
        'office waffle 0123456789\n'
        'a !== b => c -> d <= e\n'
        'Small Caps & Slashed 0 🔥🚀🎫❤️',
  );
  final TextEditingController _pathController = TextEditingController();

  String _selectedPresetId = 'fira_code';
  String _activeFontName = 'Fira Code (Variable Ligature Mono)';
  SlugFontFace? _customFace;
  String? _statusMessage;
  bool _loadingFile = false;

  bool _fallbackColrV1 = true;
  bool _fallbackColrV0 = true;
  bool _fallbackCbdt = true;

  SlugLigatureMode _ligatureMode = .contextualAndStandard;
  SlugNumericFigure _numericFigure = .defaultFigure;
  bool _kerning = true;
  bool _smallCaps = false;
  bool _slashedZero = false;
  final Set<int> _stylisticSets = {};

  bool _useWeightAxis = true;
  double _weight = 500.0;
  bool _useSlantAxis = false;
  double _slant = -6.0;
  bool _useGradeAxis = false;
  double _grade = 40.0;
  double _fontSize = 32.0;

  late final List<SystemFontCandidate> _systemFonts;
  VoidCallback? _detachWebDrop;

  @override
  void initState() {
    super.initState();
    _systemFonts = StudioFontFileLoader.discoverSystemFonts();
    _detachWebDrop = StudioFontFileLoader.attachWebDropListener(
      onFontLoaded: (file) => unawaited(_activateLoadedFile(file)),
      onError: (msg) {
        if (!mounted) return;
        setState(() => _statusMessage = msg);
      },
    );
  }

  @override
  void dispose() {
    _detachWebDrop?.call();
    _customFace?.dispose();
    _sampleController.dispose();
    _pathController.dispose();
    super.dispose();
  }

  SlugFontFace get _primaryFace {
    if (_customFace != null) return _customFace!;
    return switch (_selectedPresetId) {
      'eb_garamond' => widget.fonts.ebGaramond,
      'fira_code' => widget.fonts.firaCode,
      'noto_colr_v1' => widget.fonts.notoColrV1,
      'twemoji_colr_v0' => widget.fonts.twemojiV0,
      'noto_cbdt' => widget.fonts.notoCbdt,
      _ => widget.fonts.firaCode,
    };
  }

  SlugFontChain get _activeChain {
    final primary = _primaryFace;
    final fallbacks = <SlugFontFace>[
      if (_fallbackColrV1 && primary.faceId != widget.fonts.notoColrV1.faceId)
        widget.fonts.notoColrV1,
      if (_fallbackColrV0 && primary.faceId != widget.fonts.twemojiV0.faceId)
        widget.fonts.twemojiV0,
      if (_fallbackCbdt && primary.faceId != widget.fonts.notoCbdt.faceId)
        widget.fonts.notoCbdt,
    ];
    return SlugFontChain(primary: primary, fallbacks: fallbacks);
  }

  SlugFontFeatures get _activeFeatures => SlugFontFeatures(
    ligatures: _ligatureMode,
    numericFigure: _numericFigure,
    kerning: _kerning,
    smallCaps: _smallCaps,
    slashedZero: _slashedZero,
    extras: [
      for (final s in _stylisticSets) SlugOpenTypeFeature.stylisticSet(s),
    ],
  );

  List<SlugFontVariation> get _activeVariations => [
    if (_useWeightAxis)
      SlugFontVariation.weight(((_weight / 25.0).round() * 25).toDouble()),
    if (_useSlantAxis) SlugFontVariation.slant(_slant.roundToDouble()),
    if (_useGradeAxis) SlugFontVariation.grade(_grade.roundToDouble()),
  ];

  Future<void> _activateLoadedFile(LoadedFontFile file) async {
    setState(() {
      _loadingFile = true;
      _statusMessage = 'Loading ${file.name}...';
    });
    try {
      final loaded = await SlugFontFace.loadFromBytes(file.bytes);
      if (!mounted) {
        loaded.dispose();
        return;
      }
      final prev = _customFace;
      setState(() {
        _customFace = loaded;
        _activeFontName = '${file.name} (${file.bytes.length} bytes)';
        _statusMessage = 'Loaded ${file.name} (faceId=${loaded.faceId})';
        _loadingFile = false;
      });
      prev?.dispose();
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingFile = false;
        _statusMessage = 'Failed to parse font: $e';
      });
    }
  }

  Future<void> _pickBrowserFont() async {
    try {
      final loaded = await StudioFontFileLoader.pickFromBrowser();
      if (loaded != null) {
        await _activateLoadedFile(loaded);
      }
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _statusMessage = 'Browser picker error: $e');
    }
  }

  Future<void> _loadLocalPath(String path) async {
    try {
      final loaded = await StudioFontFileLoader.loadFromPath(path);
      await _activateLoadedFile(loaded);
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _statusMessage = 'Path load error: $e');
    }
  }

  void _selectPreset(BundledFontPreset preset) {
    final prev = _customFace;
    setState(() {
      _customFace = null;
      _selectedPresetId = preset.id;
      _activeFontName = preset.label;
      _useWeightAxis = preset.supportsWeightAxis;
      _statusMessage = 'Switched to bundled preset: ${preset.label}';
    });
    prev?.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final engine = widget.engine;
    final primary = _primaryFace;
    final metrics = primary.metrics;
    final features = _activeFeatures;
    final variations = _activeVariations;
    final sampleText = _sampleController.text;

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 920;

        final previewPane = Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              StudioControlCard(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Wrap(
                      spacing: 12,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        SlugLabel(
                          'Active: $_activeFontName',
                          engine: engine,
                          fontChain: widget.fonts.codeEmojiChain,
                          fontSize: 13.0,
                          color: const Color(0xFF7DD3FC),
                        ),
                        Text(
                          'faceId=${primary.faceId} · upem=${metrics.upem} · '
                          'asc=${metrics.ascender.toStringAsFixed(2)} · '
                          'desc=${metrics.descender.toStringAsFixed(2)}',
                          style: const TextStyle(
                            fontSize: 11,
                            color: Color(0xFF94A3B8),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      key: const Key('font_lab_sample_input'),
                      controller: _sampleController,
                      maxLines: 2,
                      style: const TextStyle(fontSize: 13),
                      decoration: const InputDecoration(
                        labelText: 'Sample Text (Live HarfBuzz Shaping)',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                    if (_statusMessage != null) ...[
                      const SizedBox(height: 6),
                      Text(
                        _statusMessage!,
                        style: const TextStyle(
                          fontSize: 11,
                          color: Color(0xFFFBBF24),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Expanded(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: const Color(0xFF0E1420),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: const Color(0xFF2B3548)),
                  ),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(24),
                    child: engine != null && !engine.isDisposed
                        ? SlugText(
                            sampleText.isEmpty ? ' ' : sampleText,
                            key: const Key('font_lab_slug_preview'),
                            engine: engine,
                            tuning: widget.tuning,
                            telemetry: widget.telemetry,
                            style: SlugTextStyle(
                              fontChain: _activeChain,
                              fontSize: _fontSize,
                              color: const Color(0xFFF8FAFC),
                              features: features,
                              variations: variations,
                              lineHeight: 1.46,
                            ),
                          )
                        : Text(
                            sampleText,
                            style: TextStyle(
                              fontSize: _fontSize,
                              color: const Color(0xFFF8FAFC),
                            ),
                          ),
                  ),
                ),
              ),
            ],
          ),
        );

        final controlsPane = SizedBox(
          width: wide ? 350 : double.infinity,
          child: SingleChildScrollView(
            child: StudioControlCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  SlugLabel(
                    'Font Loader & OpenType Lab',
                    engine: engine,
                    fontChain: widget.fonts.codeEmojiChain,
                    fontSize: 14.0,
                    color: const Color(0xFFF8FAFC),
                  ),
                  const SizedBox(height: 10),
                  if (StudioFontFileLoader.supportsBrowserPicker)
                    FilledButton.icon(
                      key: const Key('font_lab_web_picker'),
                      onPressed: _loadingFile ? null : _pickBrowserFont,
                      icon: const Icon(Icons.upload_file, size: 18),
                      label: const Text('Choose or Drop .ttf / .otf File'),
                    ),
                  if (StudioFontFileLoader.supportsLocalPath) ...[
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            key: const Key('font_lab_path_input'),
                            controller: _pathController,
                            style: const TextStyle(fontSize: 12),
                            decoration: const InputDecoration(
                              hintText: 'Path to local .ttf / .otf file',
                              isDense: true,
                              border: OutlineInputBorder(),
                            ),
                            onSubmitted: _loadLocalPath,
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(
                          key: const Key('font_lab_load_path_btn'),
                          onPressed: _loadingFile
                              ? null
                              : () => _loadLocalPath(_pathController.text),
                          child: const Text('Load'),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 10),
                  const Text(
                    'Bundled Presets',
                    style: TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final preset in StudioFontBundle.presets)
                        ChoiceChip(
                          key: Key('font_preset_${preset.id}'),
                          label: Text(
                            preset.label.split(' (').first,
                            style: const TextStyle(fontSize: 12),
                          ),
                          selected:
                              _customFace == null &&
                              _selectedPresetId == preset.id,
                          onSelected: (_) => _selectPreset(preset),
                        ),
                    ],
                  ),
                  if (_systemFonts.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    const Text(
                      'Local System Fonts',
                      style: TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final sys in _systemFonts)
                          ActionChip(
                            label: Text(
                              sys.label,
                              style: const TextStyle(fontSize: 11),
                            ),
                            onPressed: _loadingFile
                                ? null
                                : () => _loadLocalPath(sys.path),
                          ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 12),
                  const Text(
                    'Fallback Emoji Chain',
                    style: TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      FilterChip(
                        label: const Text('COLRv1'),
                        selected: _fallbackColrV1,
                        onSelected: (v) => setState(() => _fallbackColrV1 = v),
                      ),
                      FilterChip(
                        label: const Text('COLRv0'),
                        selected: _fallbackColrV0,
                        onSelected: (v) => setState(() => _fallbackColrV0 = v),
                      ),
                      FilterChip(
                        label: const Text('CBDT PNG'),
                        selected: _fallbackCbdt,
                        onSelected: (v) => setState(() => _fallbackCbdt = v),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'SlugLigatureMode',
                    style: TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final mode in SlugLigatureMode.values)
                        ChoiceChip(
                          key: Key('font_liga_${mode.name}'),
                          label: Text(
                            mode.name,
                            style: const TextStyle(fontSize: 11),
                          ),
                          selected: _ligatureMode == mode,
                          onSelected: (_) =>
                              setState(() => _ligatureMode = mode),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  const Text(
                    'SlugNumericFigure',
                    style: TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final fig in SlugNumericFigure.values)
                        ChoiceChip(
                          label: Text(
                            fig.name,
                            style: const TextStyle(fontSize: 11),
                          ),
                          selected: _numericFigure == fig,
                          onSelected: (_) =>
                              setState(() => _numericFigure = fig),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      FilterChip(
                        label: const Text('kern'),
                        selected: _kerning,
                        onSelected: (v) => setState(() => _kerning = v),
                      ),
                      FilterChip(
                        key: const Key('font_feat_smcp'),
                        label: const Text('smallCaps'),
                        selected: _smallCaps,
                        onSelected: (v) => setState(() => _smallCaps = v),
                      ),
                      FilterChip(
                        key: const Key('font_feat_zero'),
                        label: const Text('slashedZero'),
                        selected: _slashedZero,
                        onSelected: (v) => setState(() => _slashedZero = v),
                      ),
                      for (var s = 1; s <= 5; s++)
                        FilterChip(
                          key: Key('font_feat_ss0$s'),
                          label: Text('ss0$s'),
                          selected: _stylisticSets.contains(s),
                          onSelected: (v) => setState(() {
                            if (v) {
                              _stylisticSets.add(s);
                            } else {
                              _stylisticSets.remove(s);
                            }
                          }),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  StudioSliderRow(
                    label: 'Font Size',
                    valueLabel: '${_fontSize.round()} px',
                    value: _fontSize,
                    min: 18.0,
                    max: 68.0,
                    onChanged: (v) => setState(() => _fontSize = v),
                  ),
                  Row(
                    children: [
                      Checkbox(
                        value: _useWeightAxis,
                        onChanged: (v) =>
                            setState(() => _useWeightAxis = v ?? false),
                      ),
                      Expanded(
                        child: StudioSliderRow(
                          label: 'wght',
                          valueLabel:
                              '${((_weight / 25.0).round() * 25).clamp(100, 900)}',
                          value: _weight,
                          min: 100.0,
                          max: 900.0,
                          divisions: 32,
                          onChanged: _useWeightAxis
                              ? (v) => setState(() => _weight = v)
                              : null,
                        ),
                      ),
                    ],
                  ),
                  Row(
                    children: [
                      Checkbox(
                        value: _useSlantAxis,
                        onChanged: (v) =>
                            setState(() => _useSlantAxis = v ?? false),
                      ),
                      Expanded(
                        child: StudioSliderRow(
                          label: 'slnt',
                          valueLabel: '${_slant.round()}°',
                          value: _slant,
                          min: -15.0,
                          max: 0.0,
                          divisions: 15,
                          onChanged: _useSlantAxis
                              ? (v) => setState(() => _slant = v)
                              : null,
                        ),
                      ),
                    ],
                  ),
                  Row(
                    children: [
                      Checkbox(
                        value: _useGradeAxis,
                        onChanged: (v) =>
                            setState(() => _useGradeAxis = v ?? false),
                      ),
                      Expanded(
                        child: StudioSliderRow(
                          label: 'GRAD',
                          valueLabel: '${_grade.round()}',
                          value: _grade,
                          min: -50.0,
                          max: 150.0,
                          divisions: 20,
                          onChanged: _useGradeAxis
                              ? (v) => setState(() => _grade = v)
                              : null,
                        ),
                      ),
                    ],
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
              children: [previewPane, const SizedBox(width: 14), controlsPane],
            ),
          );
        }
        return Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            children: [
              previewPane,
              const SizedBox(height: 12),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 280),
                child: controlsPane,
              ),
            ],
          ),
        );
      },
    );
  }
}
