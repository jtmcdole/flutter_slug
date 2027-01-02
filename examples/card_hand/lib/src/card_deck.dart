import 'dart:math' as math;

import 'package:flutter/foundation.dart'
    show LicenseEntryWithLineBreaks, LicenseRegistry;
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter/widgets.dart' show Color, Offset, Rect, Size;
import 'package:flutter_slug/flutter_slug.dart';
import 'package:slug_font/slug_font.dart';
import 'package:slug_test_fonts/slug_test_fonts.dart';
import 'package:vector_math/vector_math_64.dart' show Matrix4, Vector4;

/// Static face specification for one Balatro-style opaque vector card.
final class PlayingCardSpec {
  const PlayingCardSpec({
    required this.id,
    required this.rank,
    required this.suit,
    required this.title,
    required this.effect,
    required this.bonus,
    required this.sheetColor,
    required this.borderColor,
    required this.inkColor,
  });

  final int id;
  final String rank;
  final String suit;
  final String title;
  final String effect;
  final String bonus;
  final Color sheetColor;
  final Color borderColor;
  final Color inkColor;
}

/// Pre-laid-out deck of 24 distinct opaque cards plus 3D fan layout & hit math.
final class CardDeckController {
  CardDeckController({
    required SlugFontFace serifRegular,
    required SlugFontFace serifBold,
    required SlugFontFace codeFace,
    required SlugFontFace colrV1,
    required SlugFontFace colrV0,
  }) : _specs = _buildSpecs() {
    final titleChain = SlugFontChain(
      primary: serifBold,
      fallbacks: [colrV1, colrV0, codeFace],
    );
    final bodyChain = SlugFontChain(
      primary: serifRegular,
      fallbacks: [colrV1, colrV0, codeFace],
    );
    final statChain = SlugFontChain(
      primary: codeFace,
      fallbacks: [colrV1, colrV0],
    );

    _layouts = [
      for (final spec in _specs)
        _composeCardFace(
          spec,
          titleChain: titleChain,
          bodyChain: bodyChain,
          statChain: statChain,
        ),
    ];
  }

  static const double cardWidth = 176.0;
  static const double cardHeight = 252.0;
  static const Rect cardRect = Rect.fromLTWH(0.0, 0.0, cardWidth, cardHeight);

  final List<PlayingCardSpec> _specs;
  late final List<SlugParagraphLayout> _layouts;

  int get maxCards => _specs.length;
  List<SlugParagraphLayout> get layouts => _layouts;

  void prewarmAll(SlugEngine engine) {
    for (final layout in _layouts) {
      engine.ensureLayoutBaked(layout);
    }
  }

  /// Computes the 3D projective `Matrix4` placing card [index] of [count] in
  /// a fanned arc centered in [stageSize], with idle sine float and lift.
  Matrix4 cardTransform({
    required int index,
    required int count,
    required Size stageSize,
    required double timeSeconds,
    required bool isElevated,
    required Offset pointerNorm,
  }) {
    final t = count <= 1 ? 0.0 : (index / (count - 1)) * 2.0 - 1.0;
    final fanSpan = math.min(stageSize.width * 0.72, 920.0);
    final centerX = stageSize.width * 0.5 + t * fanSpan * 0.5;
    final arcDrop = t * t * 62.0;
    final idleBob = math.sin(timeSeconds * 1.9 + index * 0.55) * 5.0;
    final liftY = isElevated ? -56.0 : 0.0;
    final centerY = stageSize.height * 0.55 + arcDrop + idleBob + liftY;

    final rollZ = isElevated ? 0.0 : t * 0.30;
    final tiltY = isElevated
        ? pointerNorm.dx * 0.28
        : -t * 0.16 + math.sin(timeSeconds * 1.1 + index * 0.4) * 0.04;
    final tiltX = isElevated ? -pointerNorm.dy * 0.22 : 0.10;
    final scale = isElevated ? 1.14 : 1.0;

    final perspective = Matrix4.identity()..setEntry(3, 2, 0.0012);
    final local = Matrix4.identity()
      ..rotateZ(rollZ)
      ..rotateY(tiltY)
      ..rotateX(tiltX)
      ..scaleByDouble(scale, scale, 1.0, 1.0)
      ..translateByDouble(-cardWidth * 0.5, -cardHeight * 0.5, 0.0, 1.0);
    return Matrix4.translationValues(centerX, centerY, 0.0)
      ..multiply(perspective)
      ..multiply(local);
  }

