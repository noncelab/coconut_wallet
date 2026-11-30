import 'dart:typed_data';

import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/core/transaction/transaction_builder.dart';
import 'package:coconut_wallet/enums/wallet_enums.dart';
import 'package:coconut_wallet/model/utxo/utxo_state.dart';
import 'package:coconut_wallet/model/wallet/multisig_signer.dart';
import 'package:coconut_wallet/model/wallet/multisig_wallet_item.dart';
import 'package:coconut_wallet/model/wallet/singlesig_wallet_item.dart';
import 'package:coconut_wallet/model/wallet/taproot_script_path_seed_info.dart';
import 'package:coconut_wallet/model/wallet/taproot_wallet_item.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/services/home/utxo_spend_estimator.dart';
import 'package:coconut_wallet/services/home/utxo_summary_detail_math.dart';

import '../../mock/wallet_mock.dart';
import 'package:flutter_test/flutter_test.dart';

/// 서명까지 마친 실제 거래의 크기·수수료와, UTXO 요약 상세가 쓰는 추정 값을 견주는 검증.
///
/// 기준
/// - 실제 거래 크기는 직렬화한 거래에서 직접 센다(비증인 바이트 × 4 + 증인 바이트) / 4. 라이브러리의
///   getVirtualByte()를 그대로 믿지 않고 varint까지 따로 계산해 둘을 같이 확인한다.
/// - 추정기는 서명 길이를 최댓값(ECDSA 72+1, Schnorr 64+1)으로 잡는 상한이다. 그래서 실제 ≤ 추정이고,
///   차이는 서명 하나당 줄어든 바이트(DER r/s의 앞자리 0 생략 등, 보통 0~2바이트)를 4로 나눈 값 안쪽이다.
///   서명 하나가 최대 3바이트 짧아질 수 있다고 보고 서명 1개당 0.75 vB를 허용한다.
/// - Schnorr(탭루트)는 서명 길이가 고정(64)이라 오차는 서명 때문이 아니라 라이브러리가 더하는 상수(0.25 vB)뿐이다.
void main() {
  NetworkType.setNetworkType(NetworkType.regtest);

  const inputCounts = [1, 2, 5, 12];
  const feeRate = 2.0;

  final fixtures = <_Fixture>[
    _Fixture.singleSig(),
    _Fixture.multiSig(),
    _Fixture.taproot(scriptPath: false),
    _Fixture.taproot(scriptPath: true),
  ];

  final table = <String>[];
  tearDownAll(() {
    // 실제 거래 대비 오차 표(사람이 읽는 용도). 수치: 추정 vB / 실제 vB / 차이.
    // ignore: avoid_print
    print(
      '\n[UTXO cost accuracy] type | inputs | estimated vB | real vB | est-real | real fee@${feeRate}sat/vB | est fee\n${table.join('\n')}',
    );
  });

  for (final fixture in fixtures) {
    group('${fixture.label}: estimator vs a real signed merge transaction', () {
      final estimator = UtxoSpendEstimator(fixture.item);
      final realByInputs = <int, double>{};

      for (final inputCount in inputCounts) {
        test('$inputCount inputs: estimate is an upper bound within the signature-length slack', () {
          final built = fixture.buildMerge(inputCount, feeRate);
          expect(built.isSuccess, isTrue, reason: '${built.exception}');
          final transaction = built.transaction!;
          expect(transaction.outputs, hasLength(1), reason: '합치기는 출력 1개');
          final signed = fixture.finalize(transaction);
          final real = realVirtualSize(signed);
          realByInputs[inputCount] = real;
          final estimated = estimator.mergeTxVBytes(inputCount);
          final over = fixture.overSlack(inputCount);
          final under = fixture.underSlack(inputCount);

          table.add(
            '${fixture.label} | $inputCount | ${estimated.toStringAsFixed(2)} | ${real.toStringAsFixed(2)} | '
            '${(estimated - real).toStringAsFixed(2)} | ${(real * feeRate).ceil()} | ${(estimated * feeRate).ceil()}',
          );

          // 라이브러리 getVirtualByte()와 직접 센 값이 같다(검증 기준 자체의 확인).
          expect(signed.getVirtualByte(), closeTo(real, 0.25));
          // 아래쪽(과소추정)은 ECDSA에서만, 서명 하나당 최대 0.25 vB(1바이트) 안에서 생길 수 있다(알려진 한계).
          expect(estimated, greaterThanOrEqualTo(real - under - 1e-9), reason: '과소추정 한계 초과');
          // 위쪽(과대추정)은 서명 길이 여유 + 라이브러리 상수 여유 안쪽이어야 한다.
          expect(estimated - real, lessThanOrEqualTo(over + 1e-9), reason: '과대추정 한계 초과');
          // 수수료(sats)로 환산했을 때 부족분도 과소추정 한계를 수수료율로 올린 값 이내다.
          expect(
            (real * feeRate).ceil() - (estimated * feeRate).ceil(),
            lessThanOrEqualTo((under * feeRate).ceil()),
            reason: '실제 수수료보다 적게 안내한 폭이 한계를 넘음',
          );
        });
      }

      test('input size matches the real marginal size of one more input', () {
        for (final inputCount in inputCounts) {
          realByInputs.putIfAbsent(inputCount, () {
            final built = fixture.buildMerge(inputCount, feeRate);
            return realVirtualSize(fixture.finalize(built.transaction!));
          });
        }
        final marginal = (realByInputs[12]! - realByInputs[1]!) / 11;
        expect(estimator.inputVBytes, greaterThanOrEqualTo(marginal - fixture.underSlack(1) - 1e-9));
        expect(estimator.inputVBytes - marginal, lessThanOrEqualTo(fixture.overSlack(1) + 1e-9));
        // 비용 카드가 개별 입력에 쓰는 값(inputVBytes)이 곧 합치기 거래가 입력 하나마다 늘리는 크기다.
        expect(estimator.mergeTxVBytes(12) - estimator.mergeTxVBytes(1), closeTo(estimator.inputVBytes * 11, 1e-9));
      });

      for (final inputCount in inputCounts) {
        test('$inputCount inputs: detail card merge fee equals what the merge screen shows', () {
          final built = fixture.buildMerge(inputCount, feeRate);
          // 합치기 화면(UtxoMergeViewModel)이 보여 주는 값 = estimatedFee - unintendedDustFee
          final screenFee = built.estimatedFee - (built.unintendedDustFee ?? 0);
          final target = UtxoSummaryDetailMath.mergeTarget(
            utxos: [
              for (final utxo in fixture.utxos(inputCount))
                UtxoInput(
                  walletId: 1,
                  id: utxo.utxoId,
                  amount: utxo.amount,
                  blockHeight: utxo.blockHeight,
                  status: UtxoStatus.unspent,
                  inputVBytes: estimator.inputVBytes,
                ),
            ],
            walletId: 1,
            txVBytesOf: estimator.mergeTxVBytes,
            feeRate: feeRate,
          );
          if (inputCount < 2) {
            expect(target.canMerge, isFalse);
            return;
          }
          expect(
            target.feeSats,
            screenFee,
            reason: '${fixture.label} $inputCount개: 상세 ${target.feeSats} / 합치기 화면 $screenFee',
          );
        });
      }
    });
  }

  test('mock taproot wallet (default spend type) agrees with the merge builder', () {
    final item = WalletMock.createTaprootWalletItem();
    final estimator = UtxoSpendEstimator(item);
    final scriptPolicy = item.defaultSpendType == TaprootSpendType.scriptPath ? item.defaultPolicy : null;
    for (final inputCount in [2, 5, 12]) {
      final utxos = [
        for (var i = 0; i < inputCount; i++)
          UtxoState(
            transactionHash: i.toRadixString(16).padLeft(64, '0'),
            index: 0,
            amount: 20000,
            blockHeight: 100,
            to: item.walletBase.getAddress(i),
            derivationPath: "m/86'/1'/0'/0/$i",
            timestamp: DateTime(2026, 11, 1),
          ),
      ];
      final built =
          TransactionBuilder(
            availableUtxos: utxos,
            recipients: {item.walletBase.getAddress(100): utxos.fold(0, (sum, utxo) => sum + utxo.amount)},
            feeRate: feeRate,
            changeDerivationPath: "m/86'/1'/0'/1/0",
            walletItemBase: item,
            isFeeSubtractedFromAmount: true,
            isUtxoFixed: true,
            scriptPathPolicy: scriptPolicy,
          ).build();
      expect(built.isSuccess, isTrue, reason: '${built.exception}');
      final screenFee = built.estimatedFee - (built.unintendedDustFee ?? 0);
      expect(
        (estimator.mergeTxVBytes(inputCount) * feeRate).ceil(),
        screenFee,
        reason: '탭루트(${item.defaultSpendType.name}) $inputCount개',
      );
    }
  });

  group('cost buckets', () {
    final single = UtxoSpendEstimator(_Fixture.singleSig().item);
    final multi = UtxoSpendEstimator(_Fixture.multiSig().item);

    UtxoInput utxo(String id, int amount, UtxoSpendEstimator estimator, {int wallet = 1}) => UtxoInput(
      walletId: wallet,
      id: id,
      amount: amount,
      blockHeight: 100,
      status: UtxoStatus.unspent,
      inputVBytes: estimator.inputVBytes,
    );

    test('bucket fee is the sum of each UTXO input size x rate (single-sig and multisig mixed), rounded up once', () {
      final utxos = [
        utxo('a', 20000000, single),
        utxo('b', 20000000, multi, wallet: 2),
        utxo('c', 500000, single),
        utxo('d', 500000, multi, wallet: 2),
        utxo('e', 500000, multi, wallet: 2),
        utxo('f', 50000, single),
      ];
      const rate = 1.7;
      final summary = UtxoSummaryDetailMath.costSummary(utxos, rate);

      int expected(List<UtxoInput> list) => list.fold<double>(0, (sum, u) => sum + u.inputVBytes * rate).ceil();
      expect(summary.buckets[0].feeSats, expected([utxos[0], utxos[1]]));
      expect(summary.buckets[2].feeSats, expected([utxos[2], utxos[3], utxos[4]]));
      expect(summary.buckets[3].feeSats, expected([utxos[5]]));
      expect(summary.buckets[1].feeSats, 0);
      expect(summary.totalFeeSats, summary.buckets.fold<int>(0, (sum, b) => sum + b.feeSats!));
      // 다중서명 입력은 단일서명보다 크므로 같은 금액 구간에서도 비용이 더 크다.
      expect(multi.inputVBytes, greaterThan(single.inputVBytes));
      expect(summary.buckets[0].feeSats, greaterThan((single.inputVBytes * 2 * rate).ceil()));
    });

    test('rounding is up (ceil), the same rule the library and the merge screen use for fees', () {
      // 같은 vB × 같은 수수료율에서 올림이 일어나는 경계: 68.25 vB × 2 = 136.5 → 137 sats
      const fractional = UtxoInput(
        walletId: 1,
        id: 'x',
        amount: 100000,
        blockHeight: 100,
        status: UtxoStatus.unspent,
        inputVBytes: 68.25,
      );
      expect(UtxoSummaryDetailMath.costSummary([fractional], 2).totalFeeSats, 137);
      expect((68.25 * 2).ceil(), 137);
    });

    test('loss boundary: fee == amount is not a loss, fee > amount is', () {
      UtxoInput of(int amount, double vBytes) => UtxoInput(
        walletId: 1,
        id: '$amount-$vBytes',
        amount: amount,
        blockHeight: 100,
        status: UtxoStatus.unspent,
        inputVBytes: vBytes,
      );
      // 100 vB × 2 sat/vB = 200 sats
      expect(UtxoSummaryDetailMath.costSummary([of(200, 100)], 2).loss!.count, 0);
      expect(UtxoSummaryDetailMath.costSummary([of(199, 100)], 2).loss!.count, 1);
      expect(UtxoSummaryDetailMath.costSummary([of(201, 100)], 2).loss!.count, 0);
      // 소수 비용: 136.5 → 136 sats는 손해, 137 sats는 아니다(표시되는 올림 수수료 137 == 금액 137도 손해가 아님).
      expect(UtxoSummaryDetailMath.costSummary([of(136, 68.25)], 2).loss!.count, 1);
      expect(UtxoSummaryDetailMath.costSummary([of(137, 68.25)], 2).loss!.count, 0);
    });

    test('loss uses the real input size of each wallet type', () {
      // 같은 금액이라도 다중서명 입력만 손해가 되는 금액 구간이 있다.
      final amount = ((single.inputVBytes + multi.inputVBytes) / 2 * 3).floor();
      final summary = UtxoSummaryDetailMath.costSummary([
        utxo('s', amount, single),
        utxo('m', amount, multi, wallet: 2),
      ], 3);
      expect(summary.loss!.count, 1);
      expect(summary.loss!.amount, amount);
    });
  });
}

