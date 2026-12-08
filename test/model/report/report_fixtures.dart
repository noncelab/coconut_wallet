import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/enums/network_enums.dart';
import 'package:coconut_wallet/model/report/transaction_report.dart';
import 'package:coconut_wallet/model/wallet/transaction_address.dart';
import 'package:coconut_wallet/model/wallet/transaction_record.dart';

/// 리포트 시험 공용 자료. "오늘"은 2026-12-07 정오(현지)
final reportNow = DateTime(2026, 12, 7, 12);

const mineA = 'bc1qmine-a';
const mineB = 'bc1qmine-b';
const outside = 'bc1qoutside';

TransactionRecord reportTx(
  String txid,
  DateTime time,
  TransactionType type,
  int amount, {
  int fee = 0,
  int blockHeight = 800000,
  String? memo,
  List<TransactionAddress>? outputs,
  bool verified = true,
  double vSize = 141,
}) => TransactionRecord(
  txid,
  time,
  blockHeight,
  type,
  memo,
  amount,
  fee,
  [],
  outputs ?? [],
  vSize,
  time,
  hasVerifiedBlockTime: verified && blockHeight > 0,
);

/// 1 BTC = 1억(통화 단위)이라 당시 가치가 sats 수와 같다
double? flatClose(FiatCode fiat, int utcDay) => 100000000;

/// 지갑 A(일상용): 받기 2 + 승인 대기 받기 1, 보내기 1, 지갑 안 이동 1, 금고로 보내기 1
/// 지갑 B(금고): 2025년 받기 1, A에서 받기 1
/// [distinctBlocks]면 거래마다 블록이 다르다(기본은 모두 800000)
List<ReportWalletInput> reportWallets({bool distinctBlocks = false}) {
  int block(int n) => distinctBlocks ? 800000 + n : 800000;
  return [
    ReportWalletInput(
      id: 1,
      name: '일상용',
      kind: '핫월렛',
      tagsByTxid: const {
        'a1': ['모으기'],
      },
      utxos: [
        ReportUtxo(amount: 50000, time: reportNow.subtract(const Duration(days: 3)), tags: const ['모으기']),
        ReportUtxo(amount: 500000, time: reportNow.subtract(const Duration(days: 100))),
        ReportUtxo(amount: 5000000, time: reportNow.subtract(const Duration(days: 200)), tags: const ['모으기', '생활비']),
        ReportUtxo(amount: 50000000, time: reportNow.subtract(const Duration(days: 400))),
      ],
      transactions: [
        reportTx(
          'a1',
          DateTime(2026, 1, 10, 9),
          TransactionType.received,
          1000000,
          fee: 300,
          memo: '거래소에서 출금',
          outputs: [TransactionAddress(mineA, 1000000), TransactionAddress(outside, 5)],
          blockHeight: block(1),
        ),
        reportTx(
          'a2',
          DateTime(2026, 2, 5, 9),
          TransactionType.sent,
          -300141,
          fee: 141,
          memo: 'a, "b"',
          outputs: [TransactionAddress(outside, 300000), TransactionAddress(mineA, 7)],
          blockHeight: block(2),
        ),
        reportTx('a3', DateTime(2026, 3, 1, 9), TransactionType.self, -200, fee: 200, blockHeight: block(3)),
        reportTx(
          'x',
          DateTime(2026, 4, 2, 9),
          TransactionType.sent,
          -400150,
          fee: 150,
          outputs: [TransactionAddress(mineB, 400000)],
          blockHeight: block(4),
        ),
        reportTx(
          'a5',
          reportNow.subtract(const Duration(hours: 1)),
          TransactionType.received,
          500000,
          blockHeight: block(5),
        ),
        reportTx('a6', reportNow, TransactionType.received, 50000, blockHeight: 0),
      ],
    ),
    ReportWalletInput(
      id: 2,
      name: '금고',
      kind: '보기 전용',
      transactions: [
        reportTx('b1', DateTime(2025, 6, 1, 9), TransactionType.received, 100000, blockHeight: block(-10)),
        reportTx(
          'x',
          DateTime(2026, 4, 2, 9),
          TransactionType.received,
          400000,
          outputs: [TransactionAddress(mineB, 400000)],
          blockHeight: block(4),
        ),
      ],
    ),
  ];
}

TransactionReport buildReport({
  ReportPeriodKind kind = ReportPeriodKind.thisYear,
  List<ReportWalletInput>? wallets,
  DateTime? customStart,
  DateTime? customEnd,
  HistoricalCloseLookup closeOn = flatClose,
  int? currentPrice = 200000000,
  FiatCode fiat = FiatCode.KRW,
  bool withAddresses = true,
  DateTime? now,
}) => TransactionReport.build(
  wallets: wallets ?? reportWallets(),
  period: ReportPeriod.of(kind, now ?? reportNow, customStart: customStart, customEnd: customEnd),
  fiat: fiat,
  now: now ?? reportNow,
  currentPrice: currentPrice,
  closeOn: closeOn,
  ownedAddresses: withAddresses ? reportOwnedAddresses : null,
);

/// 지갑 1의 주소는 [mineA], 지갑 2는 [mineB]. 부른 횟수를 [ownedAddressCalls]에 적는다
final ownedAddressCalls = <(int, Set<String>)>[];

Set<String> reportOwnedAddresses(int walletId, Set<String> addresses) {
  ownedAddressCalls.add((walletId, addresses));
  return addresses.intersection({walletId == 1 ? mineA : mineB});
}
