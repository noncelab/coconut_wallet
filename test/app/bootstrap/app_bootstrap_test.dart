import 'dart:async';
import 'dart:io';

import 'package:coconut_wallet/app/bootstrap/app_bootstrap.dart';
import 'package:coconut_wallet/constants/secure_keys.dart';
import 'package:coconut_wallet/constants/shared_pref_keys.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/test/test_flutter_secure_storage_platform.dart';
// The secure-storage plugin exposes the platform under test through this package.
// ignore: depend_on_referenced_packages
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:realm/realm.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MigratedKeychain extends TestFlutterSecureStoragePlatform {
  _MigratedKeychain() : super({SecureStorageKeys.yubikeyLock: 'carried lock record'});

  final failedConfirmations = List.generate(2, (_) => Completer<void>.sync());
  final finalDeleteStarted = Completer<void>.sync();
  final finishDelete = Completer<void>.sync();
  int lockDeleteAttempts = 0;

  @override
  Future<void> deleteAll({required Map<String, String> options}) async {
    data.removeWhere((key, _) => key != SecureStorageKeys.yubikeyLock);
  }

  @override
  Future<void> delete({required String key, required Map<String, String> options}) async {
    if (key == SecureStorageKeys.yubikeyLock) {
      lockDeleteAttempts++;
      if (lockDeleteAttempts <= failedConfirmations.length) return;
      if (lockDeleteAttempts == failedConfirmations.length + 1) {
        finalDeleteStarted.complete();
        await finishDelete.future;
      }
    }
    await super.delete(key: key, options: options);
  }

  @override
  Future<String?> read({required String key, required Map<String, String> options}) async {
    final value = await super.read(key: key, options: options);
    if (key == SecureStorageKeys.yubikeyLock && lockDeleteAttempts <= failedConfirmations.length) {
      failedConfirmations[lockDeleteAttempts - 1].complete();
    }
    return value;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');

  late Directory documentsDirectory;

  setUp(() async {
    documentsDirectory = await Directory.systemTemp.createTemp('app_bootstrap_test');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      pathProviderChannel,
      (call) async => call.method == 'getApplicationDocumentsDirectory' ? documentsDirectory.path : null,
    );
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      pathProviderChannel,
      null,
    );
    await documentsDirectory.delete(recursive: true);
  });

  test('deletes the debug log left by builds that had the log viewer', () async {
    final leftover = File('${documentsDirectory.path}/debug_log.txt')..writeAsStringSync('old log');

    await AppBootstrap.deleteLegacyDebugLog();

    expect(leftover.existsSync(), isFalse);
  });

  test('keeps other documents and does not fail when no debug log exists', () async {
    final other = File('${documentsDirectory.path}/keep.txt')..writeAsStringSync('keep');

    await AppBootstrap.deleteLegacyDebugLog();

    expect(other.existsSync(), isTrue);
  });

  testWidgets('a migrated install can retry secure cleanup and only continues after confirmed deletion', (
    tester,
  ) async {
    const timeout = Duration(seconds: 5);
    final keychain = _MigratedKeychain();
    final previousStorage = FlutterSecureStoragePlatform.instance;
    final previousRealmPath = Configuration.defaultRealmPath;
    final previousLocale = LocaleSettings.currentLocale;
    final previousProviderCheck = Provider.debugCheckInvalidValueType;
    final realmFile = File('${documentsDirectory.path}/migrated.realm');
    FlutterSecureStoragePlatform.instance = keychain;
    Configuration.defaultRealmPath = realmFile.path;
    LocaleSettings.setLocaleSync(AppLocale.ko);
    addTearDown(() {
      FlutterSecureStoragePlatform.instance = previousStorage;
      Configuration.defaultRealmPath = previousRealmPath;
      LocaleSettings.setLocaleSync(previousLocale);
      Provider.debugCheckInvalidValueType = previousProviderCheck;
    });
    SharedPreferences.setMockInitialValues({
      SharedPrefKeys.kHasLaunchedBefore: true,
      SharedPrefKeys.kIsSetPin: true,
      SharedPrefKeys.kLanguage: 'ko',
    });
    final prefs = await SharedPreferences.getInstance();

    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMessageHandler('flutter/assets', (message) async {
      if (const StringCodec().decodeMessage(message) == '$appFlavor.env') {
        return const StringCodec().encodeMessage('NETWORK_TYPE=regtest');
      }
      return messenger.delegate.send('flutter/assets', message);
    });
    addTearDown(() => messenger.setMockMessageHandler('flutter/assets', null));

    const ready = Key('startup-ready');
    var opened = false;
    Object? startupError;
    late Future<void> startup;
    await tester.runAsync(() async {
      startup = AppBootstrap.initialize().then<void>(
        (_) {
          opened = true;
          runApp(const SizedBox(key: ready));
        },
        onError: (Object error) {
          startupError = error;
        },
      );
      await keychain.failedConfirmations[0].future.timeout(timeout);
    });
    await tester.pumpAndSettle();

    final retry = find.text(t.retry);
    final message = find.byWidgetPredicate(
      (widget) => widget is Text && (widget.semanticsLabel ?? widget.data) == t.errors.storage_read_error,
    );
    expect(message, findsOneWidget);
    expect(retry.hitTestable(), findsOneWidget);
    expect(find.byKey(ready), findsNothing);
    expect(realmFile.existsSync(), isFalse);
    expect(prefs.getBool(SharedPrefKeys.kIsSetPin), isTrue);

    await tester.runAsync(() async {
      await tester.tap(retry);
      await keychain.failedConfirmations[1].future.timeout(timeout);
    });
    await tester.pumpAndSettle();
    expect(message, findsOneWidget);
    expect(retry.hitTestable(), findsOneWidget);
    expect(opened, isFalse);
    expect(keychain.data, contains(SecureStorageKeys.yubikeyLock));

    await tester.runAsync(() async {
      await tester.tap(retry);
      await keychain.finalDeleteStarted.future.timeout(timeout);
    });
    await tester.pump();
    await tester.runAsync(() => tester.tap(retry, warnIfMissed: false));
    await tester.pump();
    expect(keychain.lockDeleteAttempts, 3);
    expect(opened, isFalse);
    expect(prefs.getBool(SharedPrefKeys.kIsSetPin), isTrue);

    await tester.runAsync(() async {
      keychain.finishDelete.complete();
      await startup.timeout(timeout);
    });
    await tester.pumpAndSettle();
    expect(startupError, isNull);
    expect(find.byKey(ready), findsOneWidget);
    expect(retry, findsNothing);
    expect(keychain.data, isNot(contains(SecureStorageKeys.yubikeyLock)));
    expect(prefs.containsKey(SharedPrefKeys.kIsSetPin), isFalse);
  });
}
