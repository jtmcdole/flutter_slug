import 'package:flutter_test/flutter_test.dart';
import 'package:gallery_bench/main.dart';

void main() {
  testWidgets('GalleryBenchApp builds bootstrap shell', (tester) async {
    await tester.pumpWidget(const GalleryBenchApp());
    expect(find.byType(GalleryBenchApp), findsOneWidget);
  });
}
