import 'dart:convert';
import 'package:collection/collection.dart';

import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/constants/secure_keys.dart';
import 'package:coconut_wallet/constants/shared_pref_keys.dart';
import 'package:coconut_wallet/enums/wallet_enums.dart';
import 'package:coconut_wallet/model/wallet/balance.dart';

import 'package:coconut_wallet/model/wallet/multisig_wallet_item.dart';
import 'package:coconut_wallet/model/wallet/multisig_signer.dart';
import 'package:coconut_wallet/model/wallet/hot_wallet_metadata.dart';
import 'package:coconut_wallet/model/wallet/singlesig_wallet_item.dart';
import 'package:coconut_wallet/model/wallet/taproot_wallet_item.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/model/wallet/watch_only_wallet.dart';
import 'package:coconut_wallet/repository/realm/base_repository.dart';
import 'package:coconut_wallet/repository/realm/transaction_draft_repository.dart';
import 'package:coconut_wallet/repository/realm/utxo_repository.dart';
import 'package:coconut_wallet/repository/secure_storage/secure_storage_repository.dart';
import 'package:coconut_wallet/repository/realm/converter/multisig_wallet.dart';
import 'package:coconut_wallet/repository/realm/converter/hot_wallet_metadata.dart';
import 'package:coconut_wallet/repository/realm/converter/singlesig_wallet.dart';
import 'package:coconut_wallet/repository/realm/converter/taproot_wallet.dart';
import 'package:coconut_wallet/repository/realm/model/coconut_wallet_model.dart';
import 'package:coconut_wallet/repository/shared_preference/shared_prefs_repository.dart';
import 'package:coconut_wallet/utils/logger.dart';
import 'package:realm/realm.dart';

class WalletRepository extends BaseRepository {
  final SharedPrefsRepository _sharedPrefs;
  final TransactionDraftRepository _transactionDraftRepository;

  final UtxoRepository _utxos;
  WalletRepository(super.manager, this._transactionDraftRepository)
    : _utxos = UtxoRepository(manager),
      _sharedPrefs = SharedPrefsRepository();

  /// 지갑 목록을 DB에서 로드
  Future<List<WalletItemBase>> getWalletItemList() async {
    List<WalletItemBase> walletList = [];
    int multisigWalletIndex = 0;
    int externalWalletIndex = 0;

    var walletBases = realm.all<RealmWalletBase>().query('TRUEPREDICATE SORT(id DESC)');
    var multisigWallets = realm.all<RealmMultisigWallet>().query('TRUEPREDICATE SORT(id DESC)');
    var externalWallets = realm.all<RealmExternalWallet>().query('TRUEPREDICATE SORT(id DESC)');
    final taprootWalletMap = {for (var w in realm.all<RealmTaprootWallet>()) w.id: w};
    final hotWalletMetadataMap = {
      for (final metadata in realm.all<RealmHotWalletMetadata>())
        metadata.walletId: mapRealmToHotWalletMetadata(metadata),
    };

    for (var i = 0; i < walletBases.length; i++) {
      final hotWalletMetadata = hotWalletMetadataMap[walletBases[i].id];
      // 이 기기에 니모닉이 없는 recoveryRequired 지갑도 보여 주고, 서명할 때 다시 복원하도록 안내함
      if (hotWalletMetadata?.lifecycleState == HotWalletLifecycleState.creating ||
          hotWalletMetadata?.lifecycleState == HotWalletLifecycleState.deleting) {
        continue;
      }
      if (walletBases[i].walletType == WalletType.singleSignature.name) {
        // 외부 지갑인 경우 WalletImportSource 데이터 추가
        if (externalWalletIndex < externalWallets.length &&
            walletBases[i].id == externalWallets[externalWalletIndex].id) {
          walletList.add(
            mapRealmToSingleSigWalletItem(
              walletBases[i],
              walletBases[i].descriptor,
              WalletImportSourceExtension.fromStringDefaultCoconut(
                externalWallets[externalWalletIndex++].walletImportSource,
              ),
            ),
          );
        } else {
          walletList.add(
            mapRealmToSingleSigWalletItem(walletBases[i], walletBases[i].descriptor, null, hotWalletMetadata),
          );
        }
      } else if (walletBases[i].walletType == WalletType.taproot.name) {
        final realmTaprootWallet = taprootWalletMap[walletBases[i].id];
        assert(realmTaprootWallet != null);
        final taprootWalletItem = _loadTaprootWalletItem(realmTaprootWallet!, walletBases[i].descriptor);
        if (taprootWalletItem != null) walletList.add(taprootWalletItem);
      } else {
        assert(walletBases[i].id == multisigWallets[multisigWalletIndex].id);
        walletList.add(mapRealmToMultisigWalletItem(multisigWallets[multisigWalletIndex++], walletBases[i].descriptor));
      }
    }

    return walletList;
  }

