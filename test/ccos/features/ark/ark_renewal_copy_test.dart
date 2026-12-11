import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final (locale, setting, request, dayBefore, intro, reminders) in [
    (
      AppLocale.ko,
      "자동 갱신이 켜져",
      "갱신을 요청",
      "만료 하루 전부터",
      "**Bark Wallet에서는 이 부분을 직접 챙기지 않아도 돼요.** ",
      " 갱신 시점을 놓치지 않도록 만료 하루 전부터 세 번 알림을 보내 드려요. 이 알림은 서버에서 보내는 푸시 알림이 아니라 기기 안에 예약해 둔 알림이라, 지갑 정보가 외부로 전송되지 않아요. 알림이 오면 앱을 한 번 열어 주세요.",
    ),
    (
      AppLocale.en,
      "with auto-renew on",
      "requests renewal",
      "a day before expiry",
      "**Bark Wallet takes care of this for you.** ",
      " You'll also get three reminders starting a day before expiry so you don't miss it. The reminder is scheduled on your device, not pushed from a server, so no wallet information leaves your device. When it arrives, just open the app once.",
    ),
    (
      AppLocale.ja,
      "自動更新がオン",
      "更新を依頼",
      "期限の約1日前から",
      "**Bark Walletでは、自分で管理する必要はありません。**",
      "更新を逃さないよう、期限の約1日前から3回通知をお送りします。この通知はサーバーからのプッシュ通知ではなく端末内で予約した通知なので、ウォレット情報が外部に送られることはありません。通知が届いたら、アプリを一度開いてください。",
    ),
    (
      AppLocale.es,
      "con la renovación automática activada",
      "solicita la renovación",
      "un día antes del vencimiento",
      "**En Bark Wallet no tienes que ocuparte de esto.** ",
      " También te avisamos tres veces desde un día antes de la fecha límite para que no se te pase. El aviso se programa en tu dispositivo y no es una notificación push de un servidor, así que ningún dato de la billetera sale del dispositivo. Cuando llegue, abre la app una vez.",
    ),
    (
      AppLocale.de,
      "ist die automatische erneuerung an",
      "um Erneuerung",
      "einem Tag vor Ablauf",
      "**In Bark Wallet musst du dich darum nicht selbst kümmern.** ",
      " Ab etwa einem Tag vor Ablauf bekommst du außerdem drei Erinnerungen. Sie wird auf deinem Gerät geplant und nicht von einem Server gesendet, daher verlassen keine Wallet-Daten dein Gerät. Öffne die App einfach einmal, wenn sie kommt.",
    ),
    (
      AppLocale.th,
      "หากเปิดการต่ออายุอัตโนมัติไว้",
      "ขอต่ออายุ",
      "หนึ่งวันก่อนหมดอายุ",
      "**Bark Wallet ช่วยดูแลเรื่องนี้ให้คุณ** ",
      " เพื่อไม่ให้พลาดการต่ออายุ แอปจะแจ้งเตือนสามครั้ง เริ่มตั้งแต่หนึ่งวันก่อนหมดอายุ อุปกรณ์ของคุณตั้งเวลาแจ้งเตือนไว้เองโดยไม่ต้องรับการแจ้งเตือนแบบพุชจากเซิร์ฟเวอร์ ข้อมูลกระเป๋าจึงไม่ถูกส่งออกไป เมื่อได้รับแจ้งเตือน ให้เปิดแอปหนึ่งครั้ง",
    ),
    (
      AppLocale.id,
      "jika perpanjangan otomatis aktif",
      "meminta perpanjangan",
      "sehari sebelum masa berlaku habis",
      "**Di Bark Wallet, Anda tidak perlu mengurusnya sendiri.** ",
      " Mulai sehari sebelum masa berlaku habis, Anda akan mendapat tiga pengingat agar tidak terlambat memperpanjangnya. Pengingat ini dijadwalkan di perangkat Anda, bukan dikirim oleh server sebagai notifikasi push. Tidak ada informasi dompet yang dikirim ke luar perangkat untuk pengingat ini. Saat pengingat muncul, buka aplikasi sekali.",
    ),
  ]) {
    test('${locale.name} explains when the app requests renewal and preserves the reminder instructions', () {
      LocaleSettings.setLocaleSync(locale);
      final copy = t.ark_wallet;
      for (final line in [copy.vtxo_about, copy.about_fill_2, copy.about_expiry_3]) {
        expect(line.toLowerCase(), isNot(contains(setting)));
        expect(line, contains(dayBefore));
      }
      expect(copy.vtxo_about, contains(request));
      expect(copy.about_fill_2, contains(request));
      expect(copy.about_expiry_3, startsWith(intro));
      expect(copy.about_expiry_3, endsWith(reminders));
    });
  }
}
