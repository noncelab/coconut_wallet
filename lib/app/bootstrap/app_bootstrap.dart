import 'dart:async';
import 'dart:io';

import 'package:coconut_design_system/coconut_design_system.dart' show CoconutLayout, CoconutTypography;
import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/app.dart';
import 'package:coconut_wallet/app/bootstrap/localization_bootstrap.dart';
import 'package:coconut_wallet/constants/dotenv_keys.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/firebase_options.dart';
import 'package:coconut_wallet/constants/shared_pref_keys.dart';
import 'package:coconut_wallet/design_system/theme/coconut_theme_data.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/providers/preferences/electrum_server_provider.dart';
import 'package:coconut_wallet/repository/shared_preference/shared_prefs_repository.dart';
import 'package:coconut_wallet/screens/settings/yubikey/yubikey_recovery_export.dart';
import 'package:coconut_wallet/utils/logger.dart';
import 'package:coconut_wallet/utils/text_utils.dart';
import 'package:coconut_wallet/widgets/common/buttons/fixed_bottom_button.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

import 'migrated_install_cleanup.dart';
import 'platform_channels.dart';
import 'system_ui_bootstrap.dart';

class AppBootstrap {
  static Future<void> initialize() async {
    Provider.debugCheckInvalidValueType = null;
    unawaited(cleanupYubikeyRecoveryExports());
    await SharedPrefsRepository().init();
    await _completeMigratedInstallCleanup();
    _applyPersistedTheme();

    await configureSystemUi();

    await _loadEnvironment();
    // 기본 서버 매칭(findMatching)이 NetworkType에 의존하므로 _loadEnvironment() 이후에 호출해야 한다.
    await ElectrumServerProvider().migrateLegacyCustomServerStorage();
    await _initializeFirebase();
    await deleteLegacyDebugLog();
    applyPersistedLocale();
    setupPluralResolvers();
    CoconutWalletApp.kIosRegionCode = await _loadIosRegionCode();
  }

  static Future<void> _completeMigratedInstallCleanup() async {
    final cleanup = MigratedInstallCleanup();
    try {
      await cleanup.runIfNeeded();
    } catch (error) {
      Logger.error('Migrated install cleanup failed: ${error.runtimeType}');
      applyPersistedLocale();
      _applyPersistedTheme();
      final completed = Completer<void>();
      // main opens Realm only after initialize() returns. Keep startup waiting until cleanup succeeds.
      runApp(
        _MigratedInstallRetryApp(
          onRetry: () async {
            await cleanup.runIfNeeded();
            completed.complete();
          },
        ),
      );
      await completed.future;
    }
  }

  /// iOS 지역 설정(설정 > 일반 > 언어 및 지역 > 지역). 언어 목록과 따로 고르므로 Flutter locale의 지역과 다를 수 있어
  /// 기본 통화를 정할 때 먼저 쓴다. iOS가 아니거나, 300ms 안에 답이 없거나, 읽지 못하면 null이다.
  static Future<String?> _loadIosRegionCode() async {
    if (!Platform.isIOS) return null;
    try {
      return await const MethodChannel(
        methodChannelOS,
      ).invokeMethod<String>('getRegionCode').timeout(const Duration(milliseconds: 300));
    } catch (e) {
      Logger.error('AppBootstrap: iOS region read failed: ${e.runtimeType}');
      return null;
    }
  }

  /// 로그 뷰어와 함께 없앤 디버그 로그(`debug_log.txt`)가 업데이트한 기기에 남아 있으면 지운다.
  @visibleForTesting
  static Future<void> deleteLegacyDebugLog() async {
    try {
      final file = File('${(await getApplicationDocumentsDirectory()).path}/debug_log.txt');
      if (await file.exists()) await file.delete();
    } catch (e) {
      Logger.error('AppBootstrap: legacy debug log cleanup failed: ${e.runtimeType}');
    }
  }

  static void _applyPersistedTheme() {
    final stored = SharedPrefsRepository().getString(SharedPrefKeys.kThemeVariant);
    final variant = CoconutThemeVariant.values.firstWhere(
      (e) => e.name == stored,
      orElse: () => CoconutThemeVariant.dark,
    );
    CoconutThemeController.variantNotifier.value = variant;
  }

  static Future<void> _loadEnvironment() async {
    const envFile = '$appFlavor.env';
    await dotenv.load(fileName: envFile);

    CoconutWalletApp.kFaucetHost = dotenv.env[DotenvKeys.apiHost] ?? '';
    CoconutWalletApp.kPassphraseHintHost = dotenv.env[DotenvKeys.passphraseHintHost]?.trim() ?? '';
    CoconutWalletApp.kNetworkType = NetworkType.getNetworkType(dotenv.env[DotenvKeys.networkType]!);
    NetworkType.setNetworkType(CoconutWalletApp.kNetworkType);
  }

  static Future<void> _initializeFirebase() async {
    CoconutWalletApp.kIsFirebaseAnalyticsUsed = const bool.fromEnvironment('USE_FIREBASE', defaultValue: false);
    Logger.log('👉 Firebase 사용 여부: ${CoconutWalletApp.kIsFirebaseAnalyticsUsed}');

    if (CoconutWalletApp.kIsFirebaseAnalyticsUsed) {
      try {
        await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
      } catch (e) {
        Logger.error('Firebase initialization failed: $e');
        CoconutWalletApp.kIsFirebaseAnalyticsUsed = false;
      }
    }
  }
}

class _MigratedInstallRetryApp extends StatefulWidget {
  const _MigratedInstallRetryApp({required this.onRetry});

  final Future<void> Function() onRetry;

  @override
  State<_MigratedInstallRetryApp> createState() => _MigratedInstallRetryAppState();
}

class _MigratedInstallRetryAppState extends State<_MigratedInstallRetryApp> {
  bool _retrying = false;

  Future<void> _retry() async {
    if (_retrying) return;
    setState(() => _retrying = true);
    try {
      await widget.onRetry();
    } catch (error) {
      Logger.error('Migrated install cleanup retry failed: ${error.runtimeType}');
      if (mounted) setState(() => _retrying = false);
    }
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: buildCoconutThemeData(),
    home: Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          SafeArea(
            minimum: const EdgeInsets.fromLTRB(
              CoconutLayout.defaultPadding,
              0,
              CoconutLayout.defaultPadding,
              FixedBottomButton.fixedBottomButtonDefaultHeight +
                  FixedBottomButton.fixedBottomButtonDefaultBottomPadding,
            ),
            child: Center(
              child: SingleChildScrollView(
                child: Builder(
                  builder: (context) {
                    final message = t.errors.storage_read_error;
                    final color = context.coconutColors.primaryText;
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Semantics(
                          liveRegion: true,
                          child: Text(
                            LocaleSettings.currentLocale == AppLocale.ko
                                ? TextUtils.preventLineBreakInsideWords(message)
                                : message,
                            semanticsLabel: message,
                            textAlign: TextAlign.center,
                            style: CoconutTypography.body1_16.copyWith(color: color),
                          ),
                        ),
                        const SizedBox(height: 24),
                        SizedBox.square(
                          dimension: 24,
                          child: _retrying ? CircularProgressIndicator(strokeWidth: 2, color: color) : null,
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
          FixedBottomButton(text: t.retry, onButtonClicked: _retry, isActive: !_retrying),
        ],
      ),
    ),
  );
}