  TaprootWalletItem? _loadTaprootWalletItem(RealmTaprootWallet realmTaprootWallet, String descriptor) {
    final TaprootWalletItem walletItem;
    try {
      walletItem = mapRealmToTaprootWalletItem(realmTaprootWallet, descriptor);
    } catch (e, stackTrace) {
      Logger.error('getWalletItemList: skip taproot wallet ${realmTaprootWallet.id} - $e\n$stackTrace');
      return null;
    }

    final cachedReceiveAddress =
        realm.query<RealmWalletAddress>(r'walletId == $0 AND index == 0 AND isChange == false', [
          walletItem.id,
        ]).firstOrNull;
    if (cachedReceiveAddress != null && cachedReceiveAddress.address != walletItem.walletBase.getAddress(0)) {
      Logger.error('getWalletItemList: skip taproot wallet ${walletItem.id} - receive address 0 mismatch');
      return null;
    }
    return walletItem;
  }

  /// 싱글시그 지갑 추가
  Future<SinglesigWalletItem> addSinglesigWallet(WatchOnlyWallet watchOnlyWallet) async {
    var id = _getNextWalletId();
    var realmWalletBase = RealmWalletBase(
      id,
      watchOnlyWallet.colorIndex,
      watchOnlyWallet.iconIndex,
      watchOnlyWallet.descriptor,
      watchOnlyWallet.name,
      WalletType.singleSignature.name,
    );

    realm.write(() {
      realm.add(realmWalletBase);

      // 외부 지갑인 경우 ExternalWallet 생성
      if (watchOnlyWallet.walletImportSource.name != WalletImportSource.coconutVault.name) {
        var realmExternalWallet = RealmExternalWallet(
          id,
          watchOnlyWallet.walletImportSource.name,
          walletBase: realmWalletBase,
        );
        realm.add(realmExternalWallet);
      }
    });

    _recordNextWalletId(id + 1);
    return mapRealmToSingleSigWalletItem(
      realmWalletBase,
      watchOnlyWallet.descriptor,
      watchOnlyWallet.walletImportSource,
    );
  }

  /// 새 싱글시그 핫월렛과 핫월렛 메타데이터를 함께 생성한다.
  /// 기존 Watch-only 지갑에 로컬 서명자를 연결하는 용도로 사용할 수 없다.
  Future<SinglesigWalletItem> addHotWallet(
    WatchOnlyWallet wallet, {
    required String secureStorageKey,
    required bool backupVerified,
    required bool enterPassphraseWhenSigning,
    required DateTime createdAt,
    HotWalletLifecycleState lifecycleState = HotWalletLifecycleState.creating,
  }) async {
    if (wallet.walletType != WalletType.singleSignature) {
      throw ArgumentError.value(wallet.walletType, 'wallet.walletType', 'Hot wallet must be single-signature');
    }
    if (wallet.walletImportSource != WalletImportSource.coconutVault) {
      throw ArgumentError.value(
        wallet.walletImportSource,
        'wallet.walletImportSource',
        'External wallet cannot be hot',
      );
    }

    final singlesigWallet = SingleSignatureWallet.fromDescriptor(wallet.descriptor);
    final derivationPath = singlesigWallet.derivationPath;
    final id = _getNextWalletId();
    final realmWalletBase = RealmWalletBase(
      id,
      wallet.colorIndex,
      wallet.iconIndex,
      wallet.descriptor,
      wallet.name,
      WalletType.singleSignature.name,
    );
    final metadata = HotWalletMetadata(
      walletId: id,
      secureStorageKey: secureStorageKey,
      masterFingerprint: singlesigWallet.keyStore.masterFingerprint,
      derivationPath: derivationPath,
      accountIndex: _getAccountIndex(derivationPath),
      backupVerified: backupVerified,
      enterPassphraseWhenSigning: enterPassphraseWhenSigning,
      createdAt: createdAt,
      backupVerifiedAt: backupVerified ? createdAt : null,
      lifecycleState: lifecycleState,
    );
    final realmMetadata = RealmHotWalletMetadata(
      id,
      metadata.secureStorageKey,
      metadata.masterFingerprint,
      metadata.derivationPath,
      metadata.accountIndex,
      metadata.backupVerified,
      metadata.enterPassphraseWhenSigning,
      metadata.createdAt,
      metadata.lifecycleState.name,
      backupVerifiedAt: metadata.backupVerifiedAt,
    );

    realm.write(() {
      realm.add(realmWalletBase);
      realm.add(realmMetadata);
    });

    _recordNextWalletId(id + 1);
    return mapRealmToSingleSigWalletItem(realmWalletBase, wallet.descriptor, WalletImportSource.coconutVault, metadata);
  }

