import 'dart:math' as math;

import 'package:coconut_wallet/config/number_format_config.dart';
import 'package:coconut_wallet/enums/fiat_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/report/transaction_report.dart';
import 'package:coconut_wallet/services/price_history/daily_price_history.dart';
import 'package:coconut_wallet/services/report/transaction_csv.dart';
import 'package:coconut_wallet/utils/fiat_util.dart';
import 'package:coconut_wallet/utils/numeric_input_formatters.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show NumberFormat;

/// PDF 리포트 쪽(A4, 96dpi 기준 794×1123). 인쇄용이라 앱 테마와 상관없이 밝은 바탕이고 색은 시안 값으로 고정한다.
/// 그림·아이콘 없이 글자와 도형만 써서 한 프레임에 다 그려진다(화면 밖에서 그림으로 굽기 위해).
const reportPageSize = Size(794, 1123);

/// 거래 표 한 쪽에 싣는 줄 수, 지갑별 쪽에 싣는 지갑 수
const reportRowsPerPage = 40;
const reportWalletsPerPage = 2;

/// 연도별 표 한 쪽에 싣는 해 수. 표는 기간이 두 해 이상에 걸칠 때만 있다(한 해면 요약 쪽과 같은 숫자다)
const reportYearsPerPage = 30;

// ponytail: 거래 표는 최근 400건(10쪽)까지만 싣는다. 쪽마다 그림 한 장이라 더 늘리면 파일과 만드는 시간이 커진다.
// 더 필요해지면 PDF 패키지로 글자를 직접 그리는 방식으로 바꾼다. 전체 기록은 CSV에 있다.
const reportMaxRowPages = 10;

/// 앱 글꼴에 없는 글자(태국어, 한자)는 기기가 자기 글꼴로 그린다. 시험 엔진은 그 대체가 꺼져 있어서
/// 실제 글꼴 시험만 여기에 대체 글꼴을 넣는다.
@visibleForTesting
List<String> reportTestFontFallback = const [];

const _black = Color(0xFF141318);
const _lime = Color(0xFFDEFF58);
const _g150 = Color(0xFFF5F5F5);
const _g200 = Color(0xFFEEEEEE);
const _g300 = Color(0xFFDFDFDF);
const _g400 = Color(0xFFB7B7B7);
const _g600 = Color(0xFF777777);
const _g700 = Color(0xFF555555);
const _g800 = Color(0xFF303030);

TextStyle _text(double size, {bool bold = false, Color color = _black, bool number = false, double? height}) =>
    TextStyle(
      fontFamily: number ? 'SpaceGrotesk' : 'Pretendard',
      fontFamilyFallback: ['Pretendard', ...reportTestFontFallback],
      fontSize: size,
      fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
      color: color,
      height: height ?? 1.3,
      letterSpacing: -0.2,
      decoration: TextDecoration.none,
    );

String reportDate(DateTime day) =>
    '${day.year}.${day.month.toString().padLeft(2, '0')}.${day.day.toString().padLeft(2, '0')}';

/// [value]는 통화의 최소 단위([TransactionReport.fiatValue]). CSV와 같은 숫자를 통화의 소수 자리로 적는다
String reportFiat(int? value, FiatCode fiat) =>
    value == null ? '–' : '${fiat.symbol} ${FiatUtil.formatMinorUnits(value, fiat)}';

/// 요약 쪽의 기준일 가치 줄: 날짜를 적은 이름, 기간 마지막 날 종가로 본 가치(연도별 표의 마지막 줄과 같은 값),
/// 값이 없을 때의 이유(거래 상세의 당시 가치와 같은 문구). 기간이 오늘(현지) 끝나면 줄이 없다(null).
/// 미리 보기의 읽기 글도 이 값을 쓴다
({String label, String value, String? reason})? reportEndValue(TransactionReport report) {
  if (report.endsToday) return null;
  final labels = t.transaction_detail_screen.fiat_value;
  return (
    label: t.tx_export.report.end_value(date: reportDate(report.end)),
    value: reportFiat(report.years.last.value, report.fiat),
    reason: switch (report.endCloseStatus) {
      CloseStatus.available => null,
      CloseStatus.awaitingClose => labels.tomorrow,
      CloseStatus.noRecord => labels.no_record,
      CloseStatus.unavailable => labels.unavailable,
    },
  );
}

/// [signed]면 늘어난 양에 +를 붙인다. [full]이면 BTC를 소수 8자리까지 채운다(표에서 자리를 맞추려고)
String reportAmount(int sats, BitcoinUnit unit, {bool signed = false, bool full = false}) {
  final sign =
      sats < 0
          ? '−'
          : signed && sats > 0
          ? '+'
          : '';
  final amount = unit.displayBitcoinAmount(
    sats.abs(),
    defaultWhenZero: '0',
    shouldCheckZero: true,
    forceEightDecimals: full,
  );
  return '$sign$amount';
}

/// P1 표기: 0.5% 미만은 부호 없는 0%, 큰 값은 천 단위로 끊는다
String reportChange(BigInt? percent) =>
    percent == null
        ? '–'
        : percent == BigInt.zero
        ? '0%'
        : '${percent.sign > 0 ? '+' : '−'}${formatIntWithGroupingSeparator('${percent.abs()}', NumberFormatConfig.instance.groupingSeparator)}%';

String _compact(num value) => NumberFormat.compact(locale: LocaleSettings.currentLocale.languageCode).format(value);

