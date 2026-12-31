import 'dart:convert';
import 'dart:io';
import 'package:coconut_wallet/services/home/hodl_export.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

HodlReportPrintData _report(int count) => HodlReportPrintData(
  scope: '전체 지갑 · 2026. 12. 1. – 12. 29.',
  brand: 'Coconut Wallet / 호들보드',
  title: '12월 리포트',
  badge: '진행 중',
  subtitle: '29일까지 확정된 거래를 집계했어요.',
  changeLabel: '이번 달 보유 수량 변화',
  changeValue: '+240,000 sats',
  change: 240000,
  effectsTitle: '평가액 변화의 두 가지 원인',
  balanceTitle: '보유 수량 변화',
  comparisonTitle: '최근 3개월 평균과 비교',
  comparisonText: '12월에는 평균보다 115,333 sats 더 받았어요',
  comparisonHighlight: '115,333 sats 더',
  comparisonDelta: 115333,
  averageLabel: '9–11월 평균 166,667 sats',
  comparisonNote: '외부에서 받은 수량만 셉니다(막대 위 숫자는 만 sats). 12월은 29일까지의 집계예요.',
  historyTitle: '거래 내역',
  historyCount: '$count건',
  footer: '입출금 당시의 시세로 계산한 평가액 변화이며 실제 투자 손익과 다릅니다.',
  stats: const [('받은 횟수', '4회'), ('받은 수량 · sats', '282,000'), ('보낸 수량 · sats', '40,000')],
  goals: const [('목표 달성률', '64%'), ('남은 수량', '3,600,000 sats')],
  balances: const [
    ('시작 잔액', '6,160,000 sats'),
    ('외부에서 받음', '+282,000 sats'),
    ('외부로 보냄', '−40,000 sats'),
    ('내 지갑 간 이동', '0 sats'),
    ('수수료', '−2,000 sats'),
    ('순변화', '+240,000 sats'),
    ('마지막 잔액', '6,400,000 sats'),
  ],
  effects: const [('입출금과 수수료', '+248,270원', 248270), ('시세 변화', '−624,270원', -624270), ('평가액 변화', '−376,000원', -376000)],
  months: const [('9월', '17.1만', 171000), ('10월', '14.8만', 148000), ('11월', '18.1만', 181000), ('12월', '28.2만', 282000)],
  transactions: List.generate(
    count,
    (i) =>
        const [
          ('받기', '12.28', '', '+87,000 sats'),
          ('받기', '12.21', '', '+50,000 sats'),
          ('보내기', '12.16', '수수료 포함', '−41,000 sats'),
          ('내 지갑 간 이동', '12.12', '수수료만 반영', '−1,000 sats'),
          ('받기', '12.9', '', '+65,000 sats'),
          ('받기', '12.3', '', '+80,000 sats'),
        ][i % 6],
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final loader = FontLoader('Pretendard');
    for (final style in ['Regular', 'Bold']) {
      loader.addFont(rootBundle.load('assets/fonts/Pretendard-$style.ttf'));
    }
    await loader.load();
  });
  for (final (rows, pages) in [(0, 1), (6, 1), (7, 2), (28, 2), (30, 3)]) {
    test('export $rows transactions to $pages color A4 page(s)', () async {
      final bytes = await hodlReportPdf(_report(rows));
      final pdf = latin1.decode(bytes);
      expect(pdf, startsWith('%PDF-1.4'));
      expect(pdf, endsWith('%%EOF\n'));
      expect(pdf, contains('/Count $pages '));
      expect('/MediaBox [0 0 595 842]'.allMatches(pdf).length, pages);
      expect('/ColorSpace /DeviceRGB'.allMatches(pdf).length, pages);
      // Count rows with printed type labels in each raster, including continuation pages.
      final images = RegExp(r'/Subtype /Image .*?/Length (\d+) >>\nstream\n').allMatches(pdf);
      int printed = 0;
      for (final (page, match) in images.indexed) {
        final length = int.parse(match.group(1)!);
        final pixels = zlib.decode(bytes.sublist(match.end, match.end + length));
        expect(pixels.length, 1560 * 2208 * 3);
        final firstCenter = page == 0 ? 778 : 223;
        for (int y = firstCenter; y < 985; y += 36) {
          for (int dy = -8; dy <= 8; dy++) {
            final first = ((y * 2 + dy) * 1560 + 58 * 2) * 3;
            if (pixels.getRange(first, first + 2 * 3 * 178).any((v) => v < 180)) {
              printed++;
              break;
            }
          }
        }
      }
      expect(printed, rows);
      final start = int.parse(pdf.split('startxref\n').last.split('\n').first);
      final table = pdf.substring(start).split('\n');
      expect(table.first, 'xref');
      final n = 3 + 3 * pages;
      expect(table[1], '0 $n');
      for (int i = 1; i < n; i++) {
        final pos = int.parse(table[2 + i].substring(0, 10));
        expect(pdf.startsWith('$i 0 obj\n', pos), isTrue);
      }
    });
  }
}
