import 'dart:io';

import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_server_config.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_wallet_service.dart';
import 'package:coconut_wallet/ccos/features/ark/ark_wallet_store.dart';
import 'package:coconut_wallet/constants/dotenv_keys.dart';
import 'package:coconut_wallet/repository/secure_storage/hot_wallet_secret_repository.dart';
import 'package:coconut_wallet/repository/shared_preference/shared_prefs_repository.dart';
import 'package:coconut_wallet/utils/logger.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';

/// 서버가 갱신한 VTXO를 받아 오고 다음 갱신을 예약하는 하루 한 번의 백그라운드 동기화. Android만
abstract interface class ArkBackgroundSync {
  Future<void> schedule();

  Future<void> cancel();
}

class PlatformArkBackgroundSync implements ArkBackgroundSync {
  const PlatformArkBackgroundSync();

  static const _channel = MethodChannel('onl.coconut.wallet/ark-sync-schedule');

  /// 실기기에서 확인하려면 `--dart-define=ARK_TEST_SYNC_MINUTES=15`. Android 최소 주기는 15분
  static const _testMinutes = int.fromEnvironment('ARK_TEST_SYNC_MINUTES');

  @override
  Future<void> schedule() => _invoke('schedule', {if (_testMinutes > 0) 'minutes': _testMinutes});

  @override
  Future<void> cancel() => _invoke('cancel');

  Future<void> _invoke(String method, [Map<String, Object>? arguments]) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>(method, arguments);
    } catch (error) {
      Logger.error('PlatformArkBackgroundSync: $method failed: $error');
    }
  }
}

const _doneChannel = MethodChannel('onl.coconut.wallet/ark-background-sync');

/// Android Worker가 띄운 엔진의 진입점
@pragma('vm:entry-point')
Future<void> arkBackgroundSyncMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    await _syncOnce();
  } catch (error) {
    Logger.error('arkBackgroundSyncMain: $error');
  } finally {
    await _doneChannel.invokeMethod<void>('done');
  }
}

Future<void> _syncOnce() async {
  await SharedPrefsRepository().init();
  await dotenv.load(fileName: '$appFlavor.env');
  NetworkType.setNetworkType(NetworkType.getNetworkType(dotenv.env[DotenvKeys.networkType]!));
  if (!ArkServerConfig.isConfigured) return;

  final store = ArkWalletStore(
    SharedPrefsRepository(),
    HotWalletSecretRepository(namespace: ArkWalletStore.secretNamespace),
  );
  final info = store.read();
  if (info == null) return;

  final service = ArkWalletService();
  if (await service.hasInterruptedRebuild(info.fingerprint)) return;
  final mnemonic = await store.readMnemonic(info);
  try {
    await service.open(info.fingerprint, mnemonic);
  } finally {
    mnemonic.fillRange(0, mnemonic.length, 0);
  }
  try {
    await service.syncInBackground(info.fingerprint);
  } finally {
    await service.close(info.fingerprint);
  }
}
