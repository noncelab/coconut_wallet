import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// 실제 글꼴 배치 테스트에서 한자·가나를 그리는 글꼴.
///
/// 앱 글꼴(Pretendard·SpaceGrotesk)에는 한자가 없어 기기가 자기 글꼴로 대신 그린다(iOS Hiragino Sans 등). 테스트 엔진은 그 대체가
/// 꺼져 있어, 글꼴을 올리지 않으면 서로 다른 한자가 모두 같은 빈 칸으로 그려진다. macOS의 Hiragino Sans를 올린다. 파일 이름이
/// 가타카나(`ヒラギノ角ゴシック W3.ttc`)이고 분해형(NFD)으로 저장돼 있어 이름 전체로는 찾지 않고 분해되지 않는 글자로 찾는다.
/// 이 파일이 없는 환경에서는 [hasCjkTestFont]가 false이고, 한자 경우를 건너뛴다.
const cjkTestFontFamily = 'CjkTestFont';

File? _hiraginoSans(String weight) {
  final directory = Directory('/System/Library/Fonts');
  if (!directory.existsSync()) return null;
  for (final entry in directory.listSync().whereType<File>()) {
    final name = entry.uri.pathSegments.last;
    if (name.contains('ラ') && name.contains('ノ') && name.contains('角') && name.endsWith(' $weight.ttc')) return entry;
  }
  return null;
}

/// 글꼴이 없는 CI를 흉내 낼 때 `--dart-define=NO_SYSTEM_TEST_FONTS=true`로 시스템 글꼴을 없는 것으로 친다.
const _noSystemTestFonts = bool.fromEnvironment('NO_SYSTEM_TEST_FONTS');

bool get hasCjkTestFont => !_noSystemTestFonts && _hiraginoSans('W3') != null;

/// `setUpAll`에서 부른다. 글꼴 파일이 없으면 아무것도 하지 않는다.
Future<void> loadCjkTestFont() async {
  if (!hasCjkTestFont) return;
  final loader = FontLoader(cjkTestFontFamily);
  for (final weight in ['W3', 'W6']) {
    final file = _hiraginoSans(weight);
    if (file != null) loader.addFont(Future.value(ByteData.sublistView(file.readAsBytesSync())));
  }
  await loader.load();
}

/// [style]로 그린 [a]와 [b]의 픽셀이 다른지. 대체 글꼴이 닿지 않으면 서로 다른 한자가 같은 빈 칸으로 그려져 같다.
Future<bool> glyphsDiffer(WidgetTester tester, TextStyle style, String a, String b) async {
  Future<Uint8List> draw(String text) async {
    final painter = TextPainter(text: TextSpan(text: text, style: style), textDirection: TextDirection.ltr)..layout();
    final recorder = ui.PictureRecorder();
    painter.paint(Canvas(recorder), Offset.zero);
    final image = await recorder.endRecording().toImage(painter.width.ceil() + 1, painter.height.ceil() + 1);
    final bytes = await image.toByteData();
    image.dispose();
    painter.dispose();
    return bytes!.buffer.asUint8List();
  }

  return (await tester.runAsync(() async => !listEquals(await draw(a), await draw(b))))!;
}
