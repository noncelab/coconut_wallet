import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:coconut_wallet/services/report/image_pdf.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List _rgba(int width, int height, List<int> color) {
  final pixels = Uint8List(width * height * 4);
  for (var i = 0; i < pixels.length; i += 4) {
    pixels.setRange(i, i + 4, [...color, 255]);
  }
  return pixels;
}

Future<Uint8List> _pdf(List<(List<int> color, int width, int height)> pages) async {
  final bytes = BytesBuilder();
  final writer = ImagePdfWriter(bytes.add, pages.length);
  for (final (color, width, height) in pages) {
    writer.addPage(await deflatePdfImage(_rgba(width, height, color)), width, height);
  }
  writer.finish();
  return bytes.takeBytes();
}

void main() {
  test('최소 PDF 구조: 쪽 수, xref 오프셋, 그림 스트림', () async {
    final bytes = await _pdf([
      ([255, 0, 0], 8, 12),
      ([0, 0, 255], 8, 12),
    ]);
    final text = latin1.decode(bytes);

    expect(text.startsWith('%PDF-1.4\n'), isTrue);
    expect(text.trimRight().endsWith('%%EOF'), isTrue);
    expect(text, contains('/Type /Pages /Count 2 /Kids [3 0 R 6 0 R]'));
    expect(RegExp(r'/Type /Page ').allMatches(text).length, 2);
    expect(RegExp(r'/Subtype /Image').allMatches(text).length, 2);

    // startxref가 xref 표를 가리키고, 표의 오프셋마다 그 번호의 객체가 시작한다
    final startXref = int.parse(RegExp(r'startxref\n(\d+)\n').firstMatch(text)!.group(1)!);
    expect(text.substring(startXref, startXref + 5), 'xref\n');
    final entries = RegExp(r'(\d{10}) 00000 n \n').allMatches(text.substring(startXref)).toList();
    expect(entries.length, 2 + 3 * 2);
    expect(text, contains('/Size ${entries.length + 1} /Root 1 0 R'));
    for (var i = 0; i < entries.length; i++) {
      final offset = int.parse(entries[i].group(1)!);
      expect(text.substring(offset, offset + '${i + 1} 0 obj\n'.length), '${i + 1} 0 obj\n');
    }

    // 그림은 압축을 풀면 RGB 3바이트 × 픽셀 수(알파는 버린다)
    final length = int.parse(RegExp(r'/Filter /FlateDecode /Length (\d+)').firstMatch(text)!.group(1)!);
    final start = text.indexOf('stream\n', text.indexOf('/Subtype /Image')) + 'stream\n'.length;
    final rgb = zlib.decode(bytes.sublist(start, start + length));
    expect(rgb.length, 8 * 12 * 3);
    expect(rgb.sublist(0, 3), [255, 0, 0]);
  });

  test('macOS가 PDF로 읽어 PNG로 바꾼다', () async {
    final directory = await Directory.systemTemp.createTemp('image_pdf_test');
    addTearDown(() => directory.delete(recursive: true));
    final pdf = File('${directory.path}/sample.pdf');
    await pdf.writeAsBytes(
      await _pdf([
        ([20, 19, 24], 62, 88),
      ]),
    );
    final png = '${directory.path}/sample.png';
    final result = await Process.run('sips', ['-s', 'format', 'png', pdf.path, '--out', png]);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    expect(File(png).readAsBytesSync().sublist(1, 4), 'PNG'.codeUnits);
  }, skip: !Platform.isMacOS);
}
