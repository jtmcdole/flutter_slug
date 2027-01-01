import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter_slug/flutter_slug.dart';
import 'package:slug_font/slug_font.dart';

import 'book_paginator.dart';

/// Shared 2-up spread indexing helpers matching classic hardcover pagination:
/// - Spread `0`: `(null, 0)` (opening title/Page 1 on the right)
/// - Spread `1`: `(1, 2)` (Pages 2–3)
/// - Spread `k`: `(2*k - 1, 2*k)` (with right page `null` on even page counts)
abstract final class SpreadIndexing {
  /// Maximum valid 2-up spread index for [pageCount] pages.
  static int maxSpreadIndex(int pageCount) =>
      pageCount <= 1 ? 0 : pageCount ~/ 2;

  /// Returns `(leftPageIndex, rightPageIndex)` for 2-up [spreadIndex].
  static (int?, int?) spreadPages(int spreadIndex, int pageCount) {
    if (pageCount <= 0) return (null, null);
    final k = spreadIndex.clamp(0, maxSpreadIndex(pageCount));
    final leftRaw = k == 0 ? -1 : (2 * k - 1);
    final rightRaw = 2 * k;
    return (
      (leftRaw >= 0 && leftRaw < pageCount) ? leftRaw : null,
      (rightRaw >= 0 && rightRaw < pageCount) ? rightRaw : null,
    );
  }

  /// Maps a 0-based single [pageIndex] to the 2-up spread containing it.
  static int spreadForPage(int pageIndex, int pageCount) {
    if (pageCount <= 1 || pageIndex <= 0) return 0;
    return ((pageIndex + 1) ~/ 2).clamp(0, maxSpreadIndex(pageCount));
  }
}

/// Immutable snapshot of reader view & curl parameters converted into
/// `flutter_slug` [SlugLayer]s and [SlugCamera] by [ReaderSceneBuilder].
final class ReaderViewState {
  /// Creates a reader view snapshot.
  const ReaderViewState({
    required this.twoPageSpread,
    required this.currentPage,
    required this.spreadIndex,
    required this.turningBackward,
    required this.curlProgress,
    required this.curlAngleDeg,
    required this.curlRadius,
    required this.zoom,
    required this.zoomPan,
    required this.showVersoText,
    required this.paperGrainIntensity,
  });

  /// `true` = open-book 2-up spread; `false` = single-page 1-up view.
  final bool twoPageSpread;

  /// Zero-based active page index in 1-up mode.
  final int currentPage;

  /// Zero-based active spread index in 2-up mode.
  final int spreadIndex;

  /// `false` = right-to-left forward turn; `true` = left-to-right backward turn.
  final bool turningBackward;

  /// Normalized fold progression in `0.0..1.0`.
  final double curlProgress;

  /// Fold-axis tilt angle in degrees (`-25..+25`).
  final double curlAngleDeg;

  /// Base cylinder wrap radius in canonical page pixels (`20..120`).
  final double curlRadius;

  /// Crispness inspector zoom multiplier (`1.0`, `2.5`, `6.0`).
  final double zoom;

  /// Pan offset in canonical page units when zoomed.
  final ui.Offset zoomPan;

  /// `true` = double-sided verso text; `false` = translucent back bleed-through.
  final bool showVersoText;

  /// Procedural paper tooth intensity (`0.0..1.0`).
  final double paperGrainIntensity;
}

/// Composes [SlugLayer] stacks and [SlugCamera] framing directly from a
/// [PaginatedNovel] and [ReaderViewState] using canonical book coordinates so
/// viewport resizes and `1x..6x` zoom inspections incur zero mesh rebuilds.
abstract final class ReaderSceneBuilder {
  /// Warm dark library desk background color (`#231F1C`).
  static const ui.Color deskBackgroundColor = ui.Color(0xFF231F1C);

  /// Warm book cream front paper (`#FAF6EE`).
  static const ui.Color frontPaperColor = ui.Color(0xFFFAF6EE);

  /// Subtly warmer verso paper stock (`#F3ECE0`).
  static const ui.Color versoPaperColor = ui.Color(0xFFF3ECE0);

  /// Charcoal printing ink (`#1E1A16`).
  static const ui.Color inkColor = ui.Color(0xFF1E1A16);

  /// Low-opacity bleed-through tint when verso text is disabled.
  static const ui.Color translucentBleedColor = ui.Color(0x2428231F);

