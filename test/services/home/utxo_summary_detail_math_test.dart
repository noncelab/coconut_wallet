import 'package:coconut_wallet/enums/wallet_enums.dart' show WalletImportSource;
import 'package:coconut_wallet/model/utxo/utxo_state.dart' show UtxoStatus;
import 'package:coconut_wallet/services/home/utxo_summary_detail_math.dart';
import 'package:flutter_test/flutter_test.dart';

UtxoInput _utxo(
  String id,
  int amount, {
  int wallet = 1,
  int height = 100,
  UtxoStatus status = UtxoStatus.unspent,
  List<String> tags = const [],
  double vBytes = 100,
}) => UtxoInput(
  walletId: wallet,
  id: id,
  amount: amount,
  blockHeight: height,
  status: status,
  tags: tags,
  inputVBytes: vBytes,
);

/// 블록 1개 = 10분이므로 하루는 144블록이다.
int _blocksOfDays(num days) => (days * 144).round();

void main() {
  group('feeRateOf', () {
    test('maps low/normal/high to hour/halfHour/fastest like the send screen', () {
      // feeInfos 순서: fastest, halfHour, hour
      const recommended = <double?>[30, 20, 10];
      expect(UtxoSummaryDetailMath.feeRateOf(UtxoFeeLevel.high, recommended), 30);
      expect(UtxoSummaryDetailMath.feeRateOf(UtxoFeeLevel.normal, recommended), 20);
      expect(UtxoSummaryDetailMath.feeRateOf(UtxoFeeLevel.low, recommended), 10);
    });

    test('is null when the recommendation is missing or not positive', () {
      expect(UtxoSummaryDetailMath.feeRateOf(UtxoFeeLevel.normal, const [null, null, null]), isNull);
      expect(UtxoSummaryDetailMath.feeRateOf(UtxoFeeLevel.normal, const [3, 0, 1]), isNull);
      expect(UtxoSummaryDetailMath.feeRateOf(UtxoFeeLevel.low, const []), isNull);
    });
  });

  group('costSummary', () {
    // 구간: ≥0.1(10,000,000) / ≥0.01(1,000,000) / ≥0.001(100,000) / <0.001
    final utxos = [
      _utxo('a', 20000000, vBytes: 105),
      _utxo('b', 1500000, vBytes: 105),
      _utxo('c', 1000000, vBytes: 105),
      _utxo('d', 200000, vBytes: 105),
      _utxo('e', 50000, vBytes: 105),
      _utxo('f', 100, vBytes: 105),
    ];

    test('sums input cost per bucket as vBytes x fee rate and divides by the bucket amount', () {
      final summary = UtxoSummaryDetailMath.costSummary(utxos, 2);
      expect(summary.buckets.map((b) => b.count), [1, 2, 1, 2]);
      expect(summary.buckets.map((b) => b.feeSats), [210, 420, 210, 420]);
      expect(summary.totalFeeSats, 1260);
      expect(summary.buckets[0].ratioPercent, closeTo(210 * 100 / 20000000, 1e-9));
      expect(summary.buckets[3].ratioPercent, closeTo(420 * 100 / 50100, 1e-9));
    });

    test('changing the fee level changes every cost and the loss judgement', () {
      const recommended = <double?>[30, 20, 10];
      final low = UtxoSummaryDetailMath.costSummary(
        utxos,
        UtxoSummaryDetailMath.feeRateOf(UtxoFeeLevel.low, recommended),
      );
      final high = UtxoSummaryDetailMath.costSummary(
        utxos,
        UtxoSummaryDetailMath.feeRateOf(UtxoFeeLevel.high, recommended),
      );
      expect(low.totalFeeSats, 105 * 10 * 6);
      expect(high.totalFeeSats, 105 * 30 * 6);
      expect(low.loss!.count, 1); // 100 sats만 1,050 sats로 쓰는 비용이 더 크다
      expect(high.loss!.count, 1);
    });

    test('loss counts only inputs that cost more than their amount (equal is not a loss)', () {
      final summary = UtxoSummaryDetailMath.costSummary([
        _utxo('x', 300, vBytes: 100), // 2 sat/vB → 200 < 300
        _utxo('y', 200, vBytes: 100), // 200 == 200 → 손해 아님
        _utxo('z', 199, vBytes: 100), // 200 > 199 → 손해
        _utxo('w', 50, vBytes: 100), // 200 > 50 → 손해
      ], 2);
      expect(summary.loss!.count, 2);
      expect(summary.loss!.amount, 249);
    });

    test('excludes incoming, locked and outgoing from cost, ratio and loss and reports them', () {
      final summary = UtxoSummaryDetailMath.costSummary([
        _utxo('a', 500000),
        _utxo('b', 100, status: UtxoStatus.incoming, height: 0),
        _utxo('c', 200, status: UtxoStatus.locked),
        _utxo('d', 400, status: UtxoStatus.locked),
        _utxo('e', 300, status: UtxoStatus.outgoing),
      ], 2);
      expect(summary.totalCount, 5);
      expect(summary.spendableCount, 1);
      expect(summary.spendableAmount, 500000);
      expect(summary.excluded.incomingCount, 1);
      expect(summary.excluded.lockedCount, 2);
      expect(summary.excluded.lockedAmount, 600);
      expect(summary.excluded.outgoingCount, 1);
      expect(summary.excluded.count, 4);
      expect(summary.excluded.amount, 1000);
      // 손해 판정과 구간 비용에도 제외 대상은 들어가지 않는다(100 sats 이하 UTXO가 있어도 손해 0).
      expect(summary.loss!.count, 0);
      expect(summary.totalFeeSats, 200);
    });

    test('without a fee rate cost and loss are unavailable, not zero', () {
      final summary = UtxoSummaryDetailMath.costSummary(utxos, null);
      expect(summary.isAvailable, isFalse);
      expect(summary.totalFeeSats, isNull);
      expect(summary.loss, isNull);
      expect(summary.buckets.every((b) => b.feeSats == null && b.ratioPercent == null), isTrue);
      // 개수와 금액은 그대로 보여 줄 수 있다.
      expect(summary.spendableCount, 6);
      expect(summary.buckets.map((b) => b.count), [1, 2, 1, 2]);
    });

    test('empty list gives zero rows without dividing by zero', () {
      final summary = UtxoSummaryDetailMath.costSummary(const [], 2);
      expect(summary.totalFeeSats, 0);
      expect(summary.loss!.count, 0);
      expect(summary.buckets.every((b) => b.ratioPercent == null), isTrue);
    });
  });

  group('holdingSummary', () {
    const current = 1000000;

    UtxoInput at(String id, num days, {UtxoStatus status = UtxoStatus.unspent, int amount = 1000}) =>
        _utxo(id, amount, height: current - _blocksOfDays(days), status: status);

    test('uses [0,30) [30,180) [180,365) >=365 day boundaries from the block height', () {
      UtxoHoldingPeriod period(num days) => UtxoSummaryDetailMath.holdingOf(at('u', days), current);
      expect(period(0), UtxoHoldingPeriod.underMonth);
      expect(period(29.9), UtxoHoldingPeriod.underMonth);
      expect(period(30), UtxoHoldingPeriod.oneToSixMonths);
      expect(period(179.9), UtxoHoldingPeriod.oneToSixMonths);
      expect(period(180), UtxoHoldingPeriod.sixMonthsToYear);
      expect(period(364.9), UtxoHoldingPeriod.sixMonthsToYear);
      expect(period(365), UtxoHoldingPeriod.overYear);
      expect(period(2000), UtxoHoldingPeriod.overYear);
    });

    test('incoming, block height 0 and unknown current height are unconfirmed', () {
      expect(
        UtxoSummaryDetailMath.holdingOf(_utxo('a', 1, status: UtxoStatus.incoming, height: 500), current),
        UtxoHoldingPeriod.unknown,
      );
      expect(UtxoSummaryDetailMath.holdingOf(_utxo('b', 1, height: 0), current), UtxoHoldingPeriod.unknown);
      expect(UtxoSummaryDetailMath.holdingOf(_utxo('c', 1, height: 500), 0), UtxoHoldingPeriod.unknown);
    });

    test('a height ahead of the node counts as 0 days, not negative', () {
      expect(
        UtxoSummaryDetailMath.holdingOf(_utxo('a', 1, height: current + 5), current),
        UtxoHoldingPeriod.underMonth,
      );
    });

    test('counts buckets, the over-a-year share among confirmed and keeps locked/outgoing in', () {
      final summary = UtxoSummaryDetailMath.holdingSummary([
        at('a', 5, amount: 10),
        at('b', 100, amount: 20),
        at('c', 100, amount: 30),
        at('d', 400, amount: 40),
        at('e', 400, status: UtxoStatus.locked, amount: 50),
        at('f', 10, status: UtxoStatus.outgoing, amount: 60),
        _utxo('g', 70, status: UtxoStatus.incoming, height: 0),
      ], current);
      expect(summary.bucketOf(UtxoHoldingPeriod.underMonth).count, 2);
      expect(summary.bucketOf(UtxoHoldingPeriod.oneToSixMonths).count, 2);
      expect(summary.bucketOf(UtxoHoldingPeriod.overYear).count, 2);
      expect(summary.bucketOf(UtxoHoldingPeriod.overYear).amount, 90);
      expect(summary.bucketOf(UtxoHoldingPeriod.unknown).count, 1);
      expect(summary.bucketOf(UtxoHoldingPeriod.unknown).amount, 70);
      expect(summary.unknownIncomingCount, 1);
      expect(summary.confirmedCount, 6);
      expect(summary.overYearPercent, closeTo(2 * 100 / 6, 1e-9));
    });

    test('share is null when nothing is confirmed', () {
      final summary = UtxoSummaryDetailMath.holdingSummary([
        _utxo('g', 70, status: UtxoStatus.incoming, height: 0),
      ], current);
      expect(summary.confirmedCount, 0);
      expect(summary.overYearPercent, isNull);
    });
  });

  group('tagRows', () {
    test('top 5 by count, ties by amount then name, with others (deduplicated) and untagged', () {
      final utxos = [
        _utxo('1', 100, tags: ['a', 'b']),
        _utxo('2', 100, tags: ['a']),
        _utxo('3', 100, tags: ['a', 'c']),
        _utxo('4', 50, tags: ['b']),
        _utxo('5', 70, tags: ['c']),
        _utxo('6', 10, tags: ['d']),
        _utxo('7', 10, tags: ['e']),
        _utxo('8', 10, tags: ['f']),
        _utxo('9', 20, tags: ['g']),
        _utxo('10', 30, tags: ['f', 'g']),
        _utxo('11', 5),
        _utxo('12', 6),
      ];
      final rows = UtxoSummaryDetailMath.tagRows(utxos);
      // a=3(300) b=2(150) c=2(170) f=2(40) g=2(50) d=1 e=1
      expect(rows.where((r) => r.kind == UtxoTagRowKind.tag).map((r) => r.name), ['a', 'c', 'b', 'g', 'f']);
      expect(rows[0].count, 3);
      expect(rows[0].amount, 300);
      final others = rows.firstWhere((r) => r.kind == UtxoTagRowKind.others);
      expect(others.count, 2); // d, e
      expect(others.amount, 20);
      final untagged = rows.last;
      expect(untagged.kind, UtxoTagRowKind.untagged);
      expect(untagged.count, 2);
      expect(untagged.amount, 11);
    });

    test('a UTXO with several tags is counted in each, so the rows can add up to more than the total', () {
      final rows = UtxoSummaryDetailMath.tagRows([
        _utxo('1', 100, tags: ['a', 'b']),
      ]);
      final tagged = rows.where((r) => r.kind == UtxoTagRowKind.tag).toList();
      expect(tagged.map((r) => r.count), [1, 1]);
    });

    test('others merge the remaining tags without double counting a UTXO in two of them', () {
      final utxos = [
        for (var i = 0; i < 5; i++) ...[
          _utxo('t$i', 10, tags: ['top$i']),
          _utxo('u$i', 10, tags: ['top$i']),
        ],
        _utxo('x', 7, tags: ['r1', 'r2']),
      ];
      final rows = UtxoSummaryDetailMath.tagRows(utxos);
      final others = rows.firstWhere((r) => r.kind == UtxoTagRowKind.others);
      expect(others.count, 1);
      expect(others.amount, 7);
    });

    test('no tags at all gives only the untagged row, no tags and no UTXOs gives an empty untagged row', () {
      final rows = UtxoSummaryDetailMath.tagRows([_utxo('1', 10), _utxo('2', 20)]);
      expect(rows.length, 1);
      expect(rows.single.kind, UtxoTagRowKind.untagged);
      expect(rows.single.count, 2);
      final empty = UtxoSummaryDetailMath.tagRows(const []);
      expect(empty.single.count, 0);
    });

    test('same tag name in two wallets is one tag and ids do not collide across wallets', () {
      final rows = UtxoSummaryDetailMath.tagRows([
        _utxo('same', 10, wallet: 1, tags: ['k']),
        _utxo('same', 20, wallet: 2, tags: ['k']),
      ]);
      expect(rows.first.name, 'k');
      expect(rows.first.count, 2);
      expect(rows.first.amount, 30);
    });
  });

  group('merge target', () {
    double txVBytes(int n) => 10 + 100.0 * n;

    test('picks only spendable UTXOs below 0.001 BTC of that wallet (equal to 100,000 sats is not small)', () {
      final utxos = [
        _utxo('a', 99999),
        _utxo('b', 100000),
        _utxo('c', 500),
        _utxo('d', 600, status: UtxoStatus.incoming, height: 0),
        _utxo('e', 700, status: UtxoStatus.locked),
        _utxo('f', 800, status: UtxoStatus.outgoing),
        _utxo('g', 900, wallet: 2),
      ];
      final target = UtxoSummaryDetailMath.mergeTarget(utxos: utxos, walletId: 1, txVBytesOf: txVBytes, feeRate: 2);
      expect(target.ids, ['a', 'c']);
      expect(target.amount, 99999 + 500);
      expect(target.canMerge, isTrue);
      expect(target.txVBytes, 210);
      expect(target.feeSats, 420);
    });

    test('each wallet gets its own target and never mixes UTXOs of other wallets', () {
      final utxos = [
        _utxo('a', 10, wallet: 1),
        _utxo('b', 10, wallet: 1),
        _utxo('c', 10, wallet: 2),
        _utxo('d', 10, wallet: 2),
      ];
      final first = UtxoSummaryDetailMath.mergeTarget(utxos: utxos, walletId: 1, txVBytesOf: txVBytes, feeRate: 1);
      final second = UtxoSummaryDetailMath.mergeTarget(utxos: utxos, walletId: 2, txVBytesOf: txVBytes, feeRate: 1);
      expect(first.ids, ['a', 'b']);
      expect(second.ids, ['c', 'd']);
    });

    test('a single small UTXO cannot be merged and gets no estimate', () {
      final target = UtxoSummaryDetailMath.mergeTarget(
        utxos: [_utxo('a', 10), _utxo('b', 100000)],
        walletId: 1,
        txVBytesOf: (_) => fail('estimator must not run for fewer than 2 inputs'),
        feeRate: 2,
      );
      expect(target.count, 1);
      expect(target.canMerge, isFalse);
      expect(target.feeSats, isNull);
    });

    test('no wallet small UTXOs gives an empty target', () {
      final target = UtxoSummaryDetailMath.mergeTarget(utxos: const [], walletId: 1, txVBytesOf: txVBytes, feeRate: 2);
      expect(target.ids, isEmpty);
      expect(target.canMerge, isFalse);
    });

    test('cost is unavailable without a fee rate but the target is kept', () {
      final target = UtxoSummaryDetailMath.mergeTarget(
        utxos: [_utxo('a', 10), _utxo('b', 10)],
        walletId: 1,
        txVBytesOf: txVBytes,
        feeRate: null,
      );
      expect(target.canMerge, isTrue);
      expect(target.feeSats, isNull);
      expect(target.txVBytes, 210);
    });

    test('merge cost rounds up and follows the fee level', () {
      final utxos = [_utxo('a', 10), _utxo('b', 10)];
      final normal = UtxoSummaryDetailMath.mergeTarget(utxos: utxos, walletId: 1, txVBytesOf: txVBytes, feeRate: 1.5);
      final high = UtxoSummaryDetailMath.mergeTarget(utxos: utxos, walletId: 1, txVBytesOf: txVBytes, feeRate: 3);
      expect(normal.feeSats, 315);
      expect(high.feeSats, 630);
    });
  });

  group('scope and buckets', () {
    test('walletsInScope drops deleted wallets and keeps the existing order', () {
      expect(UtxoSummaryDetailMath.walletsInScope([3, 1, 2], [2, 9, 3]), [3, 2]);
      expect(UtxoSummaryDetailMath.walletsInScope([3, 1, 2], null), [3, 1, 2]);
      expect(UtxoSummaryDetailMath.walletsInScope(const [], [1]), isEmpty);
    });

    test('summary buckets use the same boundaries as the insights card and include every status', () {
      final buckets = UtxoSummaryDetailMath.summaryBuckets([
        _utxo('a', 10000000),
        _utxo('b', 9999999),
        _utxo('c', 100000, status: UtxoStatus.incoming, height: 0),
        _utxo('d', 99999, status: UtxoStatus.locked),
      ]);
      expect(buckets.counts, [1, 1, 1, 1]);
      expect(buckets.amounts, [10000000, 9999999, 100000, 99999]);
    });
  });

  group('signerOf', () {
    test('maps key ownership and import source to the signing flow', () {
      UtxoMergeSigner of(bool hot, WalletImportSource source, {bool unavailable = false}) =>
          UtxoSummaryDetailMath.signerOf(hasLocalKey: hot, importSource: source, knownUnavailable: unavailable);
      expect(of(true, WalletImportSource.descriptor), UtxoMergeSigner.app);
      expect(of(false, WalletImportSource.coconutVault), UtxoMergeSigner.vault);
      expect(of(false, WalletImportSource.trezor), UtxoMergeSigner.device);
      expect(of(false, WalletImportSource.bitbox02), UtxoMergeSigner.device);
      expect(of(false, WalletImportSource.keystone), UtxoMergeSigner.external);
      expect(of(false, WalletImportSource.extendedPublicKey), UtxoMergeSigner.external);
    });

    test('watch-only alone never blocks; only a confirmed missing signer does', () {
      expect(
        UtxoSummaryDetailMath.signerOf(hasLocalKey: false, importSource: WalletImportSource.descriptor),
        isNot(UtxoMergeSigner.unavailable),
      );
      expect(
        UtxoSummaryDetailMath.signerOf(
          hasLocalKey: false,
          importSource: WalletImportSource.coconutVault,
          knownUnavailable: true,
        ),
        UtxoMergeSigner.unavailable,
      );
    });
  });
}
