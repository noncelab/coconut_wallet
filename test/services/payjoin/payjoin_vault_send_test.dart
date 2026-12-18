import 'dart:convert';
import 'dart:typed_data';

import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_psbt.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_sender.dart';
import 'package:coconut_wallet/utils/transaction_intent_validator.dart';
import 'package:convert/convert.dart';
import 'package:flutter_test/flutter_test.dart';

import 'payjoin_proposal_fixture.dart';

/// A sender whose wallet is watch-only and signs with Coconut Vault makes
/// two trips to the vault: the Original, then the receiver's proposal. Both
/// vault answers come back signed but not finalized.
void main() {
  const senderWords = 'abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about';
  const receiverWords = 'legal winner thank year wave sausage worth useful legal winner thank yellow';
  late SingleSignatureVault senderVault;
  late SingleSignatureWallet senderWallet;
  late SingleSignatureVault receiver;
  late SingleSignatureWallet receiverWallet;

  setUp(() {
    NetworkType.setNetworkType(NetworkType.regtest);
    senderVault = SingleSignatureVault.fromMnemonic(Uint8List.fromList(utf8.encode(senderWords)));
    senderWallet = SingleSignatureWallet.fromDescriptor(senderVault.descriptor);
    receiver = SingleSignatureVault.fromMnemonic(Uint8List.fromList(utf8.encode(receiverWords)));
    receiverWallet = SingleSignatureWallet.fromDescriptor(receiver.descriptor);
  });

  tearDown(() {
    senderVault.keyStore.wipeSeed();
    receiver.keyStore.wipeSeed();
    NetworkType.setNetworkType(NetworkType.testnet);
  });

  String? Function(String) pathsOf(SingleSignatureWallet wallet, String accountPath) => (address) {
    for (final isChange in [false, true]) {
      for (var i = 0; i < 10; i++) {
        if (wallet.getAddress(i, isChange: isChange) == address) return '$accountPath/${isChange ? 1 : 0}/$i';
      }
    }
    return null;
  };

  test('the Original and then the proposal, each signed by the vault and finalized by the wallet', () {
    final senderPaths = pathsOf(senderWallet, senderVault.derivationPath);
    final original = Transaction.forSinglePayment(
      [Utxo(List.filled(32, '11').join(), 0, 100000, '${senderVault.derivationPath}/0/0')],
      receiver.getAddress(0),
      '${senderVault.derivationPath}/1/0',
      40000,
      2,
      senderVault,
    );
    final unsigned = Psbt.fromTransaction(original, senderWallet).serialize();

    // Trip 1: the vault signs the Original as it signs any send.
    final firstAnswer = senderVault.addSignatureToPsbt(unsigned);
    expect(Psbt.parse(firstAnswer).inputs.single.isFinalized, isFalse);
    final originalPsbt = finalizeOriginalForPayjoin(firstAnswer);
    final originalInput = Psbt.parse(originalPsbt).inputs.single;
    expect(originalInput.isFinalized, isTrue, reason: 'the receiver must be able to broadcast it');
    expect(originalInput.bip32Derivation, hasLength(1), reason: 'payjoin restores these on the proposal');
    expect(finalizeOriginalForPayjoin(originalPsbt), originalPsbt);
    final signedOriginal = Psbt.parse(
      originalPsbt,
    ).getSignedTransaction(AddressType.p2wpkh, allowFinalizedInputs: true);
    expect(signedOriginal.transactionHash, original.transactionHash);

    // The receiver adds an input and signs it; payjoin hands the sender the
    // proposal with no key origins on inputs or outputs.
    final proposalPsbt = receiverProposal(
      original,
      Uint8List.fromList(hex.decode(signedOriginal.serialize())),
      receiver: receiver,
      receiverWallet: receiverWallet,
      senderSpends: TransactionOutput.forPayment(100000, senderVault.getAddress(0)),
    );
    final checked = PayjoinCheckedProposal.forTesting(proposalPsbt);

    // Trip 2: the proposal goes to the vault with our key origins restored.
    final forVault = addOwnDerivations(proposalPsbt, wallet: senderWallet, derivationPathOf: senderPaths);
    final shown = Psbt.parse(forVault);
    expect(shown.inputs.map((i) => i.isFinalized), [false, true]);
    expect(shown.matchesVault(senderVault, allowFinalizedForeignInputs: true), isTrue);
    final change = shown.unsignedTransaction!.outputs.firstWhere(
      (o) => o.getAddress() == senderVault.getAddress(0, isChange: true),
    );
    expect(shown.netAmount(senderVault), change.amount - 100000, reason: 'the vault shows what we spend');

    final secondAnswer = senderVault.addSignatureToPsbt(forVault, allowFinalizedForeignInputs: true);
    final signedProposal = finalizeDeviceSignedPsbt(secondAnswer, shownPsbtBase64: forVault);
    final payjoin = Psbt.parse(signedProposal).getSignedTransaction(AddressType.p2wpkh, allowFinalizedInputs: true);
    expect(payjoin.inputs, hasLength(2));
    expect(
      () => TransactionIntentValidator.ensurePayjoinProposalMatches(
        Psbt.parse(unsigned).unsignedTransaction,
        payjoin,
        checked,
        isOwnOutput: (o) => o.getAddress() == senderVault.getAddress(0, isChange: true),
      ),
      returnsNormally,
    );

    // The first answer is not accepted as the second.
    expect(
      () => finalizeDeviceSignedPsbt(firstAnswer, shownPsbtBase64: forVault),
      throwsA(isA<PayjoinSignedPsbtMismatch>()),
    );
  });

  ({Transaction original, String unsigned, String forDevice}) sendThroughProposal() {
    final original = Transaction.forSinglePayment(
      [Utxo(List.filled(32, '11').join(), 0, 100000, '${senderVault.derivationPath}/0/0')],
      receiver.getAddress(0),
      '${senderVault.derivationPath}/1/0',
      40000,
      2,
      senderVault,
    );
    final unsigned = Psbt.fromTransaction(original, senderWallet).serialize();
    final signedOriginal = Psbt.parse(
      finalizeOriginalForPayjoin(senderVault.addSignatureToPsbt(unsigned)),
    ).getSignedTransaction(AddressType.p2wpkh, allowFinalizedInputs: true);
    final proposalPsbt = receiverProposal(
      original,
      Uint8List.fromList(hex.decode(signedOriginal.serialize())),
      receiver: receiver,
      receiverWallet: receiverWallet,
      senderSpends: TransactionOutput.forPayment(100000, senderVault.getAddress(0)),
    );
    final forDevice = addOwnDerivations(
      proposalPsbt,
      wallet: senderWallet,
      derivationPathOf: pathsOf(senderWallet, senderVault.derivationPath),
    );
    return (original: original, unsigned: unsigned, forDevice: forDevice);
  }

  test('an answer trimmed to its signatures and final scripts, as SeedSigner sends it, is finalized', () {
    final trip = sendThroughProposal();
    final answer = Psbt.parse(senderVault.addSignatureToPsbt(trip.forDevice, allowFinalizedForeignInputs: true));
    final keyMap = answer.toKeyMap();
    for (final input in keyMap['inputs'] as List<dynamic>) {
      (input as Map<String, dynamic>).removeWhere((key, _) => !key.startsWith('02') && key != '08');
    }
    for (final output in keyMap['outputs'] as List<dynamic>) {
      (output as Map<String, dynamic>).clear();
    }
    final trimmed = Psbt.parse(answer.serialize()).serialize();
    expect(Psbt.parse(trimmed).inputs.every((input) => input.witnessUtxo == null), isTrue);

    final signed = finalizeDeviceSignedPsbt(trimmed, shownPsbtBase64: trip.forDevice);
    final payjoin = Psbt.parse(signed).getSignedTransaction(AddressType.p2wpkh, allowFinalizedInputs: true);
    expect(payjoin.inputs, hasLength(2));
  });

  test('an Original trimmed to its signatures, as SeedSigner sends it, is finalized from the PSBT it was shown', () {
    final trip = sendThroughProposal();
    final answer = Psbt.parse(senderVault.addSignatureToPsbt(trip.unsigned));
    final keyMap = answer.toKeyMap();
    for (final input in keyMap['inputs'] as List<dynamic>) {
      (input as Map<String, dynamic>).removeWhere((key, _) => !key.startsWith('02'));
    }
    for (final output in keyMap['outputs'] as List<dynamic>) {
      (output as Map<String, dynamic>).clear();
    }
    final trimmed = Psbt.parse(answer.serialize()).serialize();
    expect(() => finalizeOriginalForPayjoin(trimmed), throwsA(isA<PsbtException>()));

    final originalPsbt = finalizeOriginalForPayjoin(trimmed, unsignedPsbtBase64: trip.unsigned);
    final input = Psbt.parse(originalPsbt).inputs.single;
    expect(input.isFinalized, isTrue);
    expect(input.witnessUtxo, isNotNull);
    expect(input.bip32Derivation, hasLength(1), reason: 'payjoin restores these on the proposal');
    expect(
      Psbt.parse(originalPsbt).getSignedTransaction(AddressType.p2wpkh, allowFinalizedInputs: true).transactionHash,
      trip.original.transactionHash,
    );
  });

  test('an Original signed into a transaction, as Coldcard returns it, becomes the PSBT payjoin posts', () {
    final trip = sendThroughProposal();
    final signedTx = Psbt.parse(senderVault.addSignatureToPsbt(trip.unsigned)).getSignedTransaction(AddressType.p2wpkh);

    final originalPsbt = originalPsbtFromSignedTransaction(signedTx.serialize(), unsignedPsbtBase64: trip.unsigned);
    final input = Psbt.parse(originalPsbt).inputs.single;
    expect(input.isFinalized, isTrue);
    expect(input.finalScriptSig, isNull, reason: 'a native segwit input spends with an empty scriptSig');
    expect((Psbt.parse(originalPsbt).toKeyMap()['inputs'] as List).single, isNot(contains('07')));
    expect(input.bip32Derivation, hasLength(1), reason: 'payjoin restores these on the proposal');
    expect(finalizeOriginalForPayjoin(originalPsbt), originalPsbt);
    expect(
      Psbt.parse(originalPsbt).getSignedTransaction(AddressType.p2wpkh, allowFinalizedInputs: true).serialize(),
      signedTx.serialize(),
    );

    final otherTx = Transaction.forSinglePayment(
      [Utxo(List.filled(32, '22').join(), 0, 100000, '${senderVault.derivationPath}/0/0')],
      receiver.getAddress(0),
      '${senderVault.derivationPath}/1/0',
      40000,
      2,
      senderVault,
    );
    expect(
      () => originalPsbtFromSignedTransaction(otherTx.serialize(), unsignedPsbtBase64: trip.unsigned),
      throwsA(isA<PayjoinSignedPsbtMismatch>()),
    );
  });
}