class _Scale {
  _Scale(double low, double high, {int ticks = 4}) {
    if (high <= low) high = low + (low == 0 ? 1 : low.abs() * 0.1);
    final raw = (high - low) / ticks;
    final magnitude = math.pow(10, (math.log(raw) / math.ln10).floor()).toDouble();
    final normalized = raw / magnitude;
    step =
        (normalized <= 1
            ? 1
            : normalized <= 2
            ? 2
            : normalized <= 5
            ? 5
            : 10) *
        magnitude;
    min = (low / step).floor() * step;
    count = math.max(1, ((high - min) / step - 1e-9).ceil());
  }

  late final double min, step;
  late final int count;
  double get max => min + step * count;
  double fraction(num value) => ((value - min) / (max - min)).clamp(0.0, 1.0);
  Iterable<double> get ticks => [for (var i = 0; i <= count; i++) min + step * i];
}

/// 축 눈금 글자. BTC는 눈금 간격에 맞는 소수 자리, sats와 법정화폐는 줄임 표기
String _axisLabel(double sats, BitcoinUnit unit, double step) {
  if (!unit.isBtcUnit) return _compact(sats);
  final decimals = (-(math.log(step / 1e8) / math.ln10).floor()).clamp(0, 8);
  return (sats / 1e8).toStringAsFixed(decimals);
}

List<String> _bucketLabels(TransactionReport report) {
  final months = t.tx_export.report.months;
  final manyYears = report.bucketMonths > 1;
  return [
    for (final b in report.buckets)
      manyYears ? "'${(b.end.year % 100).toString().padLeft(2, '0')}.${b.end.month}" : months[b.end.month - 1],
  ];
}

void _paintText(Canvas canvas, String text, TextStyle style, Offset anchor, {Alignment align = Alignment.center}) {
  final painter = TextPainter(text: TextSpan(text: text, style: style), textDirection: TextDirection.ltr)..layout();
  canvas.save();
  canvas.translate(anchor.dx - painter.width * (align.x + 1) / 2, anchor.dy - painter.height * (align.y + 1) / 2);
  painter.paint(canvas, Offset.zero);
  canvas.restore();
  painter.dispose();
}

/// 1쪽 어두운 카드의 보유량 추이: 막대 = 가치(오른쪽 축), 선 = 보유량(왼쪽 축)
class _HoldingsPainter extends CustomPainter {
  _HoldingsPainter(this.report, this.unit);
  final TransactionReport report;
  final BitcoinUnit unit;

  @override
  void paint(Canvas canvas, Size size) {
    const left = 52.0, right = 64.0, bottom = 22.0, top = 6.0;
    final plot = Rect.fromLTRB(left, top, size.width - right, size.height - bottom);
    final buckets = report.buckets;
    final holdings = buckets.map((b) => b.holdings.toDouble());
    final low = holdings.reduce(math.min), high = holdings.reduce(math.max);
    final pad = (high - low) * 0.15;
    final amount = _Scale(math.max(0, low - pad), high + pad);
    // 가치는 통화의 최소 단위라서 축에는 통화 단위로 바꿔 그린다
    final perWhole = report.fiat.minorUnitsPerWhole;
    final values = buckets.map((b) => b.value).whereType<int>().map((v) => v / perWhole);
    final value = values.isEmpty ? null : _Scale(0, values.reduce(math.max));
    final grid = Paint()..color = const Color(0x1FFFFFFF);

    for (var i = 0; i <= 4; i++) {
      final y = plot.bottom - plot.height * i / 4;
      canvas.drawLine(Offset(plot.left, y), Offset(plot.right, y), grid);
    }
    for (final tick in amount.ticks) {
      final y = plot.bottom - plot.height * amount.fraction(tick);
      _paintText(
        canvas,
        _axisLabel(tick, unit, amount.step),
        _text(9.5, color: _lime, number: true),
        Offset(plot.left - 10, y),
        align: Alignment.centerRight,
      );
    }
    if (value != null) {
      for (final tick in value.ticks) {
        final y = plot.bottom - plot.height * value.fraction(tick);
        _paintText(
          canvas,
          _compact(tick),
          _text(9.5, color: _g400, number: true),
          Offset(plot.right + 10, y),
          align: Alignment.centerLeft,
        );
      }
    }

    final slot = plot.width / buckets.length;
    final labels = _bucketLabels(report);
    final line = Path();
    final dots = <Offset>[];
    for (var i = 0; i < buckets.length; i++) {
      final x = plot.left + slot * (i + 0.5);
      final bucketValue = buckets[i].value;
      if (value != null && bucketValue != null) {
        final height = plot.height * value.fraction(bucketValue / perWhole);
        canvas.drawRRect(
          RRect.fromRectAndCorners(
            Rect.fromLTWH(x - math.min(9, slot * 0.2), plot.bottom - height, math.min(18, slot * 0.4), height),
            topLeft: const Radius.circular(3),
            topRight: const Radius.circular(3),
          ),
          Paint()..color = _g800,
        );
      }
      final point = Offset(x, plot.bottom - plot.height * amount.fraction(buckets[i].holdings));
      i == 0 ? line.moveTo(point.dx, point.dy) : line.lineTo(point.dx, point.dy);
      dots.add(point);
      _paintText(canvas, labels[i], _text(9.5, color: _g400, number: true), Offset(x, plot.bottom + 12));
    }
    canvas.drawPath(
      line,
      Paint()
        ..color = _lime
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeJoin = StrokeJoin.round,
    );
    for (final dot in dots) {
      canvas.drawCircle(dot, 3, Paint()..color = _black);
      canvas.drawCircle(
        dot,
        3,
        Paint()
          ..color = _lime
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
    }
  }

  @override
  bool shouldRepaint(_HoldingsPainter old) => old.report != report || old.unit != unit;
}

/// 1쪽 월별 흐름: 구간마다 들어온 양(검정)과 나간 양(회색)
class _FlowPainter extends CustomPainter {
  _FlowPainter(this.report, this.unit);
  final TransactionReport report;
  final BitcoinUnit unit;