  /// 기존 Watch-only 지갑의 ID와 연결된 데이터를 유지한 채 로컬 서명 메타데이터를 연결한다.
  ///
  /// Secret은 이 메서드 호출 전에 이미 저장되어 있어야 한다. Realm 변경은 하나의
  /// transaction으로 처리하므로 실패하면 Watch-only 상태가 그대로 유지된다.
  Future<SinglesigWalletItem> convertWatchOnlyToHotWallet(
    int walletId, {
    required String expectedDescriptor,
    required String secureStorageKey,
    required bool backupVerified,
    required bool enterPassphraseWhenSigning,
    required DateTime createdAt,
  }) async {
    final walletBase = realm.find<RealmWalletBase>(walletId);
    if (walletBase == null) {
      throw StateError('Watch-only wallet not found: $walletId');
    }
    if (walletBase.walletType != WalletType.singleSignature.name) {
      throw StateError('Only a single-signature watch-only wallet can be converted to a hot wallet');
    }
    if (realm.find<RealmHotWalletMetadata>(walletId) != null) {
      throw StateError('The wallet already has a local key');
    }

    final expectedWallet = SingleSignatureWallet.fromDescriptor(expectedDescriptor);
    if (!_isSameSinglesigKey(expectedWallet, SingleSignatureWallet.fromDescriptor(walletBase.descriptor))) {
      throw StateError('The watch-only wallet descriptor does not match');
    }

    final derivationPath = expectedWallet.derivationPath;
    final metadata = HotWalletMetadata(
      walletId: walletId,
      secureStorageKey: secureStorageKey,
      masterFingerprint: expectedWallet.keyStore.masterFingerprint,
      derivationPath: derivationPath,
      accountIndex: _getAccountIndex(derivationPath),
      backupVerified: backupVerified,
      enterPassphraseWhenSigning: enterPassphraseWhenSigning,
      createdAt: createdAt,
      backupVerifiedAt: backupVerified ? createdAt : null,
      lifecycleState: HotWalletLifecycleState.active,
    );
    final realmMetadata = RealmHotWalletMetadata(
      walletId,
      metadata.secureStorageKey,
      metadata.masterFingerprint,
      metadata.derivationPath,
      metadata.accountIndex,
      metadata.backupVerified,
      metadata.enterPassphraseWhenSigning,
      metadata.createdAt,
      metadata.lifecycleState.name,
      backupVerifiedAt: metadata.backupVerifiedAt,
    );
    final externalWallet = realm.find<RealmExternalWallet>(walletId);

    await realm.writeAsync(() {
      // 시드에서 확인한 key origin으로 교체하여 placeholder MFP가 PSBT에 남지 않게 한다.
      walletBase.descriptor = expectedDescriptor;
      if (externalWallet != null) {
        realm.delete(externalWallet);
      }
      realm.add(realmMetadata);
    });

    return mapRealmToSingleSigWalletItem(walletBase, walletBase.descriptor, WalletImportSource.coconutVault, metadata);
  }

