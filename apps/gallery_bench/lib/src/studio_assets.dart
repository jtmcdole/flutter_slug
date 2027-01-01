import 'package:flutter/services.dart' show Uint8List, rootBundle;
import 'package:slug_font/slug_font.dart';
import 'package:slug_test_fonts/slug_test_fonts.dart';

/// Metadata describing one bundled showcase font asset.
final class BundledFontPreset {
  /// Creates a bundled font preset descriptor.
  const BundledFontPreset({
    required this.id,
    required this.label,
    required this.assetPath,
    required this.supportsWeightAxis,
  });

  /// Stable identifier for UI selection.
  final String id;

  /// Human-readable font label.
  final String label;

  /// Asset bundle path under `packages/slug_test_fonts/fonts/`.
  final String assetPath;

  /// Whether this font ships an OpenType `wght` variable axis.
  final bool supportsWeightAxis;
}

/// Bundled open-licensed fonts shared across all `gallery_bench` showcase tabs.
final class StudioFontBundle {
  StudioFontBundle._({
    required this.ebGaramond,
    required this.ebGaramondBytes,
    required this.firaCode,
    required this.firaCodeBytes,
    required this.firaCodeMedium,
    required this.firaCodeBold,
    required this.twemojiV0,
    required this.twemojiV0Bytes,
    required this.notoColrV1,
    required this.notoColrV1Bytes,
    required this.notoCbdt,
    required this.notoCbdtBytes,
  }) : serifEmojiChain = SlugFontChain(
         primary: ebGaramond,
         fallbacks: [notoColrV1, twemojiV0, notoCbdt],
       ),
       codeEmojiChain = SlugFontChain(
         primary: firaCodeMedium,
         fallbacks: [notoColrV1, twemojiV0, notoCbdt],
       ),
       codeBoldEmojiChain = SlugFontChain(
         primary: firaCodeBold,
         fallbacks: [notoColrV1, twemojiV0, notoCbdt],
       ),
       codeV0Chain = SlugFontChain(
         primary: firaCode,
         fallbacks: [twemojiV0, notoColrV1],
       ),
       codeCbdtChain = SlugFontChain(
         primary: firaCode,
         fallbacks: [notoCbdt, notoColrV1],
       );

  /// Available bundled font presets for Tab 4's OpenType feature lab.
  static const List<BundledFontPreset> presets = [
    BundledFontPreset(
      id: 'eb_garamond',
      label: 'EB Garamond (Variable Serif)',
      assetPath: '${SlugTestFonts.assetPrefix}${SlugTestFonts.ebGaramond}',
      supportsWeightAxis: true,
    ),
    BundledFontPreset(
      id: 'fira_code',
      label: 'Fira Code (Variable Ligature Mono)',
      assetPath: '${SlugTestFonts.assetPrefix}${SlugTestFonts.firaCode}',
      supportsWeightAxis: true,
    ),
    BundledFontPreset(
      id: 'noto_colr_v1',
      label: 'Noto Color Emoji (COLRv1)',
      assetPath: '${SlugTestFonts.assetPrefix}${SlugTestFonts.notoColrV1}',
      supportsWeightAxis: false,
    ),
    BundledFontPreset(
      id: 'twemoji_colr_v0',
      label: 'Twemoji Mozilla (COLRv0)',
      assetPath: '${SlugTestFonts.assetPrefix}${SlugTestFonts.twemojiColrV0}',
      supportsWeightAxis: false,
    ),
    BundledFontPreset(
      id: 'noto_cbdt',
      label: 'Noto Color Emoji (CBDT PNG)',
      assetPath: '${SlugTestFonts.assetPrefix}${SlugTestFonts.notoCbdt}',
      supportsWeightAxis: false,
    ),
  ];