  @override
  void paint(Canvas canvas, Size size) {
    const left = 52.0, bottom = 22.0, top = 6.0;
    final plot = Rect.fromLTRB(left, top, size.width, size.height - bottom);
    final buckets = report.buckets;
    final high = buckets.fold<int>(0, (m, b) => math.max(m, math.max(b.inflow, b.outflow)));
    final scale = _Scale(0, high.toDouble(), ticks: 3);
    for (final tick in scale.ticks) {
      final y = plot.bottom - plot.height * scale.fraction(tick);
      canvas.drawLine(Offset(plot.left, y), Offset(plot.right, y), Paint()..color = _g300);
      _paintText(
        canvas,
        _axisLabel(tick, unit, scale.step),
        _text(9.5, color: _g600, number: true),
        Offset(plot.left - 10, y),
        align: Alignment.centerRight,
      );
    }
    final slot = plot.width / buckets.length;
    final width = math.min(10.0, slot * 0.22);
    final labels = _bucketLabels(report);
    for (var i = 0; i < buckets.length; i++) {
      final x = plot.left + slot * (i + 0.5);
      void bar(int amount, double dx, Color color) {
        if (amount <= 0) return;
        final height = math.max(1.5, plot.height * scale.fraction(amount));
        canvas.drawRRect(
          RRect.fromRectAndCorners(
            Rect.fromLTWH(x + dx, plot.bottom - height, width, height),
            topLeft: const Radius.circular(2),
            topRight: const Radius.circular(2),
          ),
          Paint()..color = color,
        );
      }

      bar(buckets[i].inflow, -width - 1, _black);
      bar(buckets[i].outflow, 1, _g400);
      _paintText(canvas, labels[i], _text(9.5, color: _g600, number: true), Offset(x, plot.bottom + 12));
    }
  }

  @override
  bool shouldRepaint(_FlowPainter old) => old.report != report || old.unit != unit;
}

/// 2쪽 지갑 카드의 잔액 추이(선 + 옅은 면)
class _TrendPainter extends CustomPainter {
  _TrendPainter(this.trend);
  final List<int> trend;

  @override
  void paint(Canvas canvas, Size size) {
    if (trend.isEmpty) return;
    final low = trend.reduce(math.min).toDouble(), high = trend.reduce(math.max).toDouble();
    final span = high == low ? 1.0 : high - low;
    Offset at(int i) => Offset(
      trend.length == 1 ? size.width : size.width * i / (trend.length - 1),
      high == low ? size.height / 2 : 6 + (size.height - 12) * (1 - (trend[i] - low) / span),
    );
    final line = Path()..moveTo(trend.length == 1 ? 0 : at(0).dx, at(0).dy);
    for (var i = 0; i < trend.length; i++) {
      line.lineTo(at(i).dx, at(i).dy);
    }
    final area =
        Path.from(line)
          ..lineTo(size.width, size.height)
          ..lineTo(0, size.height)
          ..close();
    canvas.drawPath(area, Paint()..color = _g200);
    canvas.drawPath(
      line,
      Paint()
        ..color = _black
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.drawCircle(at(trend.length - 1), 3, Paint()..color = _black);
  }

  @override
  bool shouldRepaint(_TrendPainter old) => old.trend != trend;
}

class _Frame extends StatelessWidget {
  const _Frame({required this.page, required this.pageCount, required this.createdAt, required this.children});
  final int page, pageCount;
  final DateTime createdAt;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final r = t.tx_export.report;
    return MediaQuery(
      // 인쇄물이라 기기 글자 크기를 따르지 않는다
      data: const MediaQueryData(size: reportPageSize, textScaler: TextScaler.noScaling),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Container(
          width: reportPageSize.width,
          height: reportPageSize.height,
          color: Colors.white,
          padding: const EdgeInsets.fromLTRB(44, 34, 44, 22),
          child: DefaultTextStyle(
            style: _text(11),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Text('Coconut Wallet', style: _text(13, number: true)),
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                      decoration: BoxDecoration(color: _black, borderRadius: BorderRadius.circular(5)),
                      child: Text(t.premium.badge, style: _text(11, bold: true, color: _lime, number: true)),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Expanded(
                  child: ClipRect(
                    child: OverflowBox(
                      alignment: Alignment.topCenter,
                      maxHeight: double.infinity,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: children,
                      ),
                    ),
                  ),
                ),
                Container(height: 1, color: _g300),
                const SizedBox(height: 9),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${r.footer}  |  ${r.created(date: reportDate(createdAt))}',
                        style: _text(9.5, color: _g600),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    Text(r.page(page: page, total: pageCount), style: _text(9.5, color: _g600)),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Widget _pageTitle(String title, String subtitle) => Padding(
  padding: const EdgeInsets.only(top: 4, bottom: 14),
  child: Row(
    crossAxisAlignment: CrossAxisAlignment.baseline,
    textBaseline: TextBaseline.alphabetic,
    children: [
      Text(title, style: _text(22, bold: true)),
      const SizedBox(width: 10),
      Expanded(child: Text(subtitle, style: _text(11, color: _g600), maxLines: 1, overflow: TextOverflow.ellipsis)),
    ],
  ),
);

Widget _note(String text) =>
    Padding(padding: const EdgeInsets.fromLTRB(2, 10, 2, 0), child: Text(text, style: _text(9.5, color: _g600)));

/// 큰 숫자 + 작은 단위. 긴 값은 줄여서 한 줄에 넣는다
Widget _amount(String value, String unit, double size, {Color color = _black, Color? unitColor, bool bold = true}) =>
    FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Text(value, style: _text(size, bold: bold, color: color, number: true, height: 1.1)),
          if (unit.isNotEmpty) ...[
            const SizedBox(width: 4),
            Text(unit, style: _text(math.max(10, size * 0.38), color: unitColor ?? color, number: true)),
          ],
        ],
      ),
    );

Widget _legend(Color color, String label, {Color textColor = _g600, bool line = false}) => Row(
  mainAxisSize: MainAxisSize.min,
  children: [
    Container(
      width: line ? 14 : 9,
      height: line ? 3 : 9,
      decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2)),
    ),
    const SizedBox(width: 5),
    Text(label, style: _text(10, color: textColor)),
  ],
);

