import 'dart:convert';
import 'dart:typed_data';

import 'package:coconut_wallet/ccos/features/ark/ark_wallet_provider.dart';
import 'package:coconut_wallet/constants/shared_pref_keys.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'ark_test_fakes.dart';

Future<void> _loseSettings() async => (await SharedPreferences.getInstance()).remove(SharedPrefKeys.kArkWallet);

void main() {
  test('a wallet whose settings were lost opens again from its saved words', () async {
    final backend = FakeArkBackend();
    final secrets = FakeArkSecrets();
    final created = await fakeArkWalletProvider(backend: backend, secrets: secrets);
    await created.createNew();
    final fingerprint = created.info!.fingerprint;
    await _loseSettings();
    backend.opened.clear();

    final reopened = await fakeArkWalletProvider(backend: backend, secrets: secrets, keepPrefs: true);
    await reopened.openAfterAppEntrance();

    expect(reopened.state, ArkWalletState.open);
    expect(reopened.info!.fingerprint, fingerprint);
    expect(reopened.info!.backupVerified, isFalse);
    expect(backend.wallets, contains(fingerprint));
  });

  test('wallet data with no matching words is kept, not deleted', () async {
    final backend = FakeArkBackend();
    final secrets = FakeArkSecrets();
    final created = await fakeArkWalletProvider(backend: backend, secrets: secrets);
    await created.createNew();
    final fingerprint = created.info!.fingerprint;
    await _loseSettings();
    secrets.stored.updateAll((_, _) => Uint8List.fromList(utf8.encode('${'abandon ' * 11}about')));
    backend.opened.clear();

    final reopened = await fakeArkWalletProvider(backend: backend, secrets: secrets, keepPrefs: true);
    await reopened.openAfterAppEntrance();

    expect(reopened.state, ArkWalletState.none);
    expect(backend.wallets, contains(fingerprint));
    expect(secrets.stored, isNotEmpty);
  });

  test('leftover words with no wallet data are cleared', () async {
    final backend = FakeArkBackend();
    final secrets = FakeArkSecrets();
    final created = await fakeArkWalletProvider(backend: backend, secrets: secrets);
    await created.createNew();
    await _loseSettings();
    await backend.wipeAll();

    final reopened = await fakeArkWalletProvider(backend: backend, secrets: secrets, keepPrefs: true);
    await reopened.openAfterAppEntrance();

    expect(reopened.state, ArkWalletState.none);
    expect(secrets.stored, isEmpty);
  });
}