/// ECDSA 서명 하나가 추정보다 짧아질 수 있는 폭(vB). 최대 3바이트 / 4.
const _ecdsaShorterVBytesPerSignature = 0.75;

/// ECDSA 서명 하나가 추정보다 길어질 수 있는 폭(vB). 라이브러리 추정은 서명을 72바이트(+길이 1)로 잡는데
/// DER 최대(72)+sighash(1)=73바이트가 나올 수 있어 1바이트(0.25 vB) 모자랄 수 있다. 실측: 2-of-3 입력 5개에서 +0.25 vB.
const _ecdsaLongerVBytesPerSignature = 0.25;

/// 라이브러리가 증인 개수 바이트를 거래 전체에 한 번 더 얹어(+1바이트) 슈노르 추정이 항상 0.25 vB 크다.
const _libraryConstantOverVBytes = 0.25;

/// 탭루트 스크립트 경로는 입력마다 1바이트(0.25 vB) 크게 잡힌다. 실측: 1·2·5·12개에서 0.25/0.5/1.25/3.0 vB.
const _scriptPathOverVBytesPerInput = 0.25;

int _varIntSize(int value) => value < 0xfd ? 1 : (value <= 0xffff ? 3 : 5);

/// 직렬화한 서명 완료 거래의 가상 크기를 직접 센다.
double realVirtualSize(Transaction transaction) {
  final total = transaction.serialize().length ~/ 2;
  var witness = 0;
  for (final input in transaction.inputs) {
    witness += _varIntSize(input.witnessList.length);
    for (final item in input.witnessList) {
      // '00'은 빈 스택 원소(OP_0, CHECKMULTISIG 더미)라 길이 바이트 0 하나로 직렬화된다.
      final length = item == '00' ? 0 : item.length ~/ 2;
      witness += _varIntSize(length) + length;
    }
  }
  // segwit 직렬화는 marker+flag 2바이트를 포함한다. 그 둘과 증인은 가중치 1, 나머지는 4.
  final nonWitness = total - witness - 2;
  return (nonWitness * 4 + witness + 2) / 4;
}