class ReportSummaryPage extends StatelessWidget {
  const ReportSummaryPage({
    super.key,
    required this.report,
    required this.unit,
    required this.createdAt,
    required this.pageCount,
  });

  final TransactionReport report;
  final BitcoinUnit unit;
  final DateTime createdAt;
  final int pageCount;

  @override
  Widget build(BuildContext context) {
    final r = t.tx_export.report;
    final symbol = unit.symbol;
    final names = report.walletNames;
    final walletText = names.length <= 2 ? names.join(', ') : r.wallet_more(name: names.first, count: names.length - 1);

    Widget meta(String key, String value) => Padding(
      padding: const EdgeInsets.only(bottom: 5),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(key, style: _text(10.5, color: _g400)),
          const SizedBox(width: 14),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 230),
            child: Text(
              value,
              style: _text(11, bold: true, color: Colors.white),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );

    Widget heroStat(String label, Widget value) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [Text(label, style: _text(10.5, color: _g400)), const SizedBox(height: 3), value],
    );

    Widget stat(String label, String value, String? sub, {bool dark = false}) => Expanded(
      child: Container(
        // 글자가 높은 언어(태국어 등)에서는 카드가 글에 맞춰 커진다
        constraints: const BoxConstraints(minHeight: 88),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(color: dark ? _black : _g150, borderRadius: BorderRadius.circular(12)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(label, style: _text(11, color: dark ? _g400 : _g600)),
            const SizedBox(height: 2),
            _amount(value, symbol, 19, color: dark ? _lime : _black, unitColor: dark ? _g400 : _g600),
            if (sub != null) ...[
              const SizedBox(height: 3),
              Text(
                sub,
                style: _text(9.5, color: dark ? _g400 : _g600, number: dark),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ],
        ),
      ),
    );

    // 당시 가치 합계는 금액이 잘리면 안 된다. 한 줄에 다 들어가지 않는 카드가 하나라도 있으면(이름이 긴 언어,
    // 소수 자리가 있는 통화) 세 카드 모두 이름과 금액을 두 줄로 나눈다
    final sums = [
      for (final value in [report.receivedValue, report.sentValue, report.feeValue]) reportFiat(value, report.fiat),
    ];
    List<String> valueSums(double width) {
      final lines = [for (final amount in sums) r.value_at_time_sum(amount: amount)];
      final fits = lines.every((line) {
        final painter = TextPainter(
          text: TextSpan(text: line, style: _text(9.5, color: _g600)),
          textDirection: TextDirection.ltr,
          maxLines: 1,
        )..layout();
        final fits = painter.width <= width;
        painter.dispose();
        return fits;
      });
      return fits ? lines : [for (final (i, line) in lines.indexed) line.replaceFirst(' ${sums[i]}', '\n${sums[i]}')];
    }

    // 기간이 오늘 끝나면 줄을 빼고 현재 가치만 보여 준다
    final endValue = reportEndValue(report);

    return _Frame(
      page: 1,
      pageCount: pageCount,
      createdAt: createdAt,
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(24, 22, 24, 18),
          decoration: BoxDecoration(color: _black, borderRadius: BorderRadius.circular(22)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(r.title, style: _text(26, bold: true, color: Colors.white, height: 1.2)),
                        const SizedBox(height: 3),
                        Text(r.tx_count(count: report.rows.length), style: _text(11.5, color: _g400)),
                      ],
                    ),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      meta(t.tx_export.period, '${reportDate(report.start)} – ${reportDate(report.end)}'),
                      meta(t.tx_export.wallet, walletText),
                      meta(r.currency, report.fiat.code),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 14),
              SizedBox(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      flex: 5,
                      child: heroStat(
                        r.end_holdings,
                        _amount(reportAmount(report.endHoldings, unit), symbol, 36, color: _lime),
                      ),
                    ),
                    const SizedBox(width: 20),
                    Expanded(
                      flex: 4,
                      child: heroStat(
                        r.current_value,
                        _amount(reportFiat(report.currentValue, report.fiat), '', 18, color: Colors.white, bold: false),
                      ),
                    ),
                    const SizedBox(width: 20),
                    Expanded(
                      flex: 4,
                      child: heroStat(
                        r.start_holdings,
                        _amount(reportAmount(report.startHoldings, unit), symbol, 18, color: Colors.white, bold: false),
                      ),
                    ),
                  ],
                ),
              ),
              if (endValue != null) ...[
                const SizedBox(height: 9),
                Row(
                  key: const ValueKey('report-end-value'),
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Flexible(
                      child: Text(
                        endValue.label,
                        style: _text(10.5, color: _g400),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(endValue.value, style: _text(13, color: Colors.white, number: true)),
                    if (endValue.reason != null) ...[
                      const SizedBox(width: 10),
                      Flexible(
                        child: Text(
                          endValue.reason!,
                          style: _text(10.5, color: _g400),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ],
                ),
              ],
              const SizedBox(height: 16),
              Container(height: 1, color: _g800),
              const SizedBox(height: 14),
              Row(
                children: [
                  Text(r.holdings_trend, style: _text(12.5, bold: true, color: Colors.white)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      r.holdings_trend_note,
                      style: _text(10.5, color: _g400),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  _legend(_lime, symbol, textColor: _g400, line: true),
                  const SizedBox(width: 12),
                  _legend(_g800, r.legend_value(fiat: report.fiat.code), textColor: _g400),
                ],
              ),
              const SizedBox(height: 14),
              SizedBox(height: 220, child: CustomPaint(painter: _HoldingsPainter(report, unit))),
            ],
          ),
        ),
        const SizedBox(height: 16),
        LayoutBuilder(
          builder: (context, constraints) {
            // 카드 넷, 사이 10씩, 카드 안쪽 여백 14씩
            final valueSum = valueSums((constraints.maxWidth - 30) / 4 - 28);
            return IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  stat(r.received, reportAmount(report.received, unit, signed: true), valueSum[0]),
                  const SizedBox(width: 10),
                  stat(r.sent, reportAmount(-report.sent, unit, signed: true), valueSum[1]),
                  const SizedBox(width: 10),
                  stat(t.fee, reportAmount(report.fees, unit), valueSum[2]),
                  const SizedBox(width: 10),
                  stat(
                    r.net,
                    reportAmount(report.net, unit, signed: true),
                    '${reportAmount(report.startHoldings, unit)} → ${reportAmount(report.endHoldings, unit)} $symbol',
                    dark: true,
                  ),
                ],
              ),
            );
          },
        ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
          decoration: BoxDecoration(border: Border.all(color: _g300), borderRadius: BorderRadius.circular(16)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Text(r.flow, style: _text(12.5, bold: true)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      r.flow_note(unit: symbol),
                      style: _text(10.5, color: _g600),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  _legend(_black, r.flow_in),
                  const SizedBox(width: 12),
                  _legend(_g400, r.flow_out),
                ],
              ),
              const SizedBox(height: 14),
              SizedBox(height: 236, child: CustomPaint(painter: _FlowPainter(report, unit))),
            ],
          ),
        ),
        _note(
          report.missingValueCount > 0
              ? '${r.summary_note} ${r.missing_note(count: report.missingValueCount)}'
              : r.summary_note,
        ),
      ],
    );
  }
}