  /// Builds ordered back-to-front opaque [SlugLayer]s for a single `SlugScene`
  /// pass so `SlugRenderPlan` stamps monotonic 8-bit stencil IDs (`255 -> 1`).
  List<SlugLayer> buildLayers({
    required int count,
    required Size stageSize,
    required double timeSeconds,
    required int? activeIndex,
    required Offset pointerNorm,
  }) {
    final ordered = <int>[
      for (var i = 0; i < count; i++)
        if (i != activeIndex) i,
      if (activeIndex != null && activeIndex >= 0 && activeIndex < count)
        activeIndex,
    ];

    return [
      for (final i in ordered)
        _layerFor(
          index: i,
          count: count,
          stageSize: stageSize,
          timeSeconds: timeSeconds,
          isElevated: i == activeIndex,
          pointerNorm: pointerNorm,
        ),
    ];
  }

  SlugLayer _layerFor({
    required int index,
    required int count,
    required Size stageSize,
    required double timeSeconds,
    required bool isElevated,
    required Offset pointerNorm,
  }) {
    final spec = _specs[index];
    final matrix = cardTransform(
      index: index,
      count: count,
      stageSize: stageSize,
      timeSeconds: timeSeconds,
      isElevated: isElevated,
      pointerNorm: pointerNorm,
    );
    return SlugLayer(
      deformer: SlugDeformer.planar3D(
        transform: matrix,
        specularIntensity: isElevated ? 0.42 : 0.24,
      ),
      layout: _layouts[index],
      inkColor: spec.inkColor,
      sheetColor: spec.sheetColor,
      sheetRect: cardRect,
      sheetCornerRadius: 14.0,
      sheetBorderWidth: isElevated ? 2.8 : 1.6,
      sheetBorderColor: isElevated ? const Color(0xFFFBBF24) : spec.borderColor,
      contentOffset: const Offset(14.0, 12.0),
      meshCacheKey: ('balatro_card', spec.id),
    );
  }

  /// Front-to-back projective hit-test returning the topmost card under
  /// [widgetPoint] after inverting [camera].
  int? hitTestCard({
    required Offset widgetPoint,
    required Size stageSize,
    required SlugCamera camera,
    required int count,
    required double timeSeconds,
    required int? activeIndex,
    required Offset pointerNorm,
  }) {
    final viewCenter = stageSize.center(Offset.zero);
    final camCenter = camera.resolveCenter(stageSize);
    final stagePt = camCenter + (widgetPoint - viewCenter) / camera.zoom;

    final frontToBack = <int>[
      if (activeIndex != null && activeIndex >= 0 && activeIndex < count)
        activeIndex,
      for (var i = count - 1; i >= 0; i--)
        if (i != activeIndex) i,
    ];

    for (final i in frontToBack) {
      final m = cardTransform(
        index: i,
        count: count,
        stageSize: stageSize,
        timeSeconds: timeSeconds,
        isElevated: i == activeIndex,
        pointerNorm: pointerNorm,
      );
      if (_containsProjectedPoint(m, stagePt)) {
        return i;
      }
    }
    return null;
  }

  static bool _containsProjectedPoint(Matrix4 m, Offset stagePt) {
    final corners = <Offset>[
      _project(m, 0.0, 0.0),
      _project(m, cardWidth, 0.0),
      _project(m, cardWidth, cardHeight),
      _project(m, 0.0, cardHeight),
    ];
    var sign = 0.0;
    for (var i = 0; i < 4; i++) {
      final a = corners[i];
      final b = corners[(i + 1) & 3];
      final cross =
          (b.dx - a.dx) * (stagePt.dy - a.dy) -
          (b.dy - a.dy) * (stagePt.dx - a.dx);
      if (cross.abs() < 1e-6) continue;
      if (sign == 0.0) {
        sign = cross;
      } else if (sign * cross < 0.0) {
        return false;
      }
    }
    return sign != 0.0;
  }

  static Offset _project(Matrix4 m, double x, double y) {
    final v = m.transform(Vector4(x, y, 0.0, 1.0));
    final w = v.w.abs() < 1e-5 ? 1e-5 : v.w;
    return Offset(v.x / w, v.y / w);
  }