  /// 이 기기에 니모닉이 없는 Hot wallet에 같은 시드로 새로 저장한 secret을 연결한다.
  ///
  /// 지갑 ID와 온체인 데이터는 유지한다. 호출자는 교체가 끝난 뒤 이전 secret을 제거해야 한다.
  Future<SinglesigWalletItem> replaceHotWalletSecret(
    int walletId, {
    required String expectedDescriptor,
    required String secureStorageKey,
    required bool enterPassphraseWhenSigning,
    required DateTime replacedAt,
  }) async {
    final walletBase = realm.find<RealmWalletBase>(walletId);
    final realmMetadata = realm.find<RealmHotWalletMetadata>(walletId);
    if (walletBase == null || realmMetadata == null) {
      throw StateError('Hot wallet not found: $walletId');
    }
    if (!_isSameSinglesigKey(
      SingleSignatureWallet.fromDescriptor(expectedDescriptor),
      SingleSignatureWallet.fromDescriptor(walletBase.descriptor),
    )) {
      throw StateError('The hot wallet descriptor does not match');
    }
    final lifecycleState = HotWalletLifecycleState.fromName(realmMetadata.lifecycleStateName);
    if (lifecycleState != HotWalletLifecycleState.active &&
        lifecycleState != HotWalletLifecycleState.recoveryRequired) {
      throw StateError('Hot wallet $walletId cannot be restored in state $lifecycleState');
    }

    await realm.writeAsync(() {
      realmMetadata.secureStorageKey = secureStorageKey;
      realmMetadata.enterPassphraseWhenSigning = enterPassphraseWhenSigning;
      realmMetadata.backupVerified = true;
      realmMetadata.backupVerifiedAt = replacedAt;
      realmMetadata.lifecycleStateName = HotWalletLifecycleState.active.name;
    });

    return mapRealmToSingleSigWalletItem(
      walletBase,
      walletBase.descriptor,
      null,
      mapRealmToHotWalletMetadata(realmMetadata),
    );
  }

  bool _isSameSinglesigKey(SingleSignatureWallet expected, SingleSignatureWallet existing) {
    return expected.addressType == existing.addressType &&
        expected.derivationPath == existing.derivationPath &&
        const ListEquality<int>().equals(
          expected.keyStore.extendedPublicKey.publicKey,
          existing.keyStore.extendedPublicKey.publicKey,
        ) &&
        const ListEquality<int>().equals(
          expected.keyStore.extendedPublicKey.chainCode,
          existing.keyStore.extendedPublicKey.chainCode,
        ) &&
        expected.getAddress(0) == existing.getAddress(0);
  }

  /// 기존 Hot wallet의 ID와 온체인 데이터를 유지한 채 Watch-only 지갑으로 전환한다.
  ///
  /// Realm 변경은 하나의 transaction으로 처리한다. 호출자는 전환이 완료된 뒤
  /// 더 이상 사용하지 않는 Hot wallet secret을 SecureStorage에서 제거해야 한다.
  Future<SinglesigWalletItem> convertHotWalletToWatchOnly(int walletId, WatchOnlyWallet watchOnlyWallet) async {
    final walletBase = realm.find<RealmWalletBase>(walletId);
    if (walletBase == null) {
      throw StateError('Hot wallet not found: $walletId');
    }
    if (walletBase.walletType != WalletType.singleSignature.name ||
        watchOnlyWallet.walletType != WalletType.singleSignature) {
      throw StateError('Only a single-signature hot wallet can be converted to a watch-only wallet');
    }

    final hotWalletMetadata = realm.find<RealmHotWalletMetadata>(walletId);
    if (hotWalletMetadata == null) {
      throw StateError('Hot wallet metadata not found: $walletId');
    }

    final expectedWallet = SingleSignatureWallet.fromDescriptor(watchOnlyWallet.descriptor);
    final existingWallet = SingleSignatureWallet.fromDescriptor(walletBase.descriptor);
    if (expectedWallet.addressType != existingWallet.addressType ||
        expectedWallet.derivationPath != existingWallet.derivationPath ||
        !const ListEquality<int>().equals(
          expectedWallet.keyStore.extendedPublicKey.publicKey,
          existingWallet.keyStore.extendedPublicKey.publicKey,
        ) ||
        !const ListEquality<int>().equals(
          expectedWallet.keyStore.extendedPublicKey.chainCode,
          existingWallet.keyStore.extendedPublicKey.chainCode,
        ) ||
        expectedWallet.getAddress(0) != existingWallet.getAddress(0)) {
      throw StateError('The hot wallet descriptor does not match');
    }

    final existingExternalWallet = realm.find<RealmExternalWallet>(walletId);
    await realm.writeAsync(() {
      walletBase
        ..name = watchOnlyWallet.name
        ..colorIndex = watchOnlyWallet.colorIndex
        ..iconIndex = watchOnlyWallet.iconIndex
        ..descriptor = watchOnlyWallet.descriptor;

      realm.delete(hotWalletMetadata);
      if (existingExternalWallet != null) {
        realm.delete(existingExternalWallet);
      }
      if (watchOnlyWallet.walletImportSource != WalletImportSource.coconutVault) {
        realm.add(RealmExternalWallet(walletId, watchOnlyWallet.walletImportSource.name, walletBase: walletBase));
      }
    });

    return mapRealmToSingleSigWalletItem(walletBase, walletBase.descriptor, watchOnlyWallet.walletImportSource);
  }