/// 연도별 표: 해마다 받은·보낸·수수료의 당시 가치 합계와 연말 보유량, 연말 가치. 숫자는 Premium CSV의 연도별 요약과 같다
class ReportYearsPage extends StatelessWidget {
  const ReportYearsPage({
    super.key,
    required this.report,
    required this.years,
    required this.unit,
    required this.createdAt,
    required this.page,
    required this.pageCount,
  });

  final TransactionReport report;
  final List<ReportYear> years;
  final BitcoinUnit unit;
  final DateTime createdAt;
  final int page, pageCount;

  @override
  Widget build(BuildContext context) {
    final r = t.tx_export.report;
    final h = t.tx_export.csv;
    final fiat = report.fiat;

    Widget head(String text, {bool right = true}) {
      final child = Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: Text(
          text,
          style: _text(9.5, bold: true, color: _g600),
          textAlign: right ? TextAlign.right : TextAlign.left,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
        ),
      );
      return right ? SizedBox(width: 112, child: child) : Expanded(child: child);
    }

    // 숫자는 잘리지 않게, 칸보다 길면 줄여서 넣는다
    Widget cell(String text, {bool right = true, bool bold = false}) {
      final child = Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: right ? Alignment.centerRight : Alignment.centerLeft,
          child: Text(text, style: _text(10.5, number: true, bold: bold), maxLines: 1),
        ),
      );
      return right ? SizedBox(width: 112, child: child) : Expanded(child: child);
    }

    final missing = years.fold(0, (sum, y) => sum + y.totals.missing);

    return _Frame(
      page: page,
      pageCount: pageCount,
      createdAt: createdAt,
      children: [
        _pageTitle(r.yearly_title, '${reportDate(report.start)} – ${reportDate(report.end)}'),
        Container(
          padding: const EdgeInsets.only(bottom: 6),
          decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: _black, width: 1.5))),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              head(h.year, right: false),
              head(h.received_value(fiat: fiat.code)),
              head(h.sent_value(fiat: fiat.code)),
              head(h.fee_value(fiat: fiat.code)),
              head(h.year_end_holdings(unit: unit.symbol)),
              head(h.year_end_value(fiat: fiat.code)),
            ],
          ),
        ),
        for (final y in years)
          Container(
            height: 26,
            decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: _g200))),
            child: Row(
              children: [
                cell(
                  '${y.partial ? h.year_until(year: y.year, month: report.end.month, day: report.end.day) : y.year}'
                  '${y.totals.missing > 0 ? ' *' : ''}',
                  right: false,
                  bold: true,
                ),
                cell(reportFiat(y.totals.receivedValue, fiat)),
                cell(reportFiat(y.totals.sentValue, fiat)),
                cell(reportFiat(y.totals.feeValue, fiat)),
                cell(reportAmount(y.holdings, unit, full: true), bold: true),
                cell(reportFiat(y.value, fiat)),
              ],
            ),
          ),
        _note(r.yearly_note),
        // 이 쪽에 있는 해의 건수만 적는다
        if (missing > 0) _note(r.yearly_missing(count: missing)),
      ],
    );
  }
}

