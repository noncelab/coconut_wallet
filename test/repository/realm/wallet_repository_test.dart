import 'dart:convert';
import 'dart:io';

import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/constants/secure_keys.dart';
import 'package:coconut_wallet/enums/wallet_enums.dart';
import 'package:coconut_wallet/model/wallet/balance.dart';
import 'package:coconut_wallet/model/wallet/hot_wallet_metadata.dart';
import 'package:coconut_wallet/model/wallet/taproot_wallet_item.dart';
import 'package:coconut_wallet/model/wallet/watch_only_wallet.dart';
import 'package:coconut_wallet/repository/realm/model/coconut_wallet_model.dart';
import 'package:coconut_wallet/repository/realm/service/realm_id_service.dart';
import 'package:coconut_wallet/repository/realm/transaction_draft_repository.dart';
import 'package:coconut_wallet/repository/realm/wallet_repository.dart';
import 'package:coconut_wallet/repository/shared_preference/shared_prefs_repository.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/providers/view_model/wallet_detail/taproot_wallet_backup_view_model.dart';
import 'package:coconut_wallet/repository/realm/realm_manager.dart';
import 'package:coconut_wallet/widgets/features/qr/animated_qr/scan_data_handler/coconut_wallet_add_qr_scan_data_handler.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:realm/realm.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../fixtures/legacy_inheritance_fixtures.dart';
import '../../mock/realm/realm_transaction_mock.dart';
import '../../mock/realm/realm_utxo_mock.dart';
import '../../mock/utxo_mock.dart';
import 'test_realm_manager.dart';

const _parentTaprootXpub =
    "tpubDDMbU29QrSafD2Ui4yGv31Xp3PPSMvudreoohYjR8xLTng7hbsjYwUTeRhiKULFqX16M5M8zZh9siw5i6RRyisc6LtWjr1FwBYTiZUGGYJN";
const _childTaprootXpub =
    "tpubDCp2emt17Ng6ujD8BC6ScL4vfwhN3nAJQ8kCqLjRQHxcFhWt6YK5Ws6UcKD6HgLCZuwU8DryKo7h2gpieLa7Q9YF1AqfL9XiF7349nHaLi8";
const _inheritanceMiniscript = "and_v(v:pk([70C4E9DE/86'/1'/0']$_childTaprootXpub/<0;1>/*),after(500000000))";
const _legacyInheritanceMiniscript = "and_v(after_drop(500000000),pk([70C4E9DE/86'/1'/0']$_childTaprootXpub/<0;1>/*))";

const _oneParentDescriptor = "tr([9B1441E4/86'/1'/0']$_parentTaprootXpub/<0;1>/*,{$_inheritanceMiniscript})#652j50l8";

const _singlesigDescriptor =
    "wpkh([D45AA182/84'/1'/0']vpub5YtEovN9MqeUZxWqdpUKngsiaLCPFY34KpWGQVk9Tjq8G5SYcRFj9s5aCKeAQYGunG7LrFkA5obtH8kPJiv92JtWHfRvnir6PDvhd4p93Pp/<0;1>/*)#rcn2hj6y";

class _TaprootBackupWalletProvider extends Fake implements WalletProvider {
  _TaprootBackupWalletProvider(this.wallet);

  final TaprootWalletItem wallet;

  @override
  TaprootWalletItem getWalletById(int id) => wallet;

  @override
  Future<void> acknowledgeOlderToAfterBackupUpdate(int walletId) async {}
}