  List<HotWalletMetadata> getHotWalletMetadataList() {
    return realm.all<RealmHotWalletMetadata>().map(mapRealmToHotWalletMetadata).toList(growable: false);
  }

  HotWalletMetadata? getHotWalletMetadata(int walletId) {
    final metadata = realm.find<RealmHotWalletMetadata>(walletId);
    return metadata == null ? null : mapRealmToHotWalletMetadata(metadata);
  }

  Future<void> updateHotWalletLifecycleState(int walletId, HotWalletLifecycleState state) async {
    final metadata = realm.find<RealmHotWalletMetadata>(walletId);
    if (metadata == null) {
      throw StateError('Hot wallet metadata not found: $walletId');
    }
    await realm.writeAsync(() {
      metadata.lifecycleStateName = state.name;
    });
  }

  /// A hot wallet may reuse the name of its matching watch-only wallet.
  /// Other database entries, including inactive hot wallets, remain conflicts.
  bool containsWalletName(String name, {int? excludeWalletId, String? matchingWatchOnlyDescriptor}) {
    final matchingAddress =
        matchingWatchOnlyDescriptor == null
            ? null
            : SingleSignatureWallet.fromDescriptor(matchingWatchOnlyDescriptor).getAddress(0);
    return realm.all<RealmWalletBase>().any((wallet) {
      if (wallet.id == excludeWalletId || wallet.name != name) return false;
      if (matchingAddress != null &&
          wallet.walletType == WalletType.singleSignature.name &&
          realm.find<RealmHotWalletMetadata>(wallet.id) == null &&
          SingleSignatureWallet.fromDescriptor(wallet.descriptor).getAddress(0) == matchingAddress) {
        return false;
      }
      return true;
    });
  }

  bool containsHotWalletDescriptor(String descriptor) {
    final address = SingleSignatureWallet.fromDescriptor(descriptor).getAddress(0);
    final hotWalletIds = realm.all<RealmHotWalletMetadata>().map((metadata) => metadata.walletId).toSet();
    return realm
        .all<RealmWalletBase>()
        .where((wallet) => hotWalletIds.contains(wallet.id))
        .any((wallet) => SingleSignatureWallet.fromDescriptor(wallet.descriptor).getAddress(0) == address);
  }

  bool hasSameHotWalletDescriptor(int walletId, String descriptor) {
    final walletBase = realm.find<RealmWalletBase>(walletId);
    if (walletBase == null || realm.find<RealmHotWalletMetadata>(walletId) == null) return false;
    return _isSameSinglesigKey(
      SingleSignatureWallet.fromDescriptor(descriptor),
      SingleSignatureWallet.fromDescriptor(walletBase.descriptor),
    );
  }

  int _getAccountIndex(String derivationPath) {
    final segments = derivationPath.split('/');
    if (segments.length < 4 || segments.first != 'm') {
      throw FormatException('Invalid single-signature derivation path: $derivationPath');
    }
    return int.parse(segments[3].replaceAll(RegExp(r"['hH]"), ''));
  }

  Future<void> updateHotWalletBackupVerified(
    int walletId, {
    required bool backupVerified,
    DateTime? backupVerifiedAt,
  }) async {
    final metadata = realm.find<RealmHotWalletMetadata>(walletId);
    if (metadata == null) {
      throw StateError('Hot wallet metadata not found');
    }
    await realm.writeAsync(() {
      metadata.backupVerified = backupVerified;
      metadata.backupVerifiedAt = backupVerified ? (backupVerifiedAt ?? DateTime.now()) : null;
    });
  }