class ReportWalletsPage extends StatelessWidget {
  const ReportWalletsPage({
    super.key,
    required this.report,
    required this.wallets,
    required this.unit,
    required this.createdAt,
    required this.page,
    required this.pageCount,
  });

  final TransactionReport report;
  final List<ReportWalletSection> wallets;
  final BitcoinUnit unit;
  final DateTime createdAt;
  final int page, pageCount;

  @override
  Widget build(BuildContext context) {
    final r = t.tx_export.report;
    final labels = _bucketLabels(report);

    Widget bars(String title, List<(String, int)> rows) {
      final high = rows.fold<int>(1, (m, row) => math.max(m, row.$2));
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(padding: const EdgeInsets.only(bottom: 3), child: Text(title, style: _text(10, color: _g600))),
          for (final (label, count) in rows)
            SizedBox(
              height: 20,
              child: Row(
                children: [
                  SizedBox(
                    width: 92,
                    child: Text(label, style: _text(10.5), maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                  Expanded(
                    child: Container(
                      height: 6,
                      alignment: Alignment.centerLeft,
                      decoration: BoxDecoration(color: _g150, borderRadius: BorderRadius.circular(3)),
                      child: FractionallySizedBox(
                        widthFactor: count / high,
                        child: Container(
                          decoration: BoxDecoration(color: _black, borderRadius: BorderRadius.circular(3)),
                        ),
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 40,
                    child: Text(r.count(count: count), style: _text(10.5, number: true), textAlign: TextAlign.right),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 10),
        ],
      );
    }

    Widget card(ReportWalletSection wallet) {
      final tags = wallet.byTag.take(3).map((g) => (g.label, g.count)).toList();
      return Container(
        constraints: const BoxConstraints(minHeight: 432),
        margin: const EdgeInsets.only(bottom: 14),
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
        decoration: BoxDecoration(border: Border.all(color: _g300), borderRadius: BorderRadius.circular(18)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          wallet.name,
                          style: _text(19, bold: true),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                        decoration: BoxDecoration(color: _g150, borderRadius: BorderRadius.circular(999)),
                        child: Text(wallet.kind, style: _text(10, color: _g700)),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    _amount(reportAmount(wallet.endHoldings, unit), unit.symbol, 21),
                    Text(reportFiat(wallet.value, report.fiat), style: _text(11, color: _g600, number: true)),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 12),
            Container(height: 1, color: _g300),
            const SizedBox(height: 14),
            SizedBox(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(r.balance_trend(unit: unit.symbol), style: _text(11.5, bold: true)),
                        const SizedBox(height: 14),
                        SizedBox(height: 190, child: CustomPaint(painter: _TrendPainter(wallet.trend))),
                        const SizedBox(height: 6),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(labels.first, style: _text(10, color: _g600, number: true)),
                            if (labels.length > 1) Text(labels.last, style: _text(10, color: _g600, number: true)),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              r.trend_start(amount: reportAmount(wallet.startHoldings, unit)),
                              style: _text(10.5, color: _g600),
                            ),
                            Text(
                              r.trend_end(amount: reportAmount(wallet.endHoldings, unit)),
                              style: _text(10.5, color: _g600),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 28),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Text(r.utxo_overview, style: _text(11.5, bold: true)),
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
                              decoration: BoxDecoration(color: _black, borderRadius: BorderRadius.circular(999)),
                              child: Text(
                                r.count(count: wallet.utxoCount),
                                style: _text(10, bold: true, color: _lime, number: true),
                              ),
                            ),
                            const SizedBox(width: 8),
                            // 기간과 상관없이 리포트를 만든 날에 지갑에 남아 있는 UTXO다
                            Expanded(
                              child: Text(
                                r.as_of(date: reportDate(createdAt)),
                                style: _text(10, color: _g600),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        bars(r.by_size, [for (var i = 0; i < 4; i++) (r.sizes[i], wallet.bySize[i])]),
                        bars(r.by_age, [for (var i = 0; i < 4; i++) (r.ages[i], wallet.byAge[i])]),
                        bars(t.tag, [...tags, (r.untagged, wallet.untaggedCount)]),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    return _Frame(
      page: page,
      pageCount: pageCount,
      createdAt: createdAt,
      children: [
        _pageTitle(r.wallets_title, '${reportDate(report.start)} – ${reportDate(report.end)}'),
        for (final wallet in wallets) card(wallet),
        _note(r.wallets_note),
      ],
    );
  }
}

class ReportTransactionsPage extends StatelessWidget {
  const ReportTransactionsPage({
    super.key,
    required this.report,
    required this.rows,
    required this.unit,
    required this.createdAt,
    required this.page,
    required this.pageCount,
    this.omittedCount = 0,
  });

  final TransactionReport report;
  final List<ReportRow> rows;
  final BitcoinUnit unit;
  final DateTime createdAt;
  final int page, pageCount;

  /// 쪽 수 한도 때문에 싣지 못한 오래된 거래 수
  final int omittedCount;

  @override
  Widget build(BuildContext context) {
    final r = t.tx_export.report;
    final price = report.currentPrice;

    // [fit]: 금액은 잘리지 않게, 칸보다 길면(소수 자리가 있는 통화의 큰 금액) 줄여서 넣는다
    Widget cell(String text, double? width, {bool right = false, TextStyle? style, int flex = 0, bool fit = false}) {
      final label = Text(
        text,
        style: style,
        textAlign: right ? TextAlign.right : TextAlign.left,
        maxLines: 1,
        overflow: fit ? null : TextOverflow.ellipsis,
      );
      final child = Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: fit ? FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerRight, child: label) : label,
      );
      return width == null ? Expanded(flex: flex, child: child) : SizedBox(width: width, child: child);
    }

    Widget typeChip(ReportRowType type) {
      final (background, color, border) = switch (type) {
        ReportRowType.received => (_black, _lime, null),
        ReportRowType.sent => (_g150, _black, null),
        ReportRowType.internal => (Colors.white, _g600, Border.all(color: _g400)),
      };
      return Align(
        alignment: Alignment.centerLeft,
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 6),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
          decoration: BoxDecoration(color: background, border: border, borderRadius: BorderRadius.circular(5)),
          child: Text(
            TransactionCsv.reportTypeLabel(type),
            style: _text(9.3, color: color, height: 1.2),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      );
    }

    final head = _text(9.5, bold: true, color: _g600);
    return _Frame(
      page: page,
      pageCount: pageCount,
      createdAt: createdAt,
      children: [
        _pageTitle(
          r.tx_title,
          '${r.tx_count(count: report.rows.length)}, ${reportDate(report.start)} – ${reportDate(report.end)}',
        ),
        Container(
          padding: const EdgeInsets.only(bottom: 6),
          decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: _black, width: 1.5))),
          child: Row(
            children: [
              cell(r.col_date, 74, style: head),
              cell(t.tx_export.wallet, null, style: head, flex: 5),
              cell(t.tx_export.csv.type, 78, style: head),
              cell(unit.symbol, 100, right: true, style: head),
              cell(t.tx_export.value_at_time, 92, right: true, style: head),
              cell(r.current_value, 92, right: true, style: head),
              cell(r.col_change, 58, right: true, style: head),
              cell(t.tx_export.csv.memo, null, style: head, flex: 6),
            ],
          ),
        ),
        for (final row in rows)
          () {
            final color = row.type == ReportRowType.internal ? _g600 : _black;
            final number = _text(9.8, color: color, number: true);
            // 지갑 사이 이동은 표에 옮긴 양과 그 가치를 적는다(CSV에서는 금액 칸이 −수수료, 옮긴 양은 맨 뒤 칸)
            final moved = row.moved;
            final shown = moved ?? row.amount;
            return Container(
              height: 21.4,
              decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: _g200))),
              child: Row(
                children: [
                  cell(reportDate(row.time), 74, style: number),
                  cell(row.walletLabel, null, style: _text(9.8, color: color), flex: 5),
                  SizedBox(width: 78, child: typeChip(row.type)),
                  cell(
                    reportAmount(shown, unit, signed: row.walletIds.length == 1, full: true),
                    100,
                    right: true,
                    style: _text(9.8, color: color, number: true, bold: row.type != ReportRowType.internal),
                  ),
                  cell(
                    reportFiat(
                      moved == null
                          ? row.valueAtTime
                          : TransactionReport.fiatValue(moved, row.closeAtTime, report.fiat),
                      report.fiat,
                    ),
                    92,
                    right: true,
                    style: number,
                    fit: true,
                  ),
                  cell(
                    reportFiat(TransactionReport.fiatValue(shown.abs(), price, report.fiat), report.fiat),
                    92,
                    right: true,
                    style: number,
                    fit: true,
                  ),
                  cell(
                    reportChange(TransactionReport.changePercent(row.closeAtTime, price)),
                    58,
                    right: true,
                    style: number,
                  ),
                  cell(row.memo, null, style: _text(9.8, color: _g700), flex: 6),
                ],
              ),
            );
          }(),
        if (report.rows.isEmpty) _note(r.tx_empty),
        _note(
          [
            price == null
                ? r.tx_note_no_price
                : r.tx_note(price: reportFiat(price * report.fiat.minorUnitsPerWhole, report.fiat)),
            if (omittedCount > 0) r.tx_truncated(count: reportRowsPerPage * reportMaxRowPages),
          ].join(' '),
        ),
      ],
    );
  }
}

