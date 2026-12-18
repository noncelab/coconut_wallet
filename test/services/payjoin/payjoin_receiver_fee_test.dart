import 'dart:convert';
import 'dart:typed_data';

import 'package:coconut_lib/coconut_lib.dart' show Psbt;
import 'package:coconut_wallet/services/payjoin/ohttp_relay_pool.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_receiver.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_sender.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_session_persister.dart';
import 'package:convert/convert.dart';
import 'package:flutter_test/flutter_test.dart';

import 'payjoin_monitor_fixture.dart';

const _receiverScript = '0014d363d538bea12647f61c634bdd7a791d676850e9';
const _senderChangeScript = '00141111111111111111111111111111111111111111';
const _senderInputScript = '00142222222222222222222222222222222222222222';
const _receiverCoinScript = '00143333333333333333333333333333333333333333';
const _senderInput = 55164;
const _payment = 10000;
const _receiverCoin = 512509;

String _originalPayload({required double senderFeeRate, required int change, int? contribution}) {
  contribution ??= payjoinSenderFeeContribution(senderFeeRate);
  final psbtOutput = {
    'redeem_script': null,
    'witness_script': null,
    'bip32_derivation': [],
    'tap_internal_key': null,
    'tap_tree': null,
    'tap_key_origins': [],
    'proprietary': [],
    'unknown': [],
  };
  return jsonEncode({
    'RetrievedOriginalPayload': {
      'original': {
        'psbt': {
          'unsigned_tx': {
            'version': 2,
            'lock_time': 0,
            'input': [
              {'previous_output': '${'44' * 32}:0', 'script_sig': '', 'sequence': 4294967293, 'witness': []},
            ],
            'output': [
              {'value': _payment, 'script_pubkey': _receiverScript},
              {'value': change, 'script_pubkey': _senderChangeScript},
            ],
          },
          'version': 0,
          'xpub': {},
          'proprietary': [],
          'unknown': [],
          'inputs': [
            {
              'non_witness_utxo': null,
              'witness_utxo': {'value': _senderInput, 'script_pubkey': _senderInputScript},
              'partial_sigs': {},
              'sighash_type': null,
              'redeem_script': null,
              'witness_script': null,
              'bip32_derivation': [],
              'final_script_sig': null,
              'final_script_witness': ['3044022${'1' * 65}022${'2' * 63}01', '02${'55' * 32}'],
              'ripemd160_preimages': {},
              'sha256_preimages': {},
              'hash160_preimages': {},
              'hash256_preimages': {},
              'tap_key_sig': null,
              'tap_script_sigs': [],
              'tap_scripts': [],
              'tap_key_origins': [],
              'tap_internal_key': null,
              'tap_merkle_root': null,
              'proprietary': [],
              'unknown': [],
            },
          ],
          'outputs': [psbtOutput, psbtOutput],
        },
        'params': {
          'v': 1,
          'output_substitution': 'Enabled',
          'additional_fee_contribution': [contribution, 1],
          'min_fee_rate': satPerVbToSatPerKwu(senderFeeRate),
        },
      },
      'reply_key': null,
    },
  });
}

void main() {
  for (final senderFeeRate in [0.85, 1.0, 2.5]) {
    test('at $senderFeeRate sat/vB the receiver gets the payment in full and the sender pays its coin', () async {
      const change = _senderInput - _payment - 300;
      final store =
          InMemoryPayjoinEventStore()
            ..events['r'] = [
              kMonitorSessionEvents.first,
              _originalPayload(senderFeeRate: senderFeeRate, change: change),
            ];
      final receiver = PayjoinReceiver(
        store: store,
        relays: OhttpRelayPool(['https://relay.example']),
        directoryUrls: ['https://example.com'],
        post: (url, body, contentType) => throw StateError('nothing is posted before the receiver signs'),
      );

      final progress = await receiver.step('r', _Receiver());

      expect(progress, isA<PayjoinReceiveNeedsSignature>());
      final outputs = Psbt.parse((progress as PayjoinReceiveNeedsSignature).psbtToSign).unsignedTransaction!.outputs;
      final byScript = {for (final o in outputs) o.scriptPubKey.serialize().substring(2): o.amount};
      expect(byScript[_receiverScript], _payment + _receiverCoin);
      expect(byScript[_senderChangeScript], change - payjoinSenderFeeContribution(senderFeeRate));
    });
  }

  test('the receiver refuses to pay its own input above 1 sat/vB', () async {
    const change = _senderInput - _payment - 300;
    final store =
        InMemoryPayjoinEventStore()
          ..events['r'] = [
            kMonitorSessionEvents.first,
            _originalPayload(senderFeeRate: 50, change: change, contribution: payjoinSenderFeeContribution(1)),
          ];
    final errors = <Object>[];
    final receiver = PayjoinReceiver(
      store: store,
      relays: OhttpRelayPool(['https://relay.example']),
      directoryUrls: ['https://example.com'],
      post: (url, body, contentType) => throw StateError('nothing is posted when the fee is refused'),
    )..onTransitionError = (_, error) => errors.add(error);

    await expectLater(receiver.step('r', _Receiver()), throwsStateError);

    expect(errors, isNotEmpty);
    expect(errors.first.toString(), contains('exceeds maximum allowed feerate: 12250 > 250'));
  });
}

class _Receiver implements PayjoinReceiverWallet {
  @override
  bool isOwnedOutpoint(String txid, int vout) => false;

  @override
  bool markInputSeen(String txid, int vout) => false;

  @override
  bool isOwnedScript(Uint8List scriptPubKey) => hex.encode(scriptPubKey) == _receiverScript;

  @override
  List<PayjoinCandidateInput> candidateInputs() => [
    PayjoinCandidateInput(
      txid: '66' * 32,
      vout: 1,
      amountSats: _receiverCoin,
      scriptPubKey: Uint8List.fromList(hex.decode(_receiverCoinScript)),
    ),
  ];

  @override
  Future<void> reserveInput(String txid, int vout) async {}

  @override
  String withOwnDerivations(String psbt) => psbt;

  @override
  Future<String?> signProposal(String psbt) async => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError('${invocation.memberName}');
}
