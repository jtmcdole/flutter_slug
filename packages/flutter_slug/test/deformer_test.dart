import 'dart:math' as math;

import 'package:flutter_slug/flutter_slug.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vector_math/vector_math_64.dart' show Matrix4;

void main() {
  group('SlugDeformer', () {
    test('maps every sealed subtype to its required mesh LOD', () {
      final deformers = <SlugDeformer>[
        const SlugDeformer.flat(),
        SlugDeformer.planar3D(transform: Matrix4.identity()),
        const SlugDeformer.cylinderFold(progress: 0.4),
        SlugDeformer.pageTurn(progress: 0.5),
        SlugDeformer.stickerPeel(progress: 0.3),
        SlugDeformer.scrollUnroll(progress: 0.6),
        const SlugDeformer.curvedPanel(radius: 480.0),
        const SlugDeformer.wave(amplitude: 12.0, wavelength: 180.0),
      ];

      final lods = [for (final d in deformers) d.meshLod];
      expect(
        lods,
        equals(const [
          SlugMeshLod.lod0Quad1x1,
          SlugMeshLod.lod0Quad1x1,
          SlugMeshLod.lod1Strip4x1,
          SlugMeshLod.lod1Strip4x1,
          SlugMeshLod.lod1Strip4x1,
          SlugMeshLod.lod1Strip4x1,
          SlugMeshLod.lod1Strip4x1,
          SlugMeshLod.lod1Grid4x2,
        ]),
      );

      expect(SlugMeshLod.lod0Quad1x1.vertexCount, equals(4));
      expect(SlugMeshLod.lod0Quad1x1.triangleCount, equals(2));
      expect(SlugMeshLod.lod1Strip4x1.vertexCount, equals(10));
      expect(SlugMeshLod.lod1Strip4x1.triangleCount, equals(8));
      expect(SlugMeshLod.lod1Grid4x2.vertexCount, equals(15));
      expect(SlugMeshLod.lod1Grid4x2.triangleCount, equals(16));
    });

    test('planar3D defensively copies Matrix4 inputs and outputs', () {
      final source = Matrix4.identity()
        ..translateByDouble(10.0, 20.0, 0.0, 1.0);
      final deformer = SlugPlanar3DDeformer(
        transform: source,
        specularIntensity: 0.25,
      );

      // Mutating caller matrix must not alter stored deformer state.
      source.setZero();
      expect(deformer.transform.storage[12], equals(10.0));
      expect(deformer.transform.storage[13], equals(20.0));

      // Mutating returned getter copy must not alter stored deformer state.
      final leaked = deformer.transform..setZero();
      expect(leaked.storage[12], equals(0.0));
      expect(deformer.transform.storage[12], equals(10.0));

      expect(
        () => SlugPlanar3DDeformer(
          transform: Matrix4.identity(),
          specularIntensity: 1.5,
        ),
        throwsArgumentError,
      );
    });

    test('cylinderFold presets configure geometric parameters accurately', () {
      final turn = SlugDeformer.pageTurn(
        progress: 0.5,
        radius: 64.0,
        tiltDegrees: 15.0,
        reverseDirection: true,
      );
      expect(turn, isA<SlugCylinderFoldDeformer>());
      if (turn case SlugCylinderFoldDeformer(
        :final progress,
        :final radius,
        :final angleRadians,
        :final doubleSided,
        :final reverseDirection,
      )) {
        expect(progress, equals(0.5));
        expect(radius, equals(64.0));
        expect(angleRadians, closeTo(15.0 * math.pi / 180.0, 1e-9));
        expect(doubleSided, isTrue);
        expect(reverseDirection, isTrue);
      }

      final peel =
          SlugDeformer.stickerPeel(progress: 0.25) as SlugCylinderFoldDeformer;
      expect(peel.doubleSided, isFalse);
      expect(peel.radius, equals(28.0));

      final scrollV =
          SlugDeformer.scrollUnroll(progress: 0.75, vertical: true)
              as SlugCylinderFoldDeformer;
      expect(scrollV.angleRadians, closeTo(math.pi / 2.0, 1e-9));

      final scrollH =
          SlugDeformer.scrollUnroll(progress: 0.75, vertical: false)
              as SlugCylinderFoldDeformer;
      expect(scrollH.angleRadians, equals(0.0));
    });

    test('exhaustive switch covers all sealed SlugDeformer subtypes', () {
      String classify(SlugDeformer d) => switch (d) {
        SlugFlatDeformer() => 'flat',
        SlugPlanar3DDeformer() => 'planar3d',
        SlugCylinderFoldDeformer() => 'cylinder',
        SlugCurvedSurfaceDeformer() => 'curved',
        SlugWaveRibbonDeformer() => 'wave',
      };

      expect(classify(const SlugDeformer.flat()), equals('flat'));
      expect(
        classify(SlugDeformer.planar3D(transform: Matrix4.identity())),
        equals('planar3d'),
      );
      expect(
        classify(const SlugDeformer.cylinderFold(progress: 0.2)),
        equals('cylinder'),
      );
      expect(
        classify(const SlugDeformer.curvedPanel(radius: 300.0)),
        equals('curved'),
      );
      expect(
        classify(const SlugDeformer.wave(amplitude: 8.0, wavelength: 120.0)),
        equals('wave'),
      );
    });
  });

  group('SlugGlyphMotionModifier', () {
    test('composes orthogonally with immutable cluster buffers', () {
      final list = [
        SlugClusterTransform.identity,
        const SlugClusterTransform(
          translation: Offset(0, -6),
          scale: 1.15,
          opacity: 0.9,
        ),
      ];
      final motion =
          SlugGlyphMotionModifier.clusters(list) as SlugClusterTransformMotion;

      // Caller mutation must not affect the modifier's unmodifiable copy.
      list.clear();
      expect(motion.transforms, hasLength(2));
      expect(motion.transforms[1].scale, equals(1.15));

      const cascade = SlugGlyphMotionModifier.cascade(progress: 0.5);
      expect(cascade, isA<SlugCascadeGlyphMotion>());
    });
  });
}
