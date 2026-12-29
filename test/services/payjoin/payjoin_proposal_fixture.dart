import 'dart:convert';
import 'dart:typed_data';

import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_psbt.dart';
import 'package:convert/convert.dart';

/// The proposal a payjoin receiver posts for [original]: its coin added as a
/// second input and paid into its output, 150 sat of fee taken from the
/// sender's change, its input signed and final, the sender's input bare.
String receiverProposal(
  Transaction original,
  Uint8List signedOriginal, {
  required SingleSignatureVault receiver,
  required SingleSignatureWallet receiverWallet,
  required TransactionOutput senderSpends,
}) {
  const coin = 30000;
  final receiverAddress = receiver.getAddress(0);
  final proposal = Transaction.withInputsAndOutputs(
    [
      TransactionInput.forPayment(original.inputs.single.transactionHash, 0, sequence: original.inputs.single.sequence),
      TransactionInput.forPayment(List.filled(32, '22').join(), 3, sequence: original.inputs.single.sequence),
    ],
    [
      for (final output in original.outputs)
        TransactionOutput.forPayment(
          output.getAddress() == receiverAddress ? output.amount + coin : output.amount - 150,
          output.getAddress(),
        ),
    ],
    AddressType.p2wpkh,
  );
  final bare = _psbtWithSpentOutputs(proposal, [
    senderSpends,
    TransactionOutput.forPayment(coin, receiver.getAddress(5)),
  ]);
  final shown = addOwnDerivations(
    withCounterpartyInputsFinal(bare, signedOriginal),
    wallet: receiverWallet,
    derivationPathOf: (address) => address == receiver.getAddress(5) ? '${receiver.derivationPath}/0/5' : null,
  );
  final signed = finalizeDeviceSignedPsbt(
    receiver.addSignatureToPsbt(shown, allowFinalizedForeignInputs: true),
    shownPsbtBase64: shown,
  );
  final posted = Psbt.parse(withoutCounterpartyFinals(signed, signedOriginal));
  for (final output in posted.toKeyMap()['outputs'] as List<dynamic>) {
    (output as Map<String, dynamic>).removeWhere((key, _) => key.startsWith('02'));
  }
  return Psbt.parse(posted.serialize()).serialize();
}

String _psbtWithSpentOutputs(Transaction tx, List<TransactionOutput> spent) {
  final unsigned = StringBuffer(tx.version)..write(_varint(tx.inputs.length));
  for (final input in tx.inputs) {
    unsigned.write(input.serialize());
  }
  unsigned.write(_varint(tx.outputs.length));
  for (final output in tx.outputs) {
    unsigned.write(output.serialize());
  }
  unsigned.write(tx.lockTime);
  final psbt =
      StringBuffer('70736274ff0100')
        ..write(_varint(unsigned.length ~/ 2))
        ..write(unsigned)
        ..write('00');
  for (final output in spent) {
    final value = output.serialize();
    psbt.write('0101${_varint(value.length ~/ 2)}${value}00');
  }
  psbt.write('00' * tx.outputs.length);
  return base64Encode(hex.decode(psbt.toString()));
}

String _varint(int n) => n.toRadixString(16).padLeft(2, '0');
