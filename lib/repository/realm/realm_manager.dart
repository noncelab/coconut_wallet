import 'package:coconut_wallet/constants/realm_constants.dart';
import 'package:coconut_wallet/constants/secure_keys.dart';
import 'package:coconut_wallet/repository/realm/migration/migration.dart';
import 'package:coconut_wallet/repository/realm/model/coconut_wallet_model.dart';
import 'package:flutter/foundation.dart';
import 'package:realm/realm.dart';

class RealmManager {
  static const String nextIdField = 'nextId';
  static const String nonceField = 'nonce';
  static const String pinField = kSecureStoragePinKey;

  late final Realm _realm;
  final Set<int> _migratedWalletIds = <int>{};
  Realm get realm => _realm;
  Set<int> get migratedWalletIds => Set.unmodifiable(_migratedWalletIds);

  RealmManager({Realm? realm}) {
    _realm =
        realm ??
        Realm(
          Configuration.local(
            realmAllSchemas,
            schemaVersion: kRealmVersion,
            migrationCallback:
                (migration, oldVersion) =>
                    defaultMigration(migration, oldVersion, migratedWalletIds: _migratedWalletIds),
          ),
        );
  }

  @visibleForTesting
  RealmManager.withRealm(this._realm);

  bool get hasPendingWalletReset => realm.find<RealmWalletReset>(0) != null;

  bool get hasWalletData =>
      realm.all<RealmWalletBase>().isNotEmpty ||
      realm.all<RealmHotWalletMetadata>().isNotEmpty ||
      realm.all<RealmTransactionDraft>().isNotEmpty;

  void reset({bool pendingSecureCleanup = false}) {
    realm.write(() {
      realm.deleteAll<RealmWalletBase>();
      realm.deleteAll<RealmMultisigWallet>();
      realm.deleteAll<RealmExternalWallet>();
      realm.deleteAll<RealmTaprootWallet>();
      realm.deleteAll<RealmHotWalletMetadata>();
      realm.deleteAll<RealmTransaction>();
      realm.deleteAll<RealmUtxoTag>();
      realm.deleteAll<RealmWalletBalance>();
      realm.deleteAll<RealmWalletAddress>();
      realm.deleteAll<RealmUtxo>();
      realm.deleteAll<RealmPendingUtxoLock>();
      realm.deleteAll<RealmScriptStatus>();
      realm.deleteAll<RealmBlockTimestamp>();
      realm.deleteAll<RealmIntegerId>();
      realm.deleteAll<RealmRbfHistory>();
      realm.deleteAll<RealmCpfpHistory>();
      realm.deleteAll<RealmTransactionMemo>();
      realm.deleteAll<RealmWalletPreferences>();
      realm.deleteAll<RealmTransactionDraft>();
      if (pendingSecureCleanup) {
        realm.add(RealmWalletReset(0));
      } else {
        realm.deleteAll<RealmWalletReset>();
      }
    });
  }

  // not used
  void dispose() {
    realm.close();
  }
}