void main() {
  late TestRealmManager realmManager;
  late WalletRepository walletRepository;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    // ignore: deprecated_member_use_from_same_package
    SharedPrefsRepository().setSharedPreferencesForTest(await SharedPreferences.getInstance());
    realmManager = await setupTestRealmManager();
    walletRepository = WalletRepository(realmManager, TransactionDraftRepository(realmManager));
  });

  tearDown(() {
    realmManager.reset();
    realmManager.dispose();
  });

  for (final parentCount in [1, 2]) {
    for (final capability in ['parent', 'beneficiary', 'both']) {
      test('1.1.5 persistence and backup: $parentCount parents, $capability capability', () async {
        const secondParent =
            'tpubDDJ3csugKLHjjx6HpLQLc9kpbQs5Kh1Kp3riEQ7Zm9YebjK8v7eFcZKdVRSuVDeXcjU3yM2e1cZXe1T7cTtPJQZvow5EovmgNoV6zgEJdc9';
        const miniscript = "and_v(v:after(1792646340),pk([70C4E9DE/86'/1'/0']$_childTaprootXpub/<0;1>/*))";
        const firstKey = "[9B1441E4/86'/1'/0']$_parentTaprootXpub/<0;1>/*";
        final key = parentCount == 1 ? firstKey : "musig($firstKey,[57450F41/86'/1'/0']$secondParent/<0;1>/*)";
        final descriptor = Descriptor.parse('tr($key,$miniscript)', ignoreChecksum: true).serialize();
        final createdAt = DateTime.utc(2026, 10, 22, 14, 20);
        final original = WatchOnlyWallet.fromJson({
          'name': 'New inheritance',
          'descriptor': descriptor,
          'colorIndex': 2,
          'iconIndex': 3,
          'createdAt': createdAt.toIso8601String(),
          'keyPathSeedInfos': capability == 'beneficiary' ? <String>[] : [_parentTaprootXpub],
          'scriptPathSeedInfos':
              capability == 'parent'
                  ? <Map<String, dynamic>>[]
                  : [
                    {
                      'miniscript': miniscript,
                      'extendedPublicKeys': [_childTaprootXpub],
                    },
                  ],
        });
        expect(original.isSupportedTaprootConfiguration, isTrue);
        final directory = Directory.systemTemp.createTempSync('taproot_115_');
        final config = Configuration.local(realmAllSchemas, path: '${directory.path}/wallet.realm');
        var database = Realm(config);
        try {
          var manager = RealmManager.withRealm(database);
          var repository = WalletRepository(manager, TransactionDraftRepository(manager));
          final saved = await repository.addTaprootWallet(original);
          await repository.updateTaprootDefaultSpendType(saved.id, TaprootSpendType.scriptPath);
          database.close();
          database = Realm(config);
          manager = RealmManager.withRealm(database);
          repository = WalletRepository(manager, TransactionDraftRepository(manager));
          final restored = (await repository.getWalletItemList()).single as TaprootWalletItem;
          expect(restored.descriptor, descriptor);
          expect(restored.name, original.name);
          expect(restored.colorIndex, 2);
          expect(restored.iconIndex, 3);
          expect(restored.createdAtInVault, createdAt);
          expect(restored.canSpendViaKeyPath, capability != 'beneficiary');
          expect(restored.canSpendViaScriptPath, capability != 'parent');
          expect(
            restored.defaultSpendType,
            capability == 'parent' ? TaprootSpendType.keyPath : TaprootSpendType.scriptPath,
          );
          final backup = TaprootWalletBackupViewModel(_TaprootBackupWalletProvider(restored), restored.id);
          final handler = CoconutWalletAddQrScanDataHandler();
          final qr = backup.walletQrDataMap['Wallet Info']!;
          expect(handler.validateFormat(qr), isTrue);
          expect(handler.joinData(qr), isTrue);
          final imported = handler.result as WatchOnlyWallet;
          expect(imported.descriptor, descriptor);
          expect(imported.createdAtInVault, createdAt);
          expect(imported.keyPathSeedInfos, original.keyPathSeedInfos);
          expect(
            imported.scriptPathSeedInfos!.map((info) => info.toJson()),
            original.scriptPathSeedInfos!.map((info) => info.toJson()),
          );
          final reimported = await repository.addTaprootWallet(imported);
          final expected = TaprootWallet.fromDescriptor(descriptor);
          for (final isChange in [false, true]) {
            for (final index in [0, 1, 19]) {
              final address = expected.getAddress(index, isChange: isChange);
              expect(restored.walletBase.getAddress(index, isChange: isChange), address);
              expect(reimported.walletBase.getAddress(index, isChange: isChange), address);
            }
          }
          backup.dispose();
        } finally {
          if (!database.isClosed) database.close();
          directory.deleteSync(recursive: true);
        }
      });
    }
  }

  group('WalletRepository - 싱글시그', () {
    WatchOnlyWallet createSinglesigWallet({
      String name = 'Hot Wallet',
      WalletImportSource source = WalletImportSource.coconutVault,
    }) {
      return WatchOnlyWallet(name, 0, 0, _singlesigDescriptor, null, null, source.name);
    }

    test('DB 이름 검사는 같은 주소의 보기 전용만 예외로 허용한다', () async {
      final watchOnly = await walletRepository.addSinglesigWallet(createSinglesigWallet(name: 'Shared'));
      expect(walletRepository.containsWalletName('Shared'), isTrue);
      expect(walletRepository.containsWalletName('Shared', matchingWatchOnlyDescriptor: _singlesigDescriptor), isFalse);
      expect(walletRepository.containsWalletName('Shared', excludeWalletId: watchOnly.id), isFalse);
      await walletRepository.addHotWallet(
        createSinglesigWallet(name: 'Shared'),
        secureStorageKey: 'test-key',
        backupVerified: false,
        enterPassphraseWhenSigning: false,
        createdAt: DateTime.utc(2026),
        lifecycleState: HotWalletLifecycleState.creating,
      );
      expect(walletRepository.containsWalletName('Shared', matchingWatchOnlyDescriptor: _singlesigDescriptor), isTrue);
    });

    test('지갑 삭제 테스트', () async {
      final walletBase = RealmWalletBase(
        1,
        0,
        0,
        'encrypted_descriptor',
        'Test Wallet',
        WalletType.singleSignature.name,
      );
      realmManager.realm.write(() => realmManager.realm.add(walletBase));

      await walletRepository.deleteWallet(1);

      expect(realmManager.realm.all<RealmWalletBase>().length, 0);
    });

    test('지갑을 지우면 그 지갑의 패스프레이즈 힌트 사본만 휴대폰에서 지운다', () async {
      FlutterSecureStorage.setMockInitialValues({
        '${SecureStorageKeys.passphraseHintPrefix}1': 'wallet 1',
        '${SecureStorageKeys.passphraseHintPrefix}2': 'wallet 2',
      });
      for (final id in [1, 2]) {
        final walletBase = RealmWalletBase(
          id,
          0,
          0,
          'encrypted_descriptor',
          'Wallet $id',
          WalletType.singleSignature.name,
        );
        realmManager.realm.write(() => realmManager.realm.add(walletBase));
      }

      await walletRepository.deleteWallet(1);

      expect(await const FlutterSecureStorage().readAll(), {'${SecureStorageKeys.passphraseHintPrefix}2': 'wallet 2'});
    });

    test('삭제된 지갑의 잔액 조회와 누적 요청을 무시함', () async {
      final firstHotWallet = await walletRepository.addHotWallet(
        createSinglesigWallet(name: 'Hot Wallet 1'),
        secureStorageKey: 'local_wallet_seed_regtest_1',
        backupVerified: true,
        enterPassphraseWhenSigning: false,
        createdAt: DateTime.utc(2026, 8, 11),
      );
      await walletRepository.addHotWallet(
        createSinglesigWallet(name: 'Hot Wallet 2'),
        secureStorageKey: 'local_wallet_seed_regtest_2',
        backupVerified: true,
        enterPassphraseWhenSigning: false,
        createdAt: DateTime.utc(2026, 8, 11),
      );
      final watchOnlyWallet = await walletRepository.addSinglesigWallet(
        createSinglesigWallet(name: 'Watch-only Wallet', source: WalletImportSource.extendedPublicKey),
      );

      await walletRepository.deleteWallet(watchOnlyWallet.id);

      expect(walletRepository.getWalletBalance(watchOnlyWallet.id), isNull);
      expect(await walletRepository.accumulateWalletBalance(watchOnlyWallet.id, Balance(1, 0)), isNull);
      expect(walletRepository.getWalletBalance(firstHotWallet.id), isNotNull);
    });

    test('핫월렛 생성 시 지갑과 hot wallet metadata가 함께 저장됨', () async {
      final created = await walletRepository.addHotWallet(
        createSinglesigWallet(),
        secureStorageKey: 'local_wallet_seed_regtest_1',
        backupVerified: true,
        enterPassphraseWhenSigning: true,
        createdAt: DateTime.utc(2026, 7, 20),
        lifecycleState: HotWalletLifecycleState.active,
      );

      final wallet = (await walletRepository.getWalletItemList()).single;
      expect(created.id, wallet.id);
      expect(wallet.hasLocalKey, isTrue);
      expect(wallet.signingMethod, WalletSigningMethod.localSigner);
      expect(wallet.hotWalletMetadata?.secureStorageKey, 'local_wallet_seed_regtest_1');
      expect(wallet.hotWalletMetadata?.masterFingerprint, 'D45AA182');
      expect(wallet.hotWalletMetadata?.enterPassphraseWhenSigning, isTrue);
      expect(wallet.hotWalletMetadata?.backupVerifiedAt, DateTime.utc(2026, 7, 20));
    });

    test('니모닉 백업 확인 시 완료 일시를 저장함', () async {
      final created = await walletRepository.addHotWallet(
        createSinglesigWallet(),
        secureStorageKey: 'local_wallet_seed_regtest_1',
        backupVerified: false,
        enterPassphraseWhenSigning: false,
        createdAt: DateTime.utc(2026, 7, 20),
        lifecycleState: HotWalletLifecycleState.active,
      );
      expect(created.hotWalletMetadata?.backupVerifiedAt, isNull);

      final verifiedAt = DateTime.utc(2026, 9, 22, 6, 30);
      await walletRepository.updateHotWalletBackupVerified(
        created.id,
        backupVerified: true,
        backupVerifiedAt: verifiedAt,
      );

      final wallet = (await walletRepository.getWalletItemList()).single;
      expect(wallet.hotWalletMetadata?.backupVerified, isTrue);
      expect(wallet.hotWalletMetadata?.backupVerifiedAt, verifiedAt);
    });

    test('외부 출처 싱글시그는 핫월렛 생성 경로로 저장할 수 없음', () async {
      expect(
        () => walletRepository.addHotWallet(
          createSinglesigWallet(source: WalletImportSource.keystone),
          secureStorageKey: 'local_wallet_seed_regtest_1',
          backupVerified: true,
          enterPassphraseWhenSigning: false,
          createdAt: DateTime.utc(2026, 7, 20),
        ),
        throwsArgumentError,
      );
      expect(realmManager.realm.all<RealmHotWalletMetadata>(), isEmpty);
      expect(realmManager.realm.all<RealmWalletBase>(), isEmpty);
    });

    test('같은 descriptor의 Watch-only와 핫월렛을 각각 저장할 수 있음', () async {
      await walletRepository.addSinglesigWallet(createSinglesigWallet(name: 'Watch-only'));
      await walletRepository.addHotWallet(
        createSinglesigWallet(),
        secureStorageKey: 'local_wallet_seed_regtest_1',
        backupVerified: true,
        enterPassphraseWhenSigning: false,
        createdAt: DateTime.utc(2026, 7, 20),
        lifecycleState: HotWalletLifecycleState.active,
      );

      final wallets = await walletRepository.getWalletItemList();
      expect(wallets, hasLength(2));
      expect(wallets.where((wallet) => wallet.hasLocalKey), hasLength(1));
      expect(wallets.where((wallet) => !wallet.hasLocalKey), hasLength(1));
    });

    test('Watch-only를 같은 ID의 핫월렛으로 전환하면 캐시와 지갑 정보가 유지됨', () async {
      final watchOnly = await walletRepository.addSinglesigWallet(
        createSinglesigWallet(name: 'Existing Watch-only', source: WalletImportSource.extendedPublicKey),
      );
      final walletBase = realmManager.realm.find<RealmWalletBase>(watchOnly.id)!;
      final createdAt = DateTime.utc(2026, 9, 9);
      realmManager.realm.write(() {
        walletBase.generatedReceiveIndex = 30;
        walletBase.usedReceiveIndex = 12;
        realmManager.realm.add(
          RealmWalletAddress(
            1001,
            watchOnly.id,
            'tb1qcachedaddress',
            12,
            false,
            'm/84\'/1\'/0\'/0/12',
            true,
            100,
            0,
            100,
          ),
        );
        realmManager.realm.add(RealmWalletBalance(1002, watchOnly.id, 100, 100, 0));
        realmManager.realm.add(
          RealmTransactionMock.getMock(id: 1003, walletId: watchOnly.id, transactionHash: 'preserved-tx'),
        );
        realmManager.realm.add(
          RealmUtxoMock.getMock(id: 'preserved-tx:0', walletId: watchOnly.id, transactionHash: 'preserved-tx'),
        );
        realmManager.realm.add(
          RealmUtxoTag('tag-1', watchOnly.id, 'Preserved tag', 2, createdAt, utxoIdList: const ['preserved-tx:0']),
        );
        realmManager.realm.add(
          RealmScriptStatus('${watchOnly.id}:script', '0014script', 'status', watchOnly.id, createdAt),
        );
      });

      final converted = await walletRepository.convertWatchOnlyToHotWallet(
        watchOnly.id,
        expectedDescriptor: _singlesigDescriptor,
        secureStorageKey: 'hot_wallet_secret_converted',
        backupVerified: true,
        enterPassphraseWhenSigning: false,
        createdAt: createdAt,
      );

      expect(converted.id, watchOnly.id);
      expect(converted.name, 'Existing Watch-only');
      expect(converted.hasLocalKey, isTrue);
      expect(realmManager.realm.find<RealmWalletBase>(watchOnly.id)?.generatedReceiveIndex, 30);
      expect(realmManager.realm.find<RealmWalletBase>(watchOnly.id)?.usedReceiveIndex, 12);
      expect(realmManager.realm.query<RealmWalletAddress>('walletId == ${watchOnly.id}'), hasLength(1));
      expect(realmManager.realm.query<RealmWalletBalance>('walletId == ${watchOnly.id}'), hasLength(1));
      expect(realmManager.realm.query<RealmTransaction>('walletId == ${watchOnly.id}'), hasLength(1));
      expect(realmManager.realm.query<RealmUtxo>('walletId == ${watchOnly.id}'), hasLength(1));
      expect(realmManager.realm.query<RealmUtxoTag>('walletId == ${watchOnly.id}'), hasLength(1));
      expect(realmManager.realm.query<RealmScriptStatus>('walletId == ${watchOnly.id}'), hasLength(1));
      expect(realmManager.realm.find<RealmExternalWallet>(watchOnly.id), isNull);
      expect(
        realmManager.realm.find<RealmHotWalletMetadata>(watchOnly.id)?.lifecycleStateName,
        HotWalletLifecycleState.active.name,
      );
      expect((await walletRepository.getWalletItemList()).single.id, watchOnly.id);
    });

    test('MFP 없는 Watch-only 전환 시 저장된 descriptor와 반환 객체의 MFP를 함께 갱신함', () async {
      final expected = SingleSignatureWallet.fromDescriptor(_singlesigDescriptor);
      final placeholder = SingleSignatureWallet.fromExtendedPublicKey(
        expected.addressType,
        expected.keyStore.extendedPublicKey.serialize(),
        '00000000',
      );
      final watchOnly = await walletRepository.addSinglesigWallet(
        WatchOnlyWallet('No MFP', 0, 0, placeholder.descriptor, null, null, WalletImportSource.extendedPublicKey.name),
      );
      final converted = await walletRepository.convertWatchOnlyToHotWallet(
        watchOnly.id,
        expectedDescriptor: _singlesigDescriptor,
        secureStorageKey: 'converted_no_mfp',
        backupVerified: true,
        enterPassphraseWhenSigning: false,
        createdAt: DateTime.utc(2026, 9, 26),
      );
      expect(converted.id, watchOnly.id);
      expect(converted.walletBase.getAddress(0), placeholder.getAddress(0));
      expect(converted.walletBase.getAddress(0, isChange: true), placeholder.getAddress(0, isChange: true));
      expect(realmManager.realm.find<RealmWalletBase>(watchOnly.id)!.descriptor, _singlesigDescriptor);
      final returnedWallet = converted.walletBase as SingleSignatureWallet;
      expect(returnedWallet.keyStore.masterFingerprint, expected.keyStore.masterFingerprint);
      expect(converted.hotWalletMetadata!.masterFingerprint, returnedWallet.keyStore.masterFingerprint);
      final reloaded = (await walletRepository.getWalletItemList()).single.walletBase as SingleSignatureWallet;
      expect(reloaded.keyStore.masterFingerprint, expected.keyStore.masterFingerprint);
    });

    test('Watch-only 전환 검증이 실패하면 기존 지갑을 변경하지 않음', () async {
      final watchOnly = await walletRepository.addSinglesigWallet(
        createSinglesigWallet(name: 'Existing Watch-only', source: WalletImportSource.extendedPublicKey),
      );
      final differentDescriptor = SingleSignatureVault.random().descriptor;

      await expectLater(
        walletRepository.convertWatchOnlyToHotWallet(
          watchOnly.id,
          expectedDescriptor: differentDescriptor,
          secureStorageKey: 'hot_wallet_secret_invalid',
          backupVerified: true,
          enterPassphraseWhenSigning: false,
          createdAt: DateTime.utc(2026, 9, 9),
        ),
        throwsA(isA<StateError>()),
      );

      expect(realmManager.realm.find<RealmWalletBase>(watchOnly.id), isNotNull);
      expect(realmManager.realm.find<RealmExternalWallet>(watchOnly.id), isNotNull);
      expect(realmManager.realm.find<RealmHotWalletMetadata>(watchOnly.id), isNull);
      expect((await walletRepository.getWalletItemList()).single.hasLocalKey, isFalse);
    });

    test('니모닉이 없는 핫월렛에 같은 시드의 secret을 다시 연결하면 지갑 ID와 정보가 유지됨', () async {
      final hotWallet = await walletRepository.addHotWallet(
        createSinglesigWallet(name: 'Moved Hot Wallet'),
        secureStorageKey: 'hot_wallet_secret_previous',
        backupVerified: false,
        enterPassphraseWhenSigning: false,
        createdAt: DateTime.utc(2026, 9, 9),
        lifecycleState: HotWalletLifecycleState.recoveryRequired,
      );
      final replacedAt = DateTime.utc(2026, 11, 28);

      final replaced = await walletRepository.replaceHotWalletSecret(
        hotWallet.id,
        expectedDescriptor: hotWallet.descriptor,
        secureStorageKey: 'hot_wallet_secret_replaced',
        enterPassphraseWhenSigning: true,
        replacedAt: replacedAt,
      );

      expect(replaced.id, hotWallet.id);
      expect(replaced.name, 'Moved Hot Wallet');
      final metadata = walletRepository.getHotWalletMetadata(hotWallet.id)!;
      expect(metadata.secureStorageKey, 'hot_wallet_secret_replaced');
      expect(metadata.enterPassphraseWhenSigning, isTrue);
      expect(metadata.backupVerified, isTrue);
      expect(metadata.backupVerifiedAt, replacedAt);
      expect(metadata.lifecycleState, HotWalletLifecycleState.active);
      expect((await walletRepository.getWalletItemList()).single.id, hotWallet.id);
    });

    test('생성·삭제 중인 핫월렛에는 secret을 교체하지 않음', () async {
      final deleting = await walletRepository.addHotWallet(
        createSinglesigWallet(),
        secureStorageKey: 'hot_wallet_secret_deleting',
        backupVerified: true,
        enterPassphraseWhenSigning: false,
        createdAt: DateTime.utc(2026, 9, 9),
        lifecycleState: HotWalletLifecycleState.deleting,
      );

      await expectLater(
        walletRepository.replaceHotWalletSecret(
          deleting.id,
          expectedDescriptor: deleting.descriptor,
          secureStorageKey: 'hot_wallet_secret_new',
          enterPassphraseWhenSigning: false,
          replacedAt: DateTime.utc(2026, 11, 30),
        ),
        throwsA(isA<StateError>()),
      );

      final metadata = walletRepository.getHotWalletMetadata(deleting.id)!;
      expect(metadata.secureStorageKey, 'hot_wallet_secret_deleting');
      expect(metadata.lifecycleState, HotWalletLifecycleState.deleting);
    });

    test('지정한 핫월렛과 descriptor가 같은지 비교', () async {
      final hotWallet = await walletRepository.addHotWallet(
        createSinglesigWallet(),
        secureStorageKey: 'hot_wallet_secret_compare',
        backupVerified: true,
        enterPassphraseWhenSigning: false,
        createdAt: DateTime.utc(2026, 9, 9),
        lifecycleState: HotWalletLifecycleState.recoveryRequired,
      );

      expect(walletRepository.hasSameHotWalletDescriptor(hotWallet.id, hotWallet.descriptor), isTrue);
      expect(
        walletRepository.hasSameHotWalletDescriptor(hotWallet.id, SingleSignatureVault.random().descriptor),
        isFalse,
      );
      expect(walletRepository.hasSameHotWalletDescriptor(hotWallet.id + 100, hotWallet.descriptor), isFalse);
    });

    test('다른 시드로 secret 교체를 시도하면 기존 핫월렛을 변경하지 않음', () async {
      final hotWallet = await walletRepository.addHotWallet(
        createSinglesigWallet(),
        secureStorageKey: 'hot_wallet_secret_previous',
        backupVerified: true,
        enterPassphraseWhenSigning: false,
        createdAt: DateTime.utc(2026, 9, 9),
        lifecycleState: HotWalletLifecycleState.active,
      );

      await expectLater(
        walletRepository.replaceHotWalletSecret(
          hotWallet.id,
          expectedDescriptor: SingleSignatureVault.random().descriptor,
          secureStorageKey: 'hot_wallet_secret_other_seed',
          enterPassphraseWhenSigning: false,
          replacedAt: DateTime.utc(2026, 11, 28),
        ),
        throwsA(isA<StateError>()),
      );

      expect(walletRepository.getHotWalletMetadata(hotWallet.id)!.secureStorageKey, 'hot_wallet_secret_previous');
    });

    test('생성·삭제 중인 핫월렛은 목록에서 빼고, 니모닉 없는 recoveryRequired 핫월렛은 보여 줌', () async {
      final creating = await walletRepository.addHotWallet(
        createSinglesigWallet(name: 'Creating Wallet'),
        secureStorageKey: 'hot_wallet_secret_creating',
        backupVerified: false,
        enterPassphraseWhenSigning: false,
        createdAt: DateTime.utc(2026, 9, 9),
      );
      final deleting = await walletRepository.addHotWallet(
        createSinglesigWallet(name: 'Deleting Wallet'),
        secureStorageKey: 'hot_wallet_secret_deleting',
        backupVerified: true,
        enterPassphraseWhenSigning: false,
        createdAt: DateTime.utc(2026, 9, 9),
        lifecycleState: HotWalletLifecycleState.deleting,
      );
      final recoveryRequired = await walletRepository.addHotWallet(
        createSinglesigWallet(name: 'Recovery Wallet'),
        secureStorageKey: 'hot_wallet_secret_recovery',
        backupVerified: true,
        enterPassphraseWhenSigning: false,
        createdAt: DateTime.utc(2026, 9, 9),
        lifecycleState: HotWalletLifecycleState.recoveryRequired,
      );
      final active = await walletRepository.addHotWallet(
        createSinglesigWallet(name: 'Active Wallet'),
        secureStorageKey: 'hot_wallet_secret_active',
        backupVerified: true,
        enterPassphraseWhenSigning: false,
        createdAt: DateTime.utc(2026, 9, 9),
        lifecycleState: HotWalletLifecycleState.active,
      );

      final wallets = await walletRepository.getWalletItemList();

      expect(wallets.map((wallet) => wallet.id), unorderedEquals([active.id, recoveryRequired.id]));
      expect(wallets.map((wallet) => wallet.id), isNot(contains(creating.id)));
      expect(wallets.map((wallet) => wallet.id), isNot(contains(deleting.id)));
    });

    test('lifecycle 상태를 active로 변경하면 지갑 목록에 포함됨', () async {
      final wallet = await walletRepository.addHotWallet(
        createSinglesigWallet(),
        secureStorageKey: 'hot_wallet_secret_pending',
        backupVerified: false,
        enterPassphraseWhenSigning: false,
        createdAt: DateTime.utc(2026, 9, 9),
      );
      expect(await walletRepository.getWalletItemList(), isEmpty);

      await walletRepository.updateHotWalletLifecycleState(wallet.id, HotWalletLifecycleState.active);

      expect((await walletRepository.getWalletItemList()).single.id, wallet.id);
    });

    test('deleteWallet: RealmUtxoTag도 함께 삭제', () async {
      final walletBase = RealmWalletBase(
        1,
        0,
        0,
        'encrypted_descriptor',
        'Test Wallet',
        WalletType.singleSignature.name,
      );

      realmManager.realm.write(() {
        realmManager.realm.add(walletBase);
        realmManager.realm.add(
          RealmUtxoTag('tag-id-1', 1, '삭제 대상 태그', 0, DateTime.utc(2026, 8, 28))..utxoIdList.add('utxo-id-1'),
        );
        realmManager.realm.add(
          RealmUtxoTag('tag-id-2', 2, '다른 지갑 태그', 0, DateTime.utc(2026, 8, 28))..utxoIdList.add('utxo-id-2'),
        );
      });

      await walletRepository.deleteWallet(1);

      expect(realmManager.realm.query<RealmUtxoTag>('walletId == 1').length, 0);
      expect(realmManager.realm.query<RealmUtxoTag>('walletId == 2').length, 1);
    });
  });

  group('WalletRepository - 탭루트', () {
    final createdAtInVault = DateTime.utc(2026, 5, 20, 1, 2, 3);
    final scriptPathJson = jsonEncode([
      {
        'miniscript': _inheritanceMiniscript,
        'extendedPublicKeys': [_childTaprootXpub],
      },
    ]);

    RealmTaprootWallet createRealmTaprootWallet(int id, RealmWalletBase walletBase) {
      return RealmTaprootWallet(
        id,
        jsonEncode([_parentTaprootXpub]),
        scriptPathJson,
        walletBase: walletBase,
        createdAtInVault: createdAtInVault,
      );
    }

    test('addTaprootWallet: RealmWalletBase와 RealmTaprootWallet 모두 생성', () async {
      final watchOnlyWallet = WatchOnlyWallet.fromJson({
        'name': 'Taproot Wallet',
        'colorIndex': 0,
        'iconIndex': 0,
        'descriptor': _oneParentDescriptor,
        'walletImportSource': WalletImportSource.coconutVault.name,
        'createdAt': createdAtInVault.toIso8601String(),
        'keyPathSeedInfos': [_parentTaprootXpub],
        'scriptPathSeedInfos': [
          {
            'miniscript': _inheritanceMiniscript,
            'extendedPublicKeys': [_childTaprootXpub],
          },
        ],
      });

      final result = await walletRepository.addTaprootWallet(watchOnlyWallet);

      expect(realmManager.realm.all<RealmWalletBase>().length, 1);
      expect(realmManager.realm.all<RealmTaprootWallet>().length, 1);
      expect(result, isA<TaprootWalletItem>());
      expect(result.keyPathSeedInfos, [_parentTaprootXpub]);
      expect(result.scriptPathSeedInfos.length, 1);
      expect(result.scriptPathSeedInfos.first.miniscript, _legacyInheritanceMiniscript);
      expect(result.createdAtInVault, createdAtInVault);
    });

    test('getWalletItemList: 탭루트 지갑이 TaprootWalletListItem으로 반환', () async {
      final walletBase = RealmWalletBase(1, 0, 0, _oneParentDescriptor, 'Taproot Wallet', WalletType.taproot.name);
      realmManager.realm.write(() {
        realmManager.realm.add(walletBase);
        realmManager.realm.add(createRealmTaprootWallet(1, walletBase));
      });

      final list = await walletRepository.getWalletItemList();

      expect(list.length, 1);
      expect(list.first, isA<TaprootWalletItem>());
      final item = list.first as TaprootWalletItem;
      expect(item.keyPathSeedInfos, [_parentTaprootXpub]);
      expect(item.scriptPathSeedInfos.first.miniscript, _legacyInheritanceMiniscript);
      expect(item.createdAtInVault, createdAtInVault);
    });

    group('스크립트 수정 이전 상속 지갑', () {
      final fixture = legacyInheritanceFixtures.firstWhere(
        (fixture) => fixture.parentMnemonics.length == 1 && fixture.locktime == 1780012800,
      );
      late NetworkType previousNetwork;

      setUp(() {
        previousNetwork = NetworkType.currentNetworkType;
        NetworkType.setNetworkType(NetworkType.testnet);
      });

      tearDown(() => NetworkType.setNetworkType(previousNetwork));

      void addStoredLegacyWallet(int id, String descriptor, {String? cachedReceiveAddress}) {
        final walletBase = RealmWalletBase(id, 0, 0, descriptor, 'Legacy $id', WalletType.taproot.name);
        realmManager.realm.write(() {
          realmManager.realm.add(walletBase);
          realmManager.realm.add(
            RealmTaprootWallet(
              id,
              jsonEncode(<String>[]),
              jsonEncode([
                {'miniscript': fixture.storedMiniscript, 'extendedPublicKeys': <String>[]},
              ]),
              walletBase: walletBase,
            ),
          );
          if (cachedReceiveAddress != null) {
            realmManager.realm.add(
              RealmWalletAddress(id * 1000, id, cachedReceiveAddress, 0, false, "m/86'/1'/0'/0/0", true, 0, 0, 0),
            );
          }
        });
      }

      test('v1.0.0에 저장된 지갑을 coconut_lib 1.1.1 주소 그대로 불러온다', () async {
        addStoredLegacyWallet(1, fixture.storedDescriptor, cachedReceiveAddress: fixture.receive0);

        final list = await walletRepository.getWalletItemList();

        final item = list.single as TaprootWalletItem;
        expect(item.descriptor, contains('after_drop(1780012800)'));
        expect(item.defaultPolicy, isA<LegacyInheritancePolicy>());
        expect(item.walletBase.getAddress(0), fixture.receive0);
        expect(item.walletBase.getAddress(1), fixture.receive1);
        expect(item.walletBase.getAddress(0, isChange: true), fixture.change0);
        expect(realmManager.realm.find<RealmWalletBase>(1)!.descriptor, fixture.storedDescriptor);
      });

      test('캐시된 받기 주소 0번과 다르면 목록에서 제외하고 다른 지갑은 불러온다', () async {
        addStoredLegacyWallet(1, fixture.storedDescriptor, cachedReceiveAddress: fixture.receive0);
        addStoredLegacyWallet(
          2,
          fixture.storedDescriptor,
          cachedReceiveAddress: 'tb1pcnwfgvdym3sewa7cdccscmensvy45lfes4hla3j887ul0lxlzmzqk9n266',
        );

        final list = await walletRepository.getWalletItemList();

        expect(list.map((wallet) => wallet.id), [1]);
      });

      test('불러올 수 없는 지갑이 있어도 나머지 지갑은 불러온다', () async {
        addStoredLegacyWallet(1, fixture.storedDescriptor);
        addStoredLegacyWallet(2, 'tr(invalid)');

        final list = await walletRepository.getWalletItemList();

        expect(list.map((wallet) => wallet.id), [1]);
      });
    });

    test('deleteWallet: RealmTaprootWallet도 함께 삭제', () async {
      final walletBase = RealmWalletBase(1, 0, 0, _oneParentDescriptor, 'Taproot Wallet', WalletType.taproot.name);
      realmManager.realm.write(() {
        realmManager.realm.add(walletBase);
        realmManager.realm.add(createRealmTaprootWallet(1, walletBase));
      });

      await walletRepository.deleteWallet(1);

      expect(realmManager.realm.all<RealmWalletBase>().length, 0);
      expect(realmManager.realm.all<RealmTaprootWallet>().length, 0);
    });

    test('지갑 삭제 시 hot wallet metadata도 함께 삭제됨', () async {
      final walletBase = RealmWalletBase(1, 0, 0, _oneParentDescriptor, 'Taproot Wallet', WalletType.taproot.name);
      realmManager.realm.write(() {
        realmManager.realm.add(walletBase);
        realmManager.realm.add(createRealmTaprootWallet(1, walletBase));
        realmManager.realm.add(
          RealmHotWalletMetadata(
            1,
            'local_wallet_seed_regtest_1',
            '9B1441E4',
            "m/86'/1'/0'",
            0,
            true,
            false,
            DateTime.utc(2026, 7, 20),
            HotWalletLifecycleState.active.name,
          ),
        );
      });

      await walletRepository.deleteWallet(1);

      expect(realmManager.realm.all<RealmHotWalletMetadata>(), isEmpty);
    });
  });

  group('WalletRepository - 재동기화', () {
    void seedWalletData(int walletId, {int usedReceiveIndex = 5, int usedChangeIndex = 3}) {
      realmManager.realm.write(() {
        realmManager.realm.add(
          RealmWalletBase(
            walletId,
            0,
            0,
            'encrypted_descriptor_$walletId',
            'Test Wallet $walletId',
            WalletType.singleSignature.name,
            usedReceiveIndex: usedReceiveIndex,
            usedChangeIndex: usedChangeIndex,
            generatedReceiveIndex: usedReceiveIndex + 10,
            generatedChangeIndex: usedChangeIndex + 10,
          ),
        );
        realmManager.realm.add(
          RealmTransaction(
            walletId * 1000 + 1,
            'tx_hash_$walletId',
            walletId,
            DateTime.now(),
            100,
            'received',
            10000,
            500,
            140.5,
            DateTime.now(),
          ),
        );
        realmManager.realm.add(RealmWalletBalance(walletId, walletId, 10000, 10000, 0));
        realmManager.realm.add(
          RealmWalletAddress(
            walletId * 1000 + 1,
            walletId,
            'address_$walletId',
            0,
            false,
            "m/0/0",
            true,
            10000,
            0,
            10000,
          ),
        );
        realmManager.realm.add(
          UtxoMock.createMockUtxo(
            walletId: walletId,
            address: 'address_$walletId',
            transactionHash: 'utxo_tx_hash_$walletId',
          ),
        );
        realmManager.realm.add(
          RealmScriptStatus(
            '$walletId:script_pub_key_$walletId',
            'script_pub_key_$walletId',
            'status_$walletId',
            walletId,
            DateTime.now(),
          ),
        );
        realmManager.realm.add(
          RealmUtxoTag(
            'tag_id_$walletId',
            walletId,
            'tag_name_$walletId',
            0,
            DateTime.now(),
            utxoIdList: [getUtxoId('utxo_tx_hash_$walletId', 0)],
          ),
        );
        realmManager.realm.add(
          RealmTransactionMemo(
            getTransactionMemoId('tx_hash_$walletId', walletId),
            'tx_hash_$walletId',
            walletId,
            'memo_$walletId',
            DateTime.now(),
          ),
        );
      });
    }

    test('트랜잭션/잔액/주소/UTXO/스크립트상태 삭제, 지갑 row는 유지하고 인덱스만 리셋', () async {
      seedWalletData(1);

      await walletRepository.resetWalletForResync(1);

      expect(realmManager.realm.query<RealmTransaction>('walletId == 1').isEmpty, isTrue);
      expect(realmManager.realm.query<RealmWalletBalance>('walletId == 1').isEmpty, isTrue);
      expect(realmManager.realm.query<RealmWalletAddress>('walletId == 1').isEmpty, isTrue);
      expect(realmManager.realm.query<RealmUtxo>('walletId == 1').isEmpty, isTrue);
      expect(realmManager.realm.query<RealmScriptStatus>('walletId == 1').isEmpty, isTrue);

      final walletBase = realmManager.realm.find<RealmWalletBase>(1);
      expect(walletBase, isNotNull);
      expect(walletBase!.usedReceiveIndex, -1);
      expect(walletBase.usedChangeIndex, -1);
      expect(walletBase.generatedReceiveIndex, -1);
      expect(walletBase.generatedChangeIndex, -1);
    });

    test('UTXO 태그와 트랜잭션 메모는 건드리지 않음', () async {
      seedWalletData(1);

      await walletRepository.resetWalletForResync(1);

      expect(realmManager.realm.query<RealmUtxoTag>('walletId == 1').length, 1);
      expect(realmManager.realm.query<RealmTransactionMemo>('walletId == 1').length, 1);
    });

    test('full reset removes inflight notes from every wallet', () {
      final realm = realmManager.realm;
      realm.write(
        () => realm.addAll([RealmIntegerId('Inflight:1:tx:coin', 1), RealmIntegerId('Inflight:10:tx:coin', 2)]),
      );
      RealmManager.withRealm(realm).reset();
      expect(realm.all<RealmIntegerId>(), isEmpty);
    });

    for (final deleting in [false, true]) {
      test('wallet removal preserves other wallets and their ID counters, delete=$deleting', () async {
        seedWalletData(1);
        seedWalletData(10);
        final realm = realmManager.realm;
        realm.write(() {
          realm.add(RealmIntegerId('Reservation:1', 7));
          realm.add(RealmIntegerId('Reservation:10', 8));
          realm.add(RealmIntegerId('Broadcast:1:tx', 3));
          realm.add(RealmIntegerId('Broadcast:10:tx', 4));
          realm.add(RealmIntegerId('Unresolved:1:tx', 5));
          realm.add(RealmIntegerId('Unresolved:10:tx', 6));
          realm.add(RealmIntegerId('Attempt:1:coin:tx', 0));
          realm.add(RealmIntegerId('Attempt:10:coin:tx', 0));
          realm.add(RealmIntegerId('Inflight:1:tx:coin', 1));
          realm.add(RealmIntegerId('Inflight:10:tx:coin', 2));
          realm.add(RealmIntegerId('UnrelatedCounter', 9));
        });
        if (deleting) {
          await walletRepository.deleteWallet(1);
        } else {
          await walletRepository.resetWalletForResync(1);
        }
        expect(realm.find<RealmIntegerId>('Reservation:1'), isNull);
        expect(realm.find<RealmIntegerId>('Reservation:10')!.value, 8);
        expect(realm.find<RealmIntegerId>('Broadcast:1:tx'), isNull);
        expect(realm.find<RealmIntegerId>('Broadcast:10:tx')!.value, 4);
        expect(realm.find<RealmIntegerId>('Unresolved:1:tx')?.value, deleting ? isNull : 5);
        expect(realm.find<RealmIntegerId>('Unresolved:10:tx')!.value, 6);
        expect(realm.find<RealmIntegerId>('Attempt:1:coin:tx'), isNull);
        expect(realm.find<RealmIntegerId>('Attempt:10:coin:tx'), isNotNull);
        expect(realm.find<RealmIntegerId>('Inflight:1:tx:coin'), isNull);
        expect(realm.find<RealmIntegerId>('Inflight:10:tx:coin')?.value, 2);
        expect(realm.find<RealmIntegerId>('UnrelatedCounter')!.value, 9);
      });
    }

    test('다른 지갑의 데이터는 영향받지 않음', () async {
      seedWalletData(1);
      seedWalletData(2, usedReceiveIndex: 7, usedChangeIndex: 4);

      await walletRepository.resetWalletForResync(1);

      expect(realmManager.realm.query<RealmTransaction>('walletId == 2').length, 1);
      expect(realmManager.realm.query<RealmWalletBalance>('walletId == 2').length, 1);
      expect(realmManager.realm.query<RealmWalletAddress>('walletId == 2').length, 1);
      expect(realmManager.realm.query<RealmUtxo>('walletId == 2').length, 1);
      expect(realmManager.realm.query<RealmScriptStatus>('walletId == 2').length, 1);

      final wallet2Base = realmManager.realm.find<RealmWalletBase>(2);
      expect(wallet2Base!.usedReceiveIndex, 7);
      expect(wallet2Base.usedChangeIndex, 4);
    });
  });
}