  /// 탭루트 지갑 추가
  Future<TaprootWalletItem> addTaprootWallet(WatchOnlyWallet watchOnlyWallet) async {
    var id = _getNextWalletId();
    var realmWalletBase = RealmWalletBase(
      id,
      watchOnlyWallet.colorIndex,
      watchOnlyWallet.iconIndex,
      watchOnlyWallet.descriptor,
      watchOnlyWallet.name,
      WalletType.taproot.name,
    );
    var realmTaprootWallet = RealmTaprootWallet(
      id,
      jsonEncode(watchOnlyWallet.keyPathSeedInfos ?? const <String>[]),
      jsonEncode(
        watchOnlyWallet.scriptPathSeedInfos?.map((e) => e.toJson()).toList() ?? const <Map<String, dynamic>>[],
      ),
      walletBase: realmWalletBase,
      createdAtInVault: watchOnlyWallet.createdAtInVault,
    );

    realm.write(() {
      realm.add(realmWalletBase);
      realm.add(realmTaprootWallet);
    });

    _recordNextWalletId(id + 1);
    return mapRealmToTaprootWalletItem(realmTaprootWallet, watchOnlyWallet.descriptor);
  }

  /// 탭루트 지갑의 사용자 사전 선택 spend 경로 저장.
  /// 둘 다 가능한 wallet 의 송신 path 기본값을 지갑 상세에서 변경할 때 호출.
  /// 존재하지 않는 walletId 면 false 반환.
  Future<bool> updateTaprootDefaultSpendType(int walletId, TaprootSpendType type) async {
    final realmTaprootWallet = realm.query<RealmTaprootWallet>('id == $walletId').firstOrNull;
    if (realmTaprootWallet == null) return false;
    await realm.writeAsync(() {
      realmTaprootWallet.defaultSpendTypeName = type.name;
    });
    return true;
  }

  /// 멀티시그 지갑 추가
  Future<MultisigWalletItem> addMultisigWallet(WatchOnlyWallet walletSync) async {
    var id = _getNextWalletId();
    var realmWalletBase = RealmWalletBase(
      id,
      walletSync.colorIndex,
      walletSync.iconIndex,
      walletSync.descriptor,
      walletSync.name,
      WalletType.multiSignature.name,
    );
    var realmMultisigWallet = RealmMultisigWallet(
      id,
      MultisigSigner.toJsonList(walletSync.signers!),
      walletSync.requiredSignatureCount!,
      walletBase: realmWalletBase,
    );

    realm.write(() {
      realm.add(realmWalletBase);
      realm.add(realmMultisigWallet);
    });

    _recordNextWalletId(id + 1);

    return mapRealmToMultisigWalletItem(realmMultisigWallet, walletSync.descriptor);
  }

  /// 지갑 UI 정보 업데이트
  void updateWalletUI(int id, WatchOnlyWallet watchOnlyWallet) {
    final RealmWalletBase wallet = realm.all<RealmWalletBase>().query('id = $id').first;
    final RealmMultisigWallet? multisigWallet = realm.all<RealmMultisigWallet>().query('id = $id').firstOrNull;
    if (wallet.walletType == WalletType.multiSignature.name) {
      assert(multisigWallet != null);
    }

    // ui 정보 변경하기
    realm.write(() {
      wallet.name = watchOnlyWallet.name;
      wallet.colorIndex = watchOnlyWallet.colorIndex;
      wallet.iconIndex = watchOnlyWallet.iconIndex;

      if (multisigWallet != null) {
        multisigWallet.signersInJsonSerialization = MultisigSigner.toJsonList(watchOnlyWallet.signers!);
      }
    });
  }