class ReportSafetyPage extends StatelessWidget {
  const ReportSafetyPage({
    super.key,
    required this.safety,
    required this.createdAt,
    required this.page,
    required this.pageCount,
  });

  final ReportSafety safety;
  final DateTime createdAt;
  final int page, pageCount;

  @override
  Widget build(BuildContext context) {
    final r = t.tx_export.report;
    final score = safety.score;
    final rescueReady = safety.rescueReadyCount > 0;
    final passed = safety.checks.where((c) => c.passed).length;
    // 한 쪽에 들어가는 만큼만: 확인이 필요한 항목이 먼저 온다
    final checks = safety.checks.take(14).toList();

    Widget card(String title, String state, String? sub, List<(String, String)> rows) => Expanded(
      child: Container(
        constraints: const BoxConstraints(minHeight: 176),
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 8),
        decoration: BoxDecoration(border: Border.all(color: _g300), borderRadius: BorderRadius.circular(16)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: _text(12.5, bold: true)),
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(state, style: _text(22, bold: true)),
                if (sub != null) ...[
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(sub, style: _text(11, color: _g600), maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 8),
            for (final (label, value) in rows)
              Container(
                height: 34,
                decoration: const BoxDecoration(border: Border(top: BorderSide(color: _g200))),
                child: Row(
                  children: [
                    Expanded(child: Text(label, style: _text(11), maxLines: 1, overflow: TextOverflow.ellipsis)),
                    Text(value, style: _text(11, number: true)),
                  ],
                ),
              ),
          ],
        ),
      ),
    );

    return _Frame(
      page: page,
      pageCount: pageCount,
      createdAt: createdAt,
      children: [
        _pageTitle(r.safety_title, r.safety_subtitle),
        Container(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 20),
          decoration: BoxDecoration(color: _black, borderRadius: BorderRadius.circular(22)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(r.score, style: _text(10.5, color: _g400)),
              const SizedBox(height: 2),
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(score?.toString() ?? '–', style: _text(40, bold: true, color: _lime, number: true, height: 1.1)),
                  const SizedBox(width: 6),
                  Text('/ 100', style: _text(15, color: _lime, number: true)),
                  const SizedBox(width: 16),
                  // 점수는 고른 지갑만이 아니라 기기의 모든 지갑을 본 값이다
                  Expanded(
                    child: Text(
                      [
                        if (safety.evaluatedAt != null) r.as_of(date: reportDate(safety.evaluatedAt!)),
                        r.device_wide,
                      ].join(', '),
                      style: _text(10.5, color: _g400),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              card(t.premium.rescue.name, rescueReady ? r.ready : r.not_ready, null, [
                (r.rescue_destinations, r.count(count: safety.rescueDestinationCount)),
                (r.rescue_ready_wallets, r.count(count: safety.rescueReadyCount)),
              ]),
              const SizedBox(width: 14),
              card(
                t.yubikey_lock.title,
                safety.yubikeyOn ? t.yubikey_lock.manage.on : t.yubikey_lock.manage.off,
                // 유비키 잠금은 지갑이 아니라 기기 전체에 걸린다
                [
                  if (safety.yubikeyOn && safety.yubikeySince != null) r.since(date: reportDate(safety.yubikeySince!)),
                  r.device_wide,
                ].join(', '),
                [(r.yubikey_keys, r.count(count: safety.yubikeyCount))],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        if (checks.isNotEmpty)
          Container(
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 6),
            decoration: BoxDecoration(border: Border.all(color: _g300), borderRadius: BorderRadius.circular(16)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Text(r.checks, style: _text(12.5, bold: true)),
                    const SizedBox(width: 8),
                    Text(
                      r.checks_passed(total: safety.checks.length, passed: passed),
                      style: _text(10.5, color: _g600),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.only(bottom: 5),
                  decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: _black, width: 1.5))),
                  child: Row(
                    children: [
                      Expanded(child: Text(r.col_item, style: _text(9.5, bold: true, color: _g600))),
                      Text(r.col_status, style: _text(9.5, bold: true, color: _g600)),
                    ],
                  ),
                ),
                for (final check in checks)
                  Container(
                    height: 32,
                    decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: _g200))),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(check.name, style: _text(11), maxLines: 1, overflow: TextOverflow.ellipsis),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
                          decoration: BoxDecoration(
                            color: check.passed ? _black : Colors.white,
                            border: check.passed ? null : Border.all(color: _g400),
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: Text(
                            check.passed ? r.passed : r.needs_review,
                            style: _text(9.5, color: check.passed ? _lime : _black),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        _note(r.safety_note),
      ],
    );
  }
}

