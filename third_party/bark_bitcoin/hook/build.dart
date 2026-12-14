import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';
import 'package:native_toolchain_rust/native_toolchain_rust.dart';

void main(List<String> args) async {
  await build(args, (input, output) async {
    await RustBuilder(
      assetName: 'uniffi:bark_ffi',
      // COCONUT PATCH: rustc and the cc-built C crates must target the app's iOS version
      extraCargoEnvironmentVariables: {..._iosDeploymentTarget(input), ..._logcat(input)},
    ).run(input: input, output: output);
  });
}

Map<String, String> _iosDeploymentTarget(BuildInput input) {
  if (!input.config.buildCodeAssets) return const {};
  final code = input.config.code;
  if (code.targetOS != OS.iOS) return const {};
  return {'IPHONEOS_DEPLOYMENT_TARGET': '${code.iOS.targetVersion}.0'};
}

// COCONUT PATCH: bark logs reach logcat only when a local pubspec turns them on
// (hooks: user_defines: bark_bitcoin: logcat: true); never in a shipped build
Map<String, String> _logcat(BuildInput input) =>
    input.userDefines['logcat'] == true ? const {'BARK_LOGCAT': '1'} : const {};
