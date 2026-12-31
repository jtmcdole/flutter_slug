/// Browser-isolate no-op for `flutter test --platform chrome --wasm`.
///
/// The browser isolate uses `HttpProxyGoldenComparator` to forward PNG bytes
/// to the host `flutter_tester` worker, which loads `golden_config_io.dart`
/// and installs `SlugGoldenComparator`.
void configureSlugGoldens() {}
