import 'package:code_assets/code_assets.dart';
import 'package:flutter_gpu_shaders/build.dart';
import 'package:hooks/hooks.dart';

void main(List<String> args) async {
  await build(args, (input, output) async {
    // Web targets render via WebGL2 using raw GLSL assets rather than
    // Impeller's native shaderbundle format.
    if (!input.config.buildCodeAssets) {
      return;
    }
    await buildShaderBundleJson(
      buildInput: input,
      buildOutput: output,
      manifestFileName: 'flutter_slug.shaderbundle.json',
      includeDirectories: [input.packageRoot.resolve('shaders/')],
      glesLanguageVersion: 300,
    );
  });
}