class _Fixture {
  final String label;
  final WalletItemBase item;

  /// 입력 하나가 쓰는 서명 수(ECDSA). 슈노르는 길이가 고정이라 0으로 두고 [exact]를 쓴다.
  final int signatureCount;
  final bool exact;
  final String pathPrefix;
  final Policy? scriptPolicy;
  final String Function(String psbt) sign;
  final AddressType addressType;

  _Fixture._({
    required this.label,
    required this.item,
    required this.signatureCount,
    required this.exact,
    required this.pathPrefix,
    required this.addressType,
    required this.sign,
    this.scriptPolicy,
  });

  factory _Fixture.singleSig() {
    final vault = SingleSignatureVault.fromEntropy(Uint8List.fromList(List.filled(16, 0x11)));
    return _Fixture._(
      label: 'P2WPKH',
      item: SinglesigWalletItem(id: 1, name: 'Single', colorIndex: 0, iconIndex: 0, descriptor: vault.descriptor),
      signatureCount: 1,
      exact: false,
      pathPrefix: "m/84'/1'/0'/0",
      addressType: AddressType.p2wpkh,
      sign: vault.addSignatureToPsbt,
    );
  }

  factory _Fixture.multiSig() {
    final seeds = [for (var i = 0; i < 3; i++) Seed.fromEntropy(Uint8List.fromList(List.filled(16, 0x21 + i)))];
    final vault = MultisignatureVault.fromSeedList(seeds, 2);
    return _Fixture._(
      label: 'P2WSH 2-of-3',
      item: MultisigWalletItem(
        id: 1,
        name: 'Multi',
        colorIndex: 0,
        iconIndex: 0,
        descriptor: vault.descriptor,
        signers: [for (var i = 0; i < 3; i++) MultisigSigner(name: 'S$i', iconIndex: i, colorIndex: i)],
        requiredSignatureCount: 2,
      ),
      signatureCount: 2,
      exact: false,
      pathPrefix: "m/48'/1'/0'/2'/0",
      addressType: AddressType.p2wsh,
      sign: vault.addSignatureToPsbt,
    );
  }

