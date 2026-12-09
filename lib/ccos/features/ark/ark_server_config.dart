import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/constants/dotenv_keys.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';

/// 아크 서버 주소. 빌드할 때 넘긴 값이 먼저, 없으면 `{flavor}.env`. 둘 다 있어야 아크를 쓸 수 있다
abstract final class ArkServerConfig {
  static const String _definedServerUrl = String.fromEnvironment(DotenvKeys.arkServerUrl);
  static const String _definedEsploraUrl = String.fromEnvironment(DotenvKeys.arkEsploraUrl);

  static String get serverUrl => _definedServerUrl.isNotEmpty ? _definedServerUrl : _fromEnv(DotenvKeys.arkServerUrl);
  static String get esploraUrl =>
      _definedEsploraUrl.isNotEmpty ? _definedEsploraUrl : _fromEnv(DotenvKeys.arkEsploraUrl);

  static String _fromEnv(String key) => dotenv.isInitialized ? (dotenv.env[key] ?? '') : '';

  @visibleForTesting
  static bool? isConfiguredOverride;

  @visibleForTesting
  static bool? isRegtestOverride;

  static bool get isConfigured => isConfiguredOverride ?? (serverUrl.isNotEmpty && esploraUrl.isNotEmpty);

  static bool get _isRegtest => isRegtestOverride ?? NetworkType.currentNetworkType == NetworkType.regtest;

  /// 서버 주소 없는 regtest 빌드. 스토어에 보이되 추가는 막음
  static bool get isMainnetOnlyPreview => !isConfigured && _isRegtest;
}
