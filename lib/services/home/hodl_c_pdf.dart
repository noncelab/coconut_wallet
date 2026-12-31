part of 'hodl_export.dart';

typedef _PrintRow = (String, String, String);
typedef _PrintSection = ({String title, String unit, double firstWidth, List<_PrintRow> rows});

/// Only localized display strings and anonymized wallet numbers reach the PDF.
/// A page break repeats the section title, never splits a row or orphans a title.
Future<Uint8List> hodlCReportPdf({
  required String scope,
  required String title,
  required String comparison,
  required String highlight,
  required List<(String, String)> stats,
  required String balanceTitle,
  required List<(String, String)> balances,
  required String walletsTitle,
  required List<(String, String, String)> wallets,
  required String transactionsTitle,
  required String unit,
  required List<(String, String, String)> transactions,
  required String footer,
}) async {
  final sections = <_PrintSection>[
    (title: balanceTitle, unit: '', firstWidth: 385, rows: [for (final (name, number) in balances) (name, '', number)]),
    (title: walletsTitle, unit: '', firstWidth: 121, rows: wallets),
    (title: transactionsTitle, unit: unit, firstWidth: 94, rows: transactions),
  ];
  final pages = _CPrintCanvas.paginate(sections);
  final asset = await rootBundle.load('assets/images/hodl_c/coconut.webp');
  final codec = await ui.instantiateImageCodec(Uint8List.sublistView(asset));
  try {
    final mascot = (await codec.getNextFrame()).image;
    try {
      return await _a4Pdf(pages.length, (canvas, page) {
        // The supplied A4 reference is 850 by 1203; the writer uses 780 by 1104.
        canvas.scale(780 / 850);
        final render = _CPrintCanvas(canvas);
        render.label(scope, 65, 72, 568, font: 15, color: _CPrintCanvas.muted);
        if (page == 0) {
          render.heading(mascot, title, comparison, highlight, stats);
        }
        render.tables(pages[page], page);
        render.label(
          footer,
          65,
          1144,
          pages.length == 1 ? 720 : 627,
          font: 12,
          color: _CPrintCanvas.muted,
          wrapHeight: 42,
        );
        if (pages.length > 1) {
          render.label(
            '${page + 1} / ${pages.length}',
            700,
            1144,
            85,
            right: true,
            font: 12,
            color: _CPrintCanvas.muted,
          );
        }
      });
    } finally {
      mascot.dispose();
    }
  } finally {
    codec.dispose();
  }
}

class _CPrintCanvas extends _PrintCanvas {
  _CPrintCanvas(super.canvas);
  static const muted = Color(0xff5f636e);
  static const _ink = Color(0xff17181c), _purple = Color(0xff5546dc);
  static const _headerHeight = 44.0, _rowHeight = 41.3, _gap = 20.0;
  static double _top(int page) => page == 0 ? 322 : 96;

  static List<List<_PrintSection>> paginate(List<_PrintSection> sections) {
    final pages = [<_PrintSection>[]];
    double room = 1118 - _top(0);
    for (final section in sections) {
      int start = 0;
      do {
        if (room < _headerHeight + (section.rows.isEmpty ? 0 : _rowHeight)) {
          pages.add([]);
          room = 1118 - _top(pages.length - 1);
        }
        final n = math.min(section.rows.length - start, ((room - _headerHeight) / _rowHeight).floor());
        pages.last.add((
          title: section.title,
          unit: section.unit,
          firstWidth: section.firstWidth,
          rows: section.rows.sublist(start, start + n),
        ));
        room -= _headerHeight + _rowHeight * n + _gap;
        start += n;
      } while (start < section.rows.length);
    }
    return pages;
  }

  void heading(ui.Image mascot, String title, String comparison, String highlight, List<(String, String)> stats) {
    canvas.drawImageRect(
      mascot,
      Rect.fromLTWH(0, 0, mascot.width.toDouble(), mascot.height.toDouble()),
      const Rect.fromLTWH(652, 57, 130, 130),
      Paint()..filterQuality = FilterQuality.high,
    );
    label(title, 65, 113, 578, font: 34, bold: true, color: _ink);
    label(comparison, 65, 157, 578, font: 34, bold: true, color: _ink, highlight: highlight, highlightColor: _purple);
    block(64, 209, 722, 93, radius: 17, color: const Color(0xfff1f3f6));
    for (final (i, stat) in stats.indexed) {
      final x = 88 + 168.0 * i;
      label(stat.$1, x, 239, 160, font: 14, color: muted);
      label(stat.$2, x, 267, 160, font: 22, bold: true, color: _ink);
    }
  }

  void tables(List<_PrintSection> parts, int page) {
    double y = _top(page);
    for (final part in parts) {
      final titleWidth = label(part.title, 65, y + 22, 510, font: 19, bold: true, color: _ink);
      label(part.unit, 71 + titleWidth, y + 23, 200, font: 14, color: muted);
      y += _headerHeight;
      for (final row in part.rows) {
        final cy = y + _rowHeight / 2;
        label(row.$1, 65, cy, part.firstWidth - 8, font: 15, bold: true, color: _ink);
        label(row.$2, 65 + part.firstWidth, cy, 496 - part.firstWidth, font: 15, color: _ink);
        label(row.$3, 567, cy, 218, font: 15, right: true, color: _ink);
        y += _rowHeight;
        line(64, y, 722, color: const Color(0xffdfe2ec));
      }
      y += _gap;
    }
  }
}