  /// Loads all five bundled fonts through HarfBuzz (FFI on IO, Wasm on Web).
  static Future<StudioFontBundle> load() async {
    final results = await Future.wait<Uint8List>([
      _loadAssetBytes(SlugTestFonts.assetPath(SlugTestFonts.ebGaramond)),
      _loadAssetBytes(SlugTestFonts.assetPath(SlugTestFonts.firaCode)),
      _loadAssetBytes(SlugTestFonts.assetPath(SlugTestFonts.twemojiColrV0)),
      _loadAssetBytes(SlugTestFonts.assetPath(SlugTestFonts.notoColrV1)),
      _loadAssetBytes(SlugTestFonts.assetPath(SlugTestFonts.notoCbdt)),
    ]);

    final ebBytes = results[0];
    final firaBytes = results[1];
    final twBytes = results[2];
    final v1Bytes = results[3];
    final cbdtBytes = results[4];

    final faces = await Future.wait<SlugFontFace>([
      SlugFontFace.loadFromBytes(ebBytes),
      SlugFontFace.loadFromBytes(
        firaBytes,
        variations: const [SlugFontVariation.weight(400)],
      ),
      SlugFontFace.loadFromBytes(twBytes),
      SlugFontFace.loadFromBytes(v1Bytes),
      SlugFontFace.loadFromBytes(cbdtBytes),
    ]);

    final eb = faces[0];
    final fira = faces[1];
    final tw = faces[2];
    final v1 = faces[3];
    final cbdt = faces[4];

    final firaMedium = fira.withVariations(const [
      SlugFontVariation.weight(500),
    ]);
    final firaBold = fira.withVariations(const [
      SlugFontVariation.weight(700),
    ]);

    return StudioFontBundle._(
      ebGaramond: eb,
      ebGaramondBytes: ebBytes,
      firaCode: fira,
      firaCodeBytes: firaBytes,
      firaCodeMedium: firaMedium,
      firaCodeBold: firaBold,
      twemojiV0: tw,
      twemojiV0Bytes: twBytes,
      notoColrV1: v1,
      notoColrV1Bytes: v1Bytes,
      notoCbdt: cbdt,
      notoCbdtBytes: cbdtBytes,
    );
  }

  static Future<Uint8List> _loadAssetBytes(String assetPath) async {
    final data = await rootBundle.load(assetPath);
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  }

  /// Primary EB Garamond serif face.
  final SlugFontFace ebGaramond;

  /// Raw TrueType bytes for [ebGaramond].
  final Uint8List ebGaramondBytes;

  /// Regular weight (400) Fira Code monospace face.
  final SlugFontFace firaCode;

  /// Raw TrueType bytes for [firaCode].
  final Uint8List firaCodeBytes;

  /// Medium weight (500) Fira Code sibling sharing the underlying font blob.
  final SlugFontFace firaCodeMedium;

  /// Bold weight (700) Fira Code sibling sharing the underlying font blob.
  final SlugFontFace firaCodeBold;

  /// Twemoji Mozilla `COLRv0` flat vector color emoji face.
  final SlugFontFace twemojiV0;

  /// Raw TrueType bytes for [twemojiV0].
  final Uint8List twemojiV0Bytes;

  /// Noto Color Emoji `COLRv1` gradient vector color emoji face.
  final SlugFontFace notoColrV1;

  /// Raw TrueType bytes for [notoColrV1].
  final Uint8List notoColrV1Bytes;

  /// Noto Color Emoji `CBDT` embedded PNG strike face.
  final SlugFontFace notoCbdt;

  /// Raw TrueType bytes for [notoCbdt].
  final Uint8List notoCbdtBytes;

  /// Serif prose chain falling back through `COLRv1` -> `COLRv0` -> `CBDT`.
  final SlugFontChain serifEmojiChain;

  /// Medium monospace chain falling back through `COLRv1` -> `COLRv0` -> `CBDT`.
  final SlugFontChain codeEmojiChain;

  /// Bold monospace chain falling back through `COLRv1` -> `COLRv0` -> `CBDT`.
  final SlugFontChain codeBoldEmojiChain;

  /// Monospace chain prioritizing `COLRv0` Twemoji layers.
  final SlugFontChain codeV0Chain;

  /// Monospace chain prioritizing `CBDT` PNG strikes.
  final SlugFontChain codeCbdtChain;

  bool _disposed = false;

  /// Returns raw font bytes for the bundled preset identified by [presetId].
  Uint8List bytesForPreset(String presetId) => switch (presetId) {
    'eb_garamond' => ebGaramondBytes,
    'fira_code' => firaCodeBytes,
    'noto_colr_v1' => notoColrV1Bytes,
    'twemoji_colr_v0' => twemojiV0Bytes,
    'noto_cbdt' => notoCbdtBytes,
    _ => ebGaramondBytes,
  };

  /// Releases all HarfBuzz font handles owned by this bundle.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    ebGaramond.dispose();
    firaCodeMedium.dispose();
    firaCodeBold.dispose();
    firaCode.dispose();
    twemojiV0.dispose();
    notoColrV1.dispose();
    notoCbdt.dispose();
  }
}

/// Public-domain book spread content derived from Dashiell Hammett's
/// *The Maltese Falcon* (Chapter I, 1930) enriched with smart quotes,
/// serif `ffi`/`ffl` ligatures, and inline `COLRv1` color emojis.
final class BookPageContent {
  /// Creates an immutable book page specification.
  const BookPageContent({
    required this.folio,
    required this.frontText,
    required this.versoText,
  });

  /// Display folio number for the header bar.
  final String folio;

  /// Primary recto prose rendered on the front face of the leaf.
  final String frontText;

  /// Verso folio text rendered mirrored across the overturned cylinder crest.
  final String versoText;
}

