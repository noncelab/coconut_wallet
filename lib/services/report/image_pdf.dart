import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

// ponytail: 쪽마다 그림 한 장을 넣은 PDF라서 글자를 선택하거나 검색할 수 없고, 쪽이 많으면 파일이 커진다.
// 글자 선택이 필요해지면 PDF 패키지(pdf 등)로 바꿔 글자를 직접 그린다.

Uint8List _deflateRgb(Uint8List rgba) {
  final pixels = rgba.length ~/ 4;
  final rgb = Uint8List(pixels * 3);
  for (var i = 0, j = 0; i < pixels * 4; i += 4, j += 3) {
    rgb[j] = rgba[i];
    rgb[j + 1] = rgba[i + 1];
    rgb[j + 2] = rgba[i + 2];
  }
  return Uint8List.fromList(ZLibCodec(level: 6).encode(rgb));
}

/// 불투명한 RGBA 픽셀을 RGB로 줄여 압축한다. 다른 isolate에서 돌아 화면이 끊기지 않는다
Future<Uint8List> deflatePdfImage(Uint8List rgba) => compute(_deflateRgb, rgba);

/// 그림만 든 최소 PDF(헤더, 카탈로그, 쪽, 그림 XObject, xref, trailer)를 쪽 단위로 흘려 쓴다. 쪽은 모두 A4.
/// 쓴 쪽은 [write]로 바로 내보내고, 메모리에는 객체 위치(xref)만 남긴다.
class ImagePdfWriter {
  /// [pageCount]는 처음부터 알아야 한다(쪽 목록을 맨 앞에 쓴다)
  ImagePdfWriter(this.write, this.pageCount) {
    // 1 = 카탈로그, 2 = 쪽 목록, 그 뒤로 쪽마다 (쪽, 내용, 그림) 세 개씩
    _add([0x25, 0x50, 0x44, 0x46, 0x2D, 0x31, 0x2E, 0x34, 0x0A, 0x25, 0xE2, 0xE3, 0xCF, 0xD3, 0x0A]);
    _object('<< /Type /Catalog /Pages 2 0 R >>');
    final kids = [for (var i = 0; i < pageCount; i++) '${3 + i * 3} 0 R'].join(' ');
    _object('<< /Type /Pages /Count $pageCount /Kids [$kids] >>');
  }

  static const _pageWidth = 595.28, _pageHeight = 841.89;

  final void Function(List<int> bytes) write;
  final int pageCount;
  final _offsets = <int>[];
  int _length = 0;
  int _pages = 0;

  void _add(List<int> bytes) {
    write(bytes);
    _length += bytes.length;
  }

  void _text(String text) => _add(latin1.encode(text));

  void _object(String dictionary, [List<int>? stream]) {
    _offsets.add(_length);
    _text('${_offsets.length} 0 obj\n$dictionary\n');
    if (stream != null) {
      _text('stream\n');
      _add(stream);
      _text('\nendstream\n');
    }
    _text('endobj\n');
  }

  /// FlateDecode로 압축한 RGB 그림 한 쪽
  void addPage(Uint8List deflatedRgb, int width, int height) {
    final id = 3 + _pages++ * 3;
    _object(
      '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 $_pageWidth $_pageHeight] '
      '/Resources << /XObject << /Im0 ${id + 2} 0 R >> >> /Contents ${id + 1} 0 R >>',
    );
    final content = latin1.encode('q $_pageWidth 0 0 $_pageHeight 0 0 cm /Im0 Do Q');
    _object('<< /Length ${content.length} >>', content);
    _object(
      '<< /Type /XObject /Subtype /Image /Width $width /Height $height /ColorSpace /DeviceRGB '
      '/BitsPerComponent 8 /Filter /FlateDecode /Length ${deflatedRgb.length} >>',
      deflatedRgb,
    );
  }

  void finish() {
    assert(_pages == pageCount);
    final xref = _length;
    _text('xref\n0 ${_offsets.length + 1}\n0000000000 65535 f \n');
    for (final offset in _offsets) {
      _text('${offset.toString().padLeft(10, '0')} 00000 n \n');
    }
    _text('trailer\n<< /Size ${_offsets.length + 1} /Root 1 0 R >>\nstartxref\n$xref\n%%EOF\n');
  }
}