  /// Computes `(layers, camera, activePageIndices)` for [novel] inside
  /// [viewportSize].
  static ({
    List<SlugLayer> layers,
    SlugCamera camera,
    List<int> referencedPages,
  })
  build({
    required PaginatedNovel novel,
    required ReaderViewState state,
    required ui.Size viewportSize,
  }) {
    final pageCount = novel.pages.length;
    if (pageCount == 0 ||
        viewportSize.width <= 1.0 ||
        viewportSize.height <= 1.0) {
      return (
        layers: const [],
        camera: const .identity(),
        referencedPages: const [],
      );
    }

    final pageW = novel.config.pageWidth;
    final pageH = novel.config.pageHeight;
    final t = state.curlProgress.clamp(0.0, 1.0);
    final grain = state.paperGrainIntensity.clamp(0.0, 1.0);

    final int? frontIdx;
    final int? backIdx;
    final int? versoIdx;
    final int? staticIdx;

    if (state.twoPageSpread) {
      final maxSpread = SpreadIndexing.maxSpreadIndex(pageCount);
      final k = state.spreadIndex.clamp(0, maxSpread);
      final (leftK, rightK) = SpreadIndexing.spreadPages(k, pageCount);

      if (state.turningBackward && k > 0) {
        final (leftPrev, rightPrev) = SpreadIndexing.spreadPages(
          k - 1,
          pageCount,
        );
        frontIdx = leftK;
        backIdx = leftPrev;
        versoIdx = rightPrev;
        staticIdx = rightK;
      } else {
        final (leftNext, rightNext) = (k < maxSpread)
            ? SpreadIndexing.spreadPages(k + 1, pageCount)
            : (null, null);
        frontIdx = rightK;
        backIdx = rightNext;
        versoIdx = leftNext;
        staticIdx = leftK;
      }
    } else {
      final cur = state.currentPage.clamp(0, pageCount - 1);
      if (state.turningBackward && cur > 0) {
        frontIdx = cur;
        backIdx = cur - 1;
        versoIdx = cur - 1;
        staticIdx = null;
      } else {
        final nextIdx = (cur + 1 < pageCount) ? (cur + 1) : null;
        frontIdx = cur;
        backIdx = nextIdx;
        versoIdx = nextIdx;
        staticIdx = null;
      }
    }

    final isCurling = t > 0.0005 && frontIdx != null;
    final leftRect = ui.Rect.fromLTWH(0.0, 0.0, pageW, pageH);
    final rightRect = ui.Rect.fromLTWH(pageW, 0.0, pageW, pageH);

    final double fitScale;
    final ui.Offset baseCenter;
    final ui.Rect turnRect;
    final ui.Rect staticRect;
    final SlugSpreadSide turnSide;
    final SlugSpreadSide staticSide;

    if (state.twoPageSpread) {
      final availW = viewportSize.width * 0.92;
      final availH = viewportSize.height * 0.92;
      fitScale = math.min(availW / (pageW * 2.04), availH / pageH);
      baseCenter = ui.Offset(pageW, pageH * 0.5);
      if (state.turningBackward) {
        turnRect = leftRect;
        staticRect = rightRect;
        turnSide = .left;
        staticSide = .right;
      } else {
        turnRect = rightRect;
        staticRect = leftRect;
        turnSide = .right;
        staticSide = .left;
      }
    } else {
      final availW = viewportSize.width * 0.88;
      final availH = viewportSize.height * 0.90;
      fitScale = math.min(availW / (pageW * 1.18), availH / pageH);
      baseCenter = ui.Offset(pageW * 0.5, pageH * 0.5);
      turnRect = leftRect;
      staticRect = leftRect;
      turnSide = .right;
      staticSide = .none;
    }

    final effectiveZoom = math.max(0.05, state.zoom * fitScale);
    var camCenter = baseCenter;
    if (state.zoom > 1.05) {
      final blend = ((state.zoom - 1.0) / 1.5).clamp(0.0, 1.0);
      ui.Offset target = baseCenter;
      if (isCurling) {
        // Aim crispness inspector straight at the rolling cylinder crest.
        final ridgeX = state.turningBackward
            ? turnRect.left + pageW * t.clamp(0.10, 0.90)
            : turnRect.right - pageW * t.clamp(0.10, 0.90);
        target = ui.Offset(ridgeX, pageH * 0.5);
      }
      camCenter = ui.Offset(
        baseCenter.dx + (target.dx - baseCenter.dx) * blend + state.zoomPan.dx,
        baseCenter.dy + (target.dy - baseCenter.dy) * blend + state.zoomPan.dy,
      );
    }

    final referenced = <int>[];
    SlugParagraphLayout? pageLayout(int? idx) {
      if (idx == null || idx < 0 || idx >= pageCount) return null;
      referenced.add(idx);
      return novel.pages[idx].layout;
    }

    final layers = <SlugLayer>[];

    if (!isCurling) {
      // Resting flat state: LOD0 1x1 glyph quads + SlugScene autoRetained sleep
      // (0 GPU draws while reading!).
      if (state.twoPageSpread && staticIdx != null) {
        final staticLayout = pageLayout(staticIdx);
        layers.add(
          SlugLayer(
            deformer: const SlugDeformer.flat(),
            layout: staticLayout,
            inkColor: inkColor,
            contentOffset: staticRect.topLeft,
            sheetColor: frontPaperColor,
            sheetRect: staticRect,
            spreadSide: staticSide,
            gutterShadowStrength: 1.0,
            paperGrainIntensity: grain,
            meshCacheKey: ('page', staticIdx, staticSide),
          ),
        );
      }
      if (frontIdx != null) {
        final frontLayout = pageLayout(frontIdx);
        layers.add(
          SlugLayer(
            deformer: const SlugDeformer.flat(),
            layout: frontLayout,
            inkColor: inkColor,
            contentOffset: turnRect.topLeft,
            sheetColor: frontPaperColor,
            sheetRect: turnRect,
            spreadSide: turnSide,
            gutterShadowStrength: 1.0,
            paperGrainIntensity: grain,
            meshCacheKey: ('page', frontIdx, turnSide),
          ),
        );
      }
    } else {
      // Active 3D cylindrical curl: back-to-front layer stack that
      // SlugRenderPlan encodes front-to-back with 4-bit hardware stencils.
      // 1. Static opposite spread half (Layer 0, bit 0x08).
      if (state.twoPageSpread && staticIdx != null) {
        final staticLayout = pageLayout(staticIdx);
        layers.add(
          SlugLayer(
            deformer: const SlugDeformer.flat(),
            layout: staticLayout,
            inkColor: inkColor,
            contentOffset: staticRect.topLeft,
            sheetColor: frontPaperColor,
            sheetRect: staticRect,
            spreadSide: staticSide,
            gutterShadowStrength: 1.0,
            paperGrainIntensity: grain,
            meshCacheKey: ('page', staticIdx, staticSide),
          ),
        );
      }

      // 2. Revealed background page under the turning leaf (Layer 1, bit 0x04).
      if (backIdx != null) {
        final backLayout = pageLayout(backIdx);
        layers.add(
          SlugLayer(
            deformer: const SlugDeformer.flat(),
            layout: backLayout,
            inkColor: inkColor,
            contentOffset: turnRect.topLeft,
            sheetColor: frontPaperColor,
            sheetRect: turnRect,
            spreadSide: turnSide,
            gutterShadowStrength: 1.0,
            paperGrainIntensity: grain,
            meshCacheKey: ('page', backIdx, turnSide),
          ),
        );
      }

      // 3. Turning leaf (Layer 3 overturned verso bit 0x01 + Layer 2 front bit 0x02).
      final frontLayout = pageLayout(frontIdx);
      final versoLayout = state.showVersoText ? pageLayout(versoIdx) : null;
      layers.add(
        SlugLayer(
          deformer: SlugDeformer.pageTurn(
            progress: t,
            radius: state.curlRadius,
            tiltDegrees: state.curlAngleDeg,
            reverseDirection: state.turningBackward,
            spineAnchored: state.twoPageSpread,
          ),
          layout: frontLayout,
          versoLayout: versoLayout,
          inkColor: inkColor,
          versoInkColor: state.showVersoText ? inkColor : translucentBleedColor,
          contentOffset: turnRect.topLeft,
          sheetColor: frontPaperColor,
          backSheetColor: versoPaperColor,
          sheetRect: turnRect,
          spreadSide: turnSide,
          gutterShadowStrength: 1.0,
          paperGrainIntensity: grain,
          meshCacheKey: ('page', frontIdx, turnSide),
          versoMeshCacheKey: state.showVersoText && versoIdx != null
              ? ('verso', versoIdx, turnSide)
              : null,
        ),
      );
    }

    return (
      layers: layers,
      camera: SlugCamera(zoom: effectiveZoom, center: camCenter),
      referencedPages: referenced,
    );
  }
}
