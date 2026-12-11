import 'dart:async';

import 'package:coconut_wallet/app/bootstrap/app_bootstrap.dart';
import 'package:coconut_wallet/repository/realm/realm_manager.dart';
import 'package:coconut_wallet/repository/realm/utxo_repository.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:coconut_wallet/utils/logger.dart';

import 'package:coconut_wallet/widgets/features/safety/care_plus_coconut.dart';

import 'app.dart';

void main() {
  if (kReleaseMode) {
    debugPrint = (String? message, {int? wrapWidth}) {};
  }

  // 예외를 완전히 무시하는 설정
  FlutterError.onError = (FlutterErrorDetails details) {
    Logger.error("Flutter Error (무시됨): ${details.exception}");
    Logger.log("Stack trace: ${details.stack}");
  };

  runZonedGuarded(
    () async {
      WidgetsFlutterBinding.ensureInitialized();
      await Future.wait([AppBootstrap.initialize(), CarePlusAura.program]);
      final realmManager = await openAppRealm();
      runApp(CoconutWalletApp(realmManager: realmManager));
    },
    (error, stackTrace) {
      Logger.error(">>>>> runZoneGuarded error: $error");
      Logger.log('>>>>> runZoneGuarded StackTrace: $stackTrace');
    },
  );
}

Future<RealmManager> openAppRealm() async {
  final manager = RealmManager();
  try {
    await UtxoRepository(manager).recoverInterruptedBroadcasts();
    return manager;
  } catch (_) {
    manager.dispose();
    rethrow;
  }
}
