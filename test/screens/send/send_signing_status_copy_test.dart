import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:flutter_test/flutter_test.dart';

// 보내기 화면(send_screen)과 보내기 확인 화면(send_confirm_screen)은 서명 상태 문구를 강조어로 나눠(split) 강조어만 색을 바꾼다.
// 강조어가 문구에 없으면 문구 뒤에 강조어가 한 번 더 붙어 나온다. 모든 언어에서 강조어는 문구에 정확히 한 번 있어야 한다
void main() {
  tearDown(() => LocaleSettings.setLocaleSync(AppLocale.ko));

  for (final locale in AppLocale.values) {
    test('${locale.languageCode}: signing status texts contain their emphasis exactly once', () {
      LocaleSettings.setLocaleSync(locale);
      final strings = t.send_confirm_screen;
      for (final (text, emphasis) in [
        (strings.authentication_required, strings.authentication_emphasis),
        (strings.signing_in_progress, strings.signing_emphasis),
      ]) {
        expect(emphasis, isNotEmpty);
        expect(text.split(emphasis), hasLength(2), reason: '"$text" / "$emphasis"');
      }
    });
  }
}