  /// 지갑 삭제
  Future<void> deleteWallet(int walletId) async {
    final walletBaseResults = realm.query<RealmWalletBase>('id == $walletId');
    final walletBase = walletBaseResults.firstOrNull;

    if (walletBase == null) {
      return;
    }

    // signed draft의 SecureStorage 데이터 삭제
    await _transactionDraftRepository.deleteAllByWalletId(walletId);

    final transactions = realm.query<RealmTransaction>('walletId == $walletId');
    final walletBalance = realm.query<RealmWalletBalance>('walletId == $walletId');
    final walletAddress = realm.query<RealmWalletAddress>('walletId == $walletId');
    final utxos = realm.query<RealmUtxo>('walletId == $walletId');
    final pendingUtxoLocks = realm.query<RealmPendingUtxoLock>('walletId == $walletId');
    final utxoTags = realm.query<RealmUtxoTag>('walletId == $walletId');
    final scriptStatuses = realm.query<RealmScriptStatus>('walletId == $walletId');

    final realmMultisigWalletResults =
        walletBase.walletType == WalletType.multiSignature.name
            ? realm.query<RealmMultisigWallet>('id == $walletId')
            : null;
    final realmMultisigWallet = realmMultisigWalletResults?.first;

    final realmExternalWalletResults =
        walletBase.walletType == WalletType.singleSignature.name
            ? realm.query<RealmExternalWallet>('id == $walletId')
            : null;
    final realmExternalWallet = realmExternalWalletResults?.firstOrNull;

    final realmTaprootWalletResults =
        walletBase.walletType == WalletType.taproot.name ? realm.query<RealmTaprootWallet>('id == $walletId') : null;
    final realmTaprootWallet = realmTaprootWalletResults?.firstOrNull;
    final hotWalletMetadata = realm.find<RealmHotWalletMetadata>(walletId);

    await realm.writeAsync(() {
      realm.delete(walletBase);
      if (transactions.isNotEmpty) {
        realm.deleteMany(transactions);
      }
      if (realmMultisigWallet != null) {
        realm.delete(realmMultisigWallet);
      }
      if (realmExternalWallet != null) {
        realm.delete(realmExternalWallet);
      }
      if (realmTaprootWallet != null) {
        realm.delete(realmTaprootWallet);
      }
      if (hotWalletMetadata != null) {
        realm.delete(hotWalletMetadata);
      }
      if (walletBalance.isNotEmpty) {
        realm.deleteMany(walletBalance);
      }
      if (walletAddress.isNotEmpty) {
        realm.deleteMany(walletAddress);
      }
      if (utxos.isNotEmpty) {
        realm.deleteMany(utxos);
      }
      UtxoRepository.clearSendStateInWrite(realm, walletId, unresolved: true);
      if (pendingUtxoLocks.isNotEmpty) {
        realm.deleteMany(pendingUtxoLocks);
      }
      if (utxoTags.isNotEmpty) {
        realm.deleteMany(utxoTags);
      }
      if (scriptStatuses.isNotEmpty) {
        realm.deleteMany(scriptStatuses);
      }
    });

    // 휴대폰에 둔 패스프레이즈 힌트 사본만 지운다. 서버 사본은 복구용이라 남긴다
    try {
      await SecureStorageRepository().delete(key: '${SecureStorageKeys.passphraseHintPrefix}$walletId');
    } catch (e) {
      Logger.error('[deleteWallet] passphrase hint cache delete failed: $e');
    }
  }

  /// 지갑 재동기화를 위해 온체인 데이터를 초기화한다.
  /// deleteWallet과 달리 지갑 row 자체와 RealmUtxoTag/RealmTransactionMemo는 남겨둔다.
  Future<void> resetWalletForResync(int walletId) async {
    final walletBase = realm.find<RealmWalletBase>(walletId);
    if (walletBase == null) {
      throw StateError('[resetWalletForResync] Wallet not found: $walletId');
    }

    await _transactionDraftRepository.deleteAllByWalletId(walletId);

    final transactions = realm.query<RealmTransaction>('walletId == $walletId');
    final walletBalance = realm.query<RealmWalletBalance>('walletId == $walletId');
    final walletAddress = realm.query<RealmWalletAddress>('walletId == $walletId');
    final utxos = realm.query<RealmUtxo>('walletId == $walletId');
    final scriptStatuses = realm.query<RealmScriptStatus>('walletId == $walletId');

    await realm.writeAsync(() {
      _utxos.recoverWalletBroadcastsInWrite(walletId);
      if (transactions.isNotEmpty) {
        realm.deleteMany(transactions);
      }
      if (walletBalance.isNotEmpty) {
        realm.deleteMany(walletBalance);
      }
      if (walletAddress.isNotEmpty) {
        realm.deleteMany(walletAddress);
      }
      if (utxos.isNotEmpty) {
        realm.deleteMany(utxos);
      }
      UtxoRepository.clearSendStateInWrite(realm, walletId);
      if (scriptStatuses.isNotEmpty) {
        realm.deleteMany(scriptStatuses);
      }

      walletBase.usedReceiveIndex = -1;
      walletBase.usedChangeIndex = -1;
      walletBase.generatedReceiveIndex = -1;
      walletBase.generatedChangeIndex = -1;
    });
  }

