import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/painting.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:intl/intl.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/services/home/activity_detail_math.dart';
import 'package:coconut_wallet/services/home/hodl_ledger.dart';

part 'hodl_c_pdf.dart';

String hodlActivityLabel(ActivityKind kind) {
  final copy = t.hodl_board.detail;
  return switch (kind) {
    ActivityKind.received => copy.received,
    ActivityKind.sent => copy.sent,
    ActivityKind.organized => copy.organized,
    ActivityKind.internalTransfer => copy.transfer,
  };
}

/// The export intentionally omits addresses, memos, wallet names and transaction identifiers.
Uint8List hodlCsv(HodlLedger ledger) {
  final rows = [t.hodl_board.detail.csv_header];
  final dateFormat = DateFormat('${t.hodl_board.metrics.full_date_pattern} HH:mm:ss', 'en_US');
  for (final e in ledger.rows) {
    final date = dateFormat.format(e.time);
    rows.add(
      '$date,${hodlActivityLabel(e.kind)},${HodlLedger.delta(e)},${e.isFeeUnknown
          ? ""
          : e.paysFee
          ? e.tx.fee
          : 0}',
    );
  }
  return Uint8List.fromList(utf8.encode('\uFEFF${rows.join("\r\n")}'));
}

/// Fit the device's localized text on one page without truncating amounts.
Future<Uint8List> hodlPdf(List<String> lines) => _a4Pdf(1, (canvas, _) {
  canvas.scale(780 / 1190);
  for (int i = 0; i < lines.length; i++) {
    final painter = TextPainter(
      text: TextSpan(
        text: lines[i],
        style: TextStyle(
          color: const Color(0xff17181c),
          fontSize: i == 0 ? 52 : 30,
          fontWeight: i == 0 ? FontWeight.bold : FontWeight.normal,
        ),
      ),
      textDirection: ui.TextDirection.ltr,
      maxLines: 1,
    )..layout();
    canvas.save();
    canvas.translate(80, i == 0 ? 80 : 150 + i * 65.0);
    if (painter.width > 1030) canvas.scale(1030 / painter.width);
    painter.paint(canvas, Offset.zero);
    canvas.restore();
    painter.dispose();
  }
});

/// Only display values used on the report cross the export boundary. Transaction
/// rows contain the type, date, fee note and change, without wallet identifiers.
class HodlReportPrintData {
  final String scope, brand, title, badge, subtitle, changeLabel, changeValue;
  final String effectsTitle, balanceTitle, comparisonTitle, comparisonText, averageLabel, comparisonNote;
  final String historyTitle, historyCount, footer;
  final int change, comparisonDelta;
  final String comparisonHighlight;
  final List<(String, String)> stats, goals, balances;
  final List<(String, String, int)> effects, months;
  final List<(String, String, String, String)> transactions;

  const HodlReportPrintData({
    required this.scope,
    required this.brand,
    required this.title,
    required this.badge,
    required this.subtitle,
    required this.changeLabel,
    required this.changeValue,
    required this.change,
    required this.effectsTitle,
    required this.balanceTitle,
    required this.comparisonTitle,
    required this.comparisonText,
    this.comparisonHighlight = '',
    this.comparisonDelta = 0,
    required this.averageLabel,
    required this.comparisonNote,
    required this.historyTitle,
    required this.historyCount,
    required this.footer,
    required this.stats,
    required this.goals,
    required this.balances,
    required this.effects,
    required this.months,
    required this.transactions,
  });
}

/// Render the same localized glyphs as the app, one A4 page at a time.
Future<Uint8List> hodlReportPdf(HodlReportPrintData data) {
  final remaining = data.transactions.length - _ReportPage.firstRows;
  final pages = remaining <= 0 ? 1 : 1 + (remaining / _ReportPage.extraRows).ceil();
  return _a4Pdf(pages, (canvas, page) => _ReportPage(canvas, data).render(page, pages));
}

class _PrintCanvas {
  _PrintCanvas(this.canvas);
  final Canvas canvas;

  // All coordinates are in a 780 x 1104 design space. Fit long translations
  // and large BTC/sats figures to their boxes without ellipsizing digits.
  double label(
    String s,
    double x,
    double center,
    double width, {
    double font = 13,
    bool bold = false,
    Color color = _ReportPage.ink,
    bool right = false,
    bool centered = false,
    double? wrapHeight,
    String highlight = '',
    Color highlightColor = _ReportPage.green,
  }) {
    if (s.isEmpty) return 0;
    final start = highlight.isEmpty ? -1 : s.indexOf(highlight);
    final painter = TextPainter(
      text: TextSpan(
        text: start < 0 ? s : s.substring(0, start),
        children:
            start < 0
                ? null
                : [
                  TextSpan(text: highlight, style: TextStyle(color: highlightColor)),
                  TextSpan(text: s.substring(start + highlight.length)),
                ],
        style: TextStyle(
          fontFamily: 'Pretendard',
          fontSize: font,
          height: 1.25,
          fontWeight: bold ? FontWeight.bold : FontWeight.normal,
          color: color,
        ),
      ),
      textDirection: ui.TextDirection.ltr,
    )..layout(maxWidth: wrapHeight == null ? double.infinity : width);
    final scale = math.min(1.0, math.min(width / painter.width, (wrapHeight ?? (font * 1.45)) / painter.height));
    final used = painter.width * scale;
    canvas.save();
    canvas.translate(
      x +
          (width - used) *
              (right
                  ? 1
                  : centered
                  ? 0.5
                  : 0),
      center - painter.height * scale / 2,
    );
    canvas.scale(scale);
    painter.paint(canvas, Offset.zero);
    canvas.restore();
    painter.dispose();
    return used;
  }

