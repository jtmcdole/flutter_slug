import '../test_support/slug_golden_comparator.dart';

/// Installs [SlugGoldenComparator] on VM test hosts (native Impeller and the
/// host golden worker process for Chrome Wasm).
void configureSlugGoldens() {
  installSlugGoldenComparator();
}