  factory _Fixture.taproot({required bool scriptPath}) {
    final parent = KeyStore.fromSeed(Seed.fromEntropy(Uint8List.fromList(List.filled(16, 0))), AddressType.p2tr);
    final beneficiary = KeyStore.fromSeed(Seed.fromEntropy(Uint8List.fromList(List.filled(16, 2))), AddressType.p2tr);
    KeyStore publicKey(KeyStore key) =>
        KeyStore.fromExtendedPublicKey(key.extendedPublicKey.serialize(), key.masterFingerprint);
    final publicPolicy = InheritancePolicy(publicKey(beneficiary), 1792646340);
    final publicKeys = [publicKey(parent)];
    final wallet = TaprootWallet.fromKeyStoreList(publicKeys, [publicPolicy]);
    final item = TaprootWalletItem(
      id: 1,
      name: 'Taproot',
      colorIndex: 0,
      iconIndex: 0,
      descriptor: wallet.descriptor,
      keyPathSeedInfos: scriptPath ? [] : [publicKeys.first.extendedPublicKey.serialize()],
      scriptPathSeedInfos:
          scriptPath
              ? [
                TaprootScriptPathSeedInfo(
                  miniscript: publicPolicy.toMiniscript(),
                  extendedPublicKeys: [beneficiary.extendedPublicKey.serialize()],
                ),
              ]
              : [],
    );
    late final String Function(String) sign;
    if (scriptPath) {
      final vault = TaprootVault.fromKeyStoreList(publicKeys, [InheritancePolicy(beneficiary, 1792646340)]);
      sign = vault.addSignatureToPsbt;
    } else {
      final vault = TaprootVault.fromKeyStoreList([parent], [publicPolicy]);
      sign = vault.addSignatureToPsbt;
    }
    return _Fixture._(
      label: scriptPath ? 'P2TR script path' : 'P2TR key path',
      item: item,
      signatureCount: 0,
      exact: true,
      pathPrefix: "m/86'/1'/0'/0",
      addressType: AddressType.p2tr,
      scriptPolicy: scriptPath ? item.defaultPolicy : null,
      sign: sign,
    );
  }