  /// 다음 지갑 ID 가져오기
  int _getNextWalletId() {
    var id = _sharedPrefs.getInt(SharedPrefKeys.kNextIdField);
    if (id == 0) {
      return 1;
    }
    return id;
  }

  /// 다음 지갑 ID 기록
  void _recordNextWalletId(int value) {
    _sharedPrefs.setInt(SharedPrefKeys.kNextIdField, value);
  }

  /// 지갑 베이스 조회
  RealmWalletBase getWalletBase(int walletId) {
    final realmWalletBase = realm.find<RealmWalletBase>(walletId);
    if (realmWalletBase == null) {
      throw StateError('[getWalletBase] Wallet not found');
    }
    return realmWalletBase;
  }

  RealmWalletBalance updateWalletBalance(int walletId, Balance balance) {
    final realmWalletBase = realm.find<RealmWalletBase>(walletId);
    final balanceResults = realm.query<RealmWalletBalance>('walletId == $walletId');

    if (realmWalletBase == null) {
      throw StateError('[updateWalletBalance] Wallet not found');
    }

    final realmWalletBalance = balanceResults.firstOrNull ?? _createNewWalletBalance(realmWalletBase, balance);

    realm.write(() {
      realmWalletBalance.total = balance.total;
      realmWalletBalance.confirmed = balance.confirmed;
      realmWalletBalance.unconfirmed = balance.unconfirmed;
    });

    return realmWalletBalance;
  }

  Future<RealmWalletBalance?> accumulateWalletBalance(int walletId, Balance balanceDiff) async {
    final realmWalletBalance = getWalletBalance(walletId);
    if (realmWalletBalance == null) {
      Logger.log('[accumulateWalletBalance] Skipped balance update for deleted wallet: $walletId');
      return null;
    }

    await realm.writeAsync(() {
      realmWalletBalance.total += balanceDiff.total;
      realmWalletBalance.confirmed += balanceDiff.confirmed;
      realmWalletBalance.unconfirmed += balanceDiff.unconfirmed;
    });
    return realmWalletBalance;
  }

  RealmWalletBalance _createNewWalletBalance(RealmWalletBase realmWalletBase, Balance walletBalance) {
    return realm.write(() {
      // 조회 이후 다른 isolate가 먼저 생성했을 수 있으므로 쓰기 잠금 안에서 다시 확인한다.
      final existing = realm.query<RealmWalletBalance>('walletId == ${realmWalletBase.id}').firstOrNull;
      if (existing != null) return existing;

      final key = (RealmWalletBalance).toString();
      final counter = realm.find<RealmIntegerId>(key) ?? realm.add(RealmIntegerId(key, 1));
      final nextId = counter.value + 1;
      final balance = realm.add(
        RealmWalletBalance(
          nextId,
          realmWalletBase.id,
          walletBalance.confirmed + walletBalance.unconfirmed,
          walletBalance.confirmed,
          walletBalance.unconfirmed,
        ),
      );
      counter.value = nextId;
      return balance;
    });
  }

  RealmWalletBalance? getWalletBalance(int walletId) {
    final realmWalletBase = realm.find<RealmWalletBase>(walletId);
    if (realmWalletBase == null) {
      return null;
    }

    final realmWalletBalance = realm.query<RealmWalletBalance>('walletId == $walletId').firstOrNull;

    if (realmWalletBalance == null) {
      return _createNewWalletBalance(realmWalletBase, Balance(0, 0));
    }

    return realmWalletBalance;
  }

  void updateMasterFingerprint(int walletId, String newDescriptor) {
    final realmWalletBase = realm.find<RealmWalletBase>(walletId);
    if (realmWalletBase == null) {
      throw StateError('[updateMasterFingerprint] Wallet not found');
    }

    final oldDescriptor = realmWalletBase.descriptor;
    realm.write(() {
      realmWalletBase.descriptor = newDescriptor;
    });

    Logger.log('[updateMasterFingerprint] before: $oldDescriptor');
    Logger.log('[updateMasterFingerprint] after : ${realm.find<RealmWalletBase>(walletId)?.descriptor}');
  }
}