  void block(double x, double y, double w, double h, {double radius = 14, Color? color}) {
    final paint = Paint()..color = color ?? _ReportPage.rule;
    if (color == null) paint.style = PaintingStyle.stroke;
    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x, y, w, h), Radius.circular(radius)), paint);
  }

  void line(double x, double y, double w, {Color color = _ReportPage.rule, double thickness = 1}) {
    canvas.drawLine(
      Offset(x, y),
      Offset(x + w, y),
      Paint()
        ..color = color
        ..strokeWidth = thickness,
    );
  }
}

class _ReportPage extends _PrintCanvas {
  _ReportPage(super.canvas, this.data);
  final HodlReportPrintData data;
  static const firstRows = 6, extraRows = 22;
  static const ink = Color(0xff161616), gray = Color(0xff555555), rule = Color(0xffc6c6c6);
  static const green = Color(0xff376409), blue = Color(0xff095faf);
  Color sign(int n) =>
      n < 0
          ? blue
          : n > 0
          ? green
          : ink;

  void pair(double x, double y, String title, String value, [Color color = ink]) {
    label(title, x, y, 141, color: gray);
    label(value, x + 148, y, 161, right: true, bold: true, font: 14, color: color);
  }

  void render(int page, int pages) {
    final d = data;
    label(d.scope, 43, 66, 375, color: gray);
    label(d.brand, 423, 65, 314, bold: true, color: gray, right: true);
    final width = label(d.title, 43, 99, 480, font: 25, bold: true);
    if (d.badge.isNotEmpty) {
      final w = (d.badge.length * 8.0 + 14).clamp(44.0, 164.0);
      block(50 + width, 89, w, 22, radius: 6, color: const Color(0xffeeeeee));
      label(d.badge, 54 + width, 100, w - 8, font: 11, bold: true, centered: true, color: green);
    }
    label(d.subtitle, 43, 130, 605, color: gray);
    if (pages > 1) {
      label('${page + 1} / $pages', 655, 130, 82, right: true, color: gray);
    }
    line(42, 152, 696, color: ink, thickness: 2);
    if (page == 0) summary();
    final start = page == 0 ? 0 : firstRows + (page - 1) * extraRows;
    final end = math.min(d.transactions.length, start + (page == 0 ? firstRows : extraRows));
    final top = page == 0 ? 724.0 : 169.0;
    final bottom = top + 52 + 36 * (end - start);
    block(42, top, 696, bottom - top);
    label(d.historyTitle, 58, top + 24, 465, font: 16, bold: true);
    label(d.historyCount, 527, top + 24, 194, right: true, color: gray);
    for (int i = start; i < end; i++) {
      final (type, date, fee, amount) = d.transactions[i];
      final y = top + 54 + (i - start) * 36;
      if (i > start) line(58, y - 18, 663);
      final used = label(type, 58, y, 178, bold: true);
      label(date, 68 + used, y, 150, font: 12, color: gray);
      final costWidth = label(amount, 524, y, 197, right: true, font: 14, bold: true);
      label(fee, 406, y, 305 - costWidth, right: true, font: 11, color: gray);
    }
    label(d.footer, 42, bottom + 28, 696, font: 11.5, color: gray, wrapHeight: 46);
  }

  void summary() {
    final d = data;
    for (final (i, stat) in d.stats.take(3).indexed) {
      final x = 42 + i * 235.0;
      block(x, 169, 226, 54, radius: 12);
      label(stat.$1, x + 12, 182, 202, font: 11, color: gray);
      label(stat.$2, x + 12, 205, 202, bold: true, font: 16);
    }
    block(42, 236, 342, 199);
    label(d.changeLabel, 58, 259, 309, color: gray);
    label(d.changeValue, 58, 296, 309, bold: true, font: 26, color: sign(d.change));
    line(58, 325, 309);
    for (final (i, v) in d.goals.take(2).indexed) {
      pair(58, 347 + 27.0 * i, v.$1, v.$2);
    }
    block(396, 236, 342, 199);
    label(d.effectsTitle, 412, 260, 309, bold: true, font: 16);
    final maxDelta = d.effects.take(2).fold<int>(1, (a, v) => math.max(a, v.$3.abs()));
    for (final (i, v) in d.effects.take(3).indexed) {
      final y = i == 2 ? 407.0 : 298.0 + i * 50;
      pair(412, y, v.$1, v.$2, sign(v.$3));
      if (i == 2) break;
      final length = 154 * v.$3.abs() / maxDelta;
      line(566, y + 20, 1, color: gray, thickness: 15);
      if (length > 0) {
        block(v.$3 < 0 ? 566 - length : 566, y + 15.5, length, 9, radius: 5, color: sign(v.$3));
      }
    }
    line(412, 385, 309);
    block(42, 447, 342, 264);
    label(d.balanceTitle, 58, 472, 309, bold: true, font: 16);
    final last = d.balances.length - 2;
    for (final (i, v) in d.balances.indexed) {
      final y = i < last ? 506.0 + i * 26 : 658.0 + (i - last) * 26;
      pair(58, y, v.$1, v.$2, i == last ? sign(d.change) : ink);
    }
    line(58, 634, 309);
    comparison();
  }