/// Curated multi-page reader corpus for Tab 1.
abstract final class MalteseFalconCorpus {
  /// Ordered book pages supporting interactive forward and backward page turns.
  static const List<BookPageContent> pages = [
    BookPageContent(
      folio: 'Folio I · Spade & Archer',
      frontText:
          'CHAPTER I  ✨  SPADE & ARCHER\n\n'
          'Samuel Spade’s jaw was long and bony, his chin a jutting v under '
          'the more flexible v of his mouth. His nostrils curved back to make '
          'another, smaller, v. His yellow-grey eyes were horizontal, and his '
          'pale brown hair grew down from high flat temples in a point on his '
          'forehead.\n\n'
          'He said to Effie Perine: “Yes, sweetheart?”\n\n'
          'She finished shutting the office door behind her, leaned against '
          'the frosted panel, and said: “There’s a girl wants to see you. '
          'Her name’s Wonderly.” 🔥',
      versoText:
          'VERSO FOLIO I  ·  SLUG CYLINDER CREST ✨\n\n'
          'Across the grazing horizon of the rolling paper leaf, reversed '
          'verso coordinates unfold cleanly through closed-form Jacobians. '
          'Every delicate serif bracket, muffled waffle ligature, and inline '
          '🔥 COLRv1 emoji evaluates live from quadratic Bezier curves with '
          'zero bitmap upscaling blur.',
    ),
    BookPageContent(
      folio: 'Folio II · Miss Wonderly',
      frontText:
          '“A customer?” Spade asked, tilting back in his oak swivel-chair.\n\n'
          '“I guess so. You’ll want to see her anyway: she’s a knockout.”\n\n'
          '“Shoo her in, darling,” said Spade. “Shoo her in.”\n\n'
          'Effie Perine opened the door again, following it back into the '
          'outer office, standing with a hand on the brass knob while saying: '
          '“Will you come in, Miss Wonderly?”\n\n'
          'A voice said, “Thank you,” so softly that only the purest '
          'articulation made the words intelligible, and a young woman came '
          'through the doorway with cobalt-blue eyes. 🎫',
      versoText:
          'VERSO FOLIO II  ·  HARDWARE STENCIL PASS 🎫\n\n'
          'Opaque paper sheets stamp disjoint hardware stencil bits from '
          'front to back before ink shading begins. Occluded pixels behind '
          'the overturned flap never enter slug_text.frag’s 16-band curve '
          'loops, keeping fill cost bounded even at 6x magnification.',
    ),
    BookPageContent(
      folio: 'Folio III · The Outer Office',
      frontText:
          'The tappity-tap-tap and the thin bell and muffled whir of Effie '
          'Perine’s typewriting drifted through the closed mahogany door. '
          'Somewhere in a neighboring office a power-driven machine vibrated '
          'dully through the floor.\n\n'
          'On Spade’s desk a limp cigarette smoldered in a brass tray filled '
          'with fine grey flakes, while warm coffee and waffle aroma drifted '
          'up from the corner bakery. A buff-curtained window, eight inches '
          'open, stirred the papers on the green blotter. 🚀\n\n'
          '“Won’t you sit down?” Spade murmured, watching her gloved hands.',
      versoText:
          'VERSO FOLIO III  ·  ANISOTROPIC DILATION 🚀\n\n'
          'Each glyph quad subdivides into an LOD1 4x1 strip with outward '
          '0.75px screen-space Jacobian dilation applied strictly on outer '
          'hull edges. Interior vertices keep zero dilation so neighboring '
          'cells meet seamlessly across steep cylinder curvature.',
    ),
    BookPageContent(
      folio: 'Folio IV · Pure Vector Finale',
      frontText:
          'CHAPTER II  🔥  PURE GPU TYPOGRAPHY\n\n'
          'Zoom 3x or 6x directly onto the rolling cylinder horizon above to '
          'inspect difficult ffi, ffl, and fi ligatures alongside radiant '
          'COLRv1 vector emojis ✨ 🚀 🎫.\n\n'
          'Notice how top-level fwidth(v_emCoord) derivatives stay crisp '
          'across Vulkan, Metal, D3D11/ANGLE, and WebGL2 OffscreenCanvas '
          'without falling back to Flutter’s TextPainter or PlatformViews.\n\n'
          'Drag left or right to spring smoothly across every folio leaf.',
      versoText:
          'COLOPHON  ·  FLUTTER_SLUG STUDIO ❤️\n\n'
          'Typeset live via HarfBuzz FFI / Wasm shaping, 4096-wide RGBA32F '
          'curve and RGBA8 band atlases, and bounded 4-slot color ring '
          'targets with immediate transient ui.Image disposal.',
    ),
  ];
}