/// 구역마다 첫 쪽 번호와 전체 쪽 수. 시트 문구와 미리 보기 축소판이 같은 값을 쓴다
({int wallets, int transactions, int safety, int total}) reportPageNumbers(TransactionReport report) {
  final yearPages = report.years.length < 2 ? 0 : (report.years.length / reportYearsPerPage).ceil();
  final walletPages = math.max(1, (report.wallets.length / reportWalletsPerPage).ceil());
  final rowPages = (report.rows.length / reportRowsPerPage).ceil().clamp(1, reportMaxRowPages);
  final wallets = 2 + yearPages;
  return (
    wallets: wallets,
    transactions: wallets + walletPages,
    safety: wallets + walletPages + rowPages,
    total: wallets + walletPages + rowPages,
  );
}

/// 리포트 전체 쪽: 요약, 연도별(기간이 두 해 이상에 걸칠 때만), 지갑별(두 지갑씩), 거래(40건씩), 안전
List<Widget> buildReportPages({
  required TransactionReport report,
  required ReportSafety safety,
  required BitcoinUnit unit,
  required DateTime createdAt,
}) {
  final numbers = reportPageNumbers(report);
  final omitted = math.max(0, report.rows.length - reportRowsPerPage * reportMaxRowPages);
  final rows = report.rows.sublist(omitted);
  final pages = <Widget>[ReportSummaryPage(report: report, unit: unit, createdAt: createdAt, pageCount: numbers.total)];
  for (var i = 0; report.years.length > 1 && i < report.years.length; i += reportYearsPerPage) {
    pages.add(
      ReportYearsPage(
        report: report,
        years: report.years.skip(i).take(reportYearsPerPage).toList(),
        unit: unit,
        createdAt: createdAt,
        page: pages.length + 1,
        pageCount: numbers.total,
      ),
    );
  }
  for (var i = 0; i == 0 || i < report.wallets.length; i += reportWalletsPerPage) {
    pages.add(
      ReportWalletsPage(
        report: report,
        wallets: report.wallets.skip(i).take(reportWalletsPerPage).toList(),
        unit: unit,
        createdAt: createdAt,
        page: pages.length + 1,
        pageCount: numbers.total,
      ),
    );
  }
  for (var i = 0; i == 0 || i < rows.length; i += reportRowsPerPage) {
    pages.add(
      ReportTransactionsPage(
        report: report,
        rows: rows.skip(i).take(reportRowsPerPage).toList(),
        unit: unit,
        createdAt: createdAt,
        page: pages.length + 1,
        pageCount: numbers.total,
        omittedCount: omitted,
      ),
    );
  }
  pages.add(ReportSafetyPage(safety: safety, createdAt: createdAt, page: pages.length + 1, pageCount: numbers.total));
  return pages;
}