  void comparison() {
    final d = data;
    block(396, 447, 342, 264);
    label(d.comparisonTitle, 412, 472, 309, bold: true, font: 16);
    label(
      d.comparisonText,
      412,
      502,
      309,
      bold: true,
      font: 15,
      wrapHeight: 36,
      highlight: d.comparisonHighlight,
      highlightColor: sign(d.comparisonDelta),
    );
    final peak = d.months.fold<int>(1, (v, m) => math.max(v, m.$3));
    final average = d.months.take(3).fold<double>(0, (v, m) => v + m.$3 / 3);
    for (final (i, m) in d.months.take(4).indexed) {
      final x = 413 + i * 80.0;
      final h = math.max(3.0, 57 * m.$3 / peak);
      label(m.$2, x, 591 - h, 68, font: 11, bold: true, centered: true);
      block(x + 11, 602 - h, 46, h, radius: 5, color: i == 3 ? green : const Color(0xffc9ccd0));
      label(m.$1, x, 614, 68, font: 11, centered: true, color: gray);
    }
    for (double x = 412; x < 720; x += 6) {
      line(x, 602 - 57 * average / peak, 3, color: gray);
    }
    for (double x = 412; x < 426; x += 6) {
      line(x, 638, 4, color: gray, thickness: 2);
    }
    label(d.averageLabel, 431, 638, 290, font: 11, color: gray);
    label(d.comparisonNote, 412, 671, 309, font: 11.5, color: gray, wrapHeight: 46);
  }
}

Future<Uint8List> _a4Pdf(int pages, void Function(Canvas, int) drawPage) async {
  const width = 1560, height = 2208;
  final pdf = BytesBuilder(copy: false);
  void write(String s) => pdf.add(ascii.encode(s));
  final positions = <int>[];
  void obj(String s) {
    positions.add(pdf.length);
    write('${positions.length} 0 obj\n$s\n');
  }

  write('%PDF-1.4\n');
  obj('<< /Type /Catalog /Pages 2 0 R >>\nendobj');
  final kids = [for (int i = 0; i < pages; i++) '${3 + i * 3} 0 R'].join(' ');
  obj('<< /Type /Pages /Kids [$kids] /Count $pages >>\nendobj');
  for (int i = 0; i < pages; i++) {
    final recorder = ui.PictureRecorder();
    final canvas =
        Canvas(recorder)
          ..drawColor(const Color(0xffffffff), BlendMode.src)
          ..scale(2);
    drawPage(canvas, i);
    final stream = await _compressPage(recorder.endRecording(), width, height);
    final index = 3 + i * 3;
    obj(
      '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Resources << /XObject << /Im ${index + 1} 0 R >> >> /Contents ${index + 2} 0 R >>\nendobj',
    );
    obj(
      '<< /Type /XObject /Subtype /Image /Width $width /Height $height /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /FlateDecode /Length ${stream.length} >>\nstream',
    );
    pdf.add(stream);
    write('\nendstream\nendobj\n');
    const draw = 'q 595 0 0 842 0 0 cm /Im Do Q';
    obj('<< /Length ${draw.length} >>\nstream\n$draw\nendstream\nendobj');
  }
  final start = pdf.length;
  final size = positions.length + 1;
  write('xref\n0 $size\n0000000000 65535 f \n');
  for (final n in positions) {
    write('${n.toString().padLeft(10, "0")} 00000 n \n');
  }
  write('trailer\n<< /Size $size /Root 1 0 R >>\nstartxref\n$start\n%%EOF\n');
  return pdf.takeBytes();
}

// A PDF DeviceRGB image has no alpha channel. Keep the raw buffers local to
// one page so long histories do not retain a bitmap per page.
Future<List<int>> _compressPage(ui.Picture picture, int width, int height) async {
  late final ui.Image image;
  try {
    image = await picture.toImage(width, height);
  } finally {
    picture.dispose();
  }
  final ByteData? bytes;
  try {
    bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  } finally {
    image.dispose();
  }
  if (bytes == null) throw StateError('Failed to render report page');
  final rgba = bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes);
  final rgb = Uint8List(width * height * 3);
  for (int p = 0, q = 0; p < rgba.length; p += 4) {
    rgb[q++] = rgba[p];
    rgb[q++] = rgba[p + 1];
    rgb[q++] = rgba[p + 2];
  }
  return zlib.encode(rgb);
}
