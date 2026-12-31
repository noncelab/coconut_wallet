import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:coconut_wallet/services/home/hodl_export.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final loader = FontLoader('Pretendard');
    for (final style in ['Regular', 'Bold']) {
      loader.addFont(rootBundle.load('assets/fonts/Pretendard-$style.ttf'));
    }
    await loader.load();
  });
  for (final (walletCount, n, expected) in [(3, 7, 1), (3, 8, 2), (3, 0, 1), (3, 30, 2), (3, 31, 3), (40, 80, 6)]) {
    test('Print $n transactions for $walletCount wallets', () async {
      final bytes = await hodlCReportPdf(
        scope: '코코넛 월렛 · 전체 지갑 · 2026.12.01 – 2026.12.30',
        title: '12월에는 지난달보다',
        comparison: '0.0125 BTC 더 받았어요',
        highlight: '0.0125 BTC',
        stats: [('지금 잔액', '0.42 BTC'), ('받은 양', '0.0265 BTC'), ('보낸 양', '0.0045 BTC'), ('목표까지', '70%')],
        balanceTitle: '잔액이 달라진 과정',
        balances: [
          ('12월을 시작할 때', '39,800,423 sats'),
          ('받은 양', '+2,650,000 sats'),
          ('보낸 양', '−450,000 sats'),
          ('수수료', '−423 sats'),
          ('12.30 잔액', '42,000,000 sats'),
        ],
        walletsTitle: '지갑별 잔액',
        wallets: [
          for (int i = 0; i < walletCount; i++)
            (
              '지갑 ${i + 1}',
              ['다중 서명 2/3', '핫월렛', '보기 전용 · 단일 서명'][i % 3],
              ['0.36 BTC', '0.042 BTC', '0.018 BTC'][i % 3],
            ),
        ],
        transactionsTitle: '거래 $n건',
        unit: '단위 sats',
        transactions: [
          for (int i = 0; i < n; i++)
            [
              ('12.28', '지갑 2 받기', '+400,000'),
              ('12.24', '지갑 2 보내기, 수수료 282 포함', '−300,282'),
              ('12.21', '지갑 1 받기', '+1,000,000'),
              ('12.15', '지갑 3 받기', '+200,000'),
              ('12.11', '지갑 2 보내기, 수수료 141 포함', '−150,141'),
              ('12.7', '지갑 1 받기', '+800,000'),
              ('12.2', '지갑 2 받기', '+250,000'),
            ][i % 7],
        ],
        footer: '확정된 거래만 집계했어요. 지갑 이름은 번호로 바꾸고 주소와 거래 ID, 메모는 제외했어요.',
      );
      expect(latin1.decode(bytes.take(5).toList()), '%PDF-');
      expect('/MediaBox [0 0 595 842]'.allMatches(latin1.decode(bytes)).length, expected);
    });
  }
}