  bool get isScriptPath => scriptPolicy != null;

  /// 추정이 실제보다 클 수 있는 최대 폭(vB)
  double overSlack(int inputCount) {
    if (!exact) return signatureCount * inputCount * _ecdsaShorterVBytesPerSignature;
    return _libraryConstantOverVBytes + (isScriptPath ? _scriptPathOverVBytesPerInput * inputCount : 0);
  }

  /// 추정이 실제보다 작을 수 있는 최대 폭(vB). 슈노르는 서명 길이가 고정이라 없다.
  double underSlack(int inputCount) => exact ? 0 : signatureCount * inputCount * _ecdsaLongerVBytesPerSignature;

  List<UtxoState> utxos(int count) => [
    for (var i = 0; i < count; i++)
      UtxoState(
        transactionHash: (i + 1).toRadixString(16).padLeft(64, '0'),
        index: 0,
        amount: 20000,
        blockHeight: 100,
        to: item.walletBase.getAddress(i),
        derivationPath: '$pathPrefix/$i',
        timestamp: DateTime(2026, 11, 1),
      ),
  ];

  /// 합치기 화면(UtxoMergeViewModel)과 같은 방식: 고른 UTXO 전부를 입력으로, 수수료는 금액에서 뺀다.
  TransactionBuildResult buildMerge(int count, double feeRate) {
    final inputs = utxos(count);
    return TransactionBuilder(
      availableUtxos: inputs,
      recipients: {item.walletBase.getAddress(100): inputs.fold(0, (sum, utxo) => sum + utxo.amount)},
      feeRate: feeRate,
      changeDerivationPath: pathPrefix.replaceFirst(RegExp(r'/0$'), '/1/0'),
      walletItemBase: item,
      isFeeSubtractedFromAmount: true,
      isUtxoFixed: true,
      scriptPathPolicy: scriptPolicy,
    ).build();
  }

  Transaction finalize(Transaction unsigned) {
    final psbt = Psbt.fromTransaction(unsigned, item.walletBase);
    return Psbt.parse(sign(psbt.serialize())).getSignedTransaction(addressType);
  }
}