  static SlugParagraphLayout _composeCardFace(
    PlayingCardSpec spec, {
    required SlugFontChain titleChain,
    required SlugFontChain bodyChain,
    required SlugFontChain statChain,
  }) {
    final topPip = SlugTextLayout.layout(
      text: '${spec.rank} ${spec.suit}',
      fontChain: titleChain,
      fontSize: 22.0,
    );
    final title = SlugTextLayout.layout(
      text: spec.title,
      fontChain: titleChain,
      fontSize: 18.0,
      maxWidth: 148.0,
      textAlign: .center,
    );
    final effect = SlugTextLayout.layout(
      text: spec.effect,
      fontChain: bodyChain,
      fontSize: 13.5,
      maxWidth: 148.0,
      lineHeight: 1.28,
      textAlign: .center,
    );
    final bonus = SlugTextLayout.layout(
      text: spec.bonus,
      fontChain: statChain,
      fontSize: 13.0,
      maxWidth: 148.0,
      textAlign: .center,
      options: const SlugShapingOptions(
        features: SlugFontFeatures(numericFigure: .liningTabular),
      ),
    );
    final bottomPip = SlugTextLayout.layout(
      text: '${spec.suit} ${spec.rank}',
      fontChain: titleChain,
      fontSize: 18.0,
      maxWidth: 148.0,
      textAlign: .end,
    );
    return SlugParagraphLayout.compose([
      SlugLayoutBlock(layout: topPip, offsetX: 0.0, offsetY: 0.0),
      SlugLayoutBlock(layout: title, offsetX: 0.0, offsetY: 54.0),
      SlugLayoutBlock(layout: effect, offsetX: 0.0, offsetY: 96.0),
      SlugLayoutBlock(layout: bonus, offsetX: 0.0, offsetY: 162.0),
      SlugLayoutBlock(layout: bottomPip, offsetX: 0.0, offsetY: 204.0),
    ]);
  }

  static List<PlayingCardSpec> _buildSpecs() {
    const ranks = ['A', 'K', 'Q', 'J', '10', '9', '8', '7', '6', '5', '4', '3'];
    const suits = ['♠️', '♥️', '✨', '🔥'];
    const titles = [
      'SPECTRAL',
      'BLUEPRINT',
      'FOIL ACE',
      'POLY JOKER',
      'VAMPIRE',
      'SUPERB',
      'CONSTELL',
      'LUCKY CAT',
    ];
    const effects = [
      'Retriggers every\noffice waffle\nligature hand.',
      'Copies rightmost\nvector shader\nmultiplier.',
      'Opaque stencil\nculls occluded\ncurve loops.',
      'Zoom 6x keeps\nBezier serifs\nrazor sharp.',
    ];
    const bonuses = ['+40 CHIPS', 'x3.0 MULT', '+24 MULT', 'x2.5 MULT'];
    const sheets = [
      (Color(0xFFFAF6EE), Color(0xFFD97706), Color(0xFF1E1A16)),
      (Color(0xFF172235), Color(0xFF38BDF8), Color(0xFFE0F2FE)),
      (Color(0xFF28192A), Color(0xFFF472B6), Color(0xFFFDF2F8)),
      (Color(0xFF182A24), Color(0xFF34D399), Color(0xFFECFDF5)),
    ];

    return [
      for (var i = 0; i < 24; i++)
        PlayingCardSpec(
          id: i,
          rank: ranks[i % ranks.length],
          suit: suits[i % suits.length],
          title: titles[i % titles.length],
          effect: effects[i % effects.length],
          bonus: bonuses[i % bonuses.length],
          sheetColor: sheets[i % sheets.length].$1,
          borderColor: sheets[i % sheets.length].$2,
          inkColor: sheets[i % sheets.length].$3,
        ),
    ];
  }
}

bool _cardLicensesRegistered = false;

/// Registers verbatim OFL 1.1, Apache-2.0/CC-BY-4.0, and HarfBuzz MIT notices.
void registerCardLicenses() {
  if (_cardLicensesRegistered) return;
  _cardLicensesRegistered = true;
  LicenseRegistry.addLicense(() async* {
    final ofl = await rootBundle.loadString(
      SlugTestLicenses.assetPath(SlugTestLicenses.ofl11),
    );
    yield LicenseEntryWithLineBreaks(const [
      'EB Garamond',
      'Fira Code',
      'Noto Color Emoji',
    ], ofl);
    final apache = await rootBundle.loadString(
      SlugTestLicenses.assetPath(SlugTestLicenses.apache20),
    );
    final cc = await rootBundle.loadString(
      SlugTestLicenses.assetPath(SlugTestLicenses.ccBy40),
    );
    yield LicenseEntryWithLineBreaks(const [
      'Twemoji Mozilla',
    ], '$apache\n\n$cc');
    final hb = await rootBundle.loadString(
      SlugTestLicenses.assetPath(SlugTestLicenses.mitHarfBuzz),
    );
    yield LicenseEntryWithLineBreaks(const ['HarfBuzz (harfbuzz.wasm)'], hb);
  });
}
