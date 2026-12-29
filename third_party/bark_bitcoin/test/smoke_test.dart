import 'dart:io';

import 'package:bark_bitcoin/bark_bitcoin.dart';
import 'package:test/test.dart';

/// Points at a dead server, so nothing in this test touches the network.
final offlineConfig = Config(
  serverAddress: 'http://127.0.0.1:1',
  esploraAddress: 'http://127.0.0.1:1',
);

void main() {
  // Loads the native library and calls into it without a server: mnemonics,
  // creating a wallet database, and an error coming back across the FFI.
  test('works offline against the native library', () async {
    final mnemonic = generateMnemonic();
    expect(mnemonic.split(' '), hasLength(12));
    expect(validateMnemonic(mnemonic: mnemonic), isTrue);
    expect(validateMnemonic(mnemonic: 'not a mnemonic'), isFalse);

    final datadir = Directory.systemTemp.createTempSync('bark-smoke-').path;
    addTearDown(() => Directory(datadir).deleteSync(recursive: true));

    expect(walletExists(datadir: datadir), isFalse);
    await initWallet(
      network: Network.signet,
      mnemonicOrSeed: mnemonic,
      config: offlineConfig,
      datadir: datadir,
      allowUnreachableServer: true,
    );
    expect(walletExists(datadir: datadir), isTrue);

    await expectLater(
      Wallet.open(
        network: Network.signet,
        mnemonicOrSeed: generateMnemonic(),
        config: offlineConfig,
        args: WalletOpenArgs(datadir: datadir, runDaemon: false),
      ),
      throwsA(isA<ErrorException>()),
    );
  });
}
