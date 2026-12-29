import 'package:coconut_wallet/localization/strings.g.dart';

class ArkFeatureCopy {
  const ArkFeatureCopy({
    required this.title,
    required this.description,
    required this.author,
    required this.authorBio,
    required this.authorIntent,
    required this.whyItBelongs,
    required this.featureHelp,
    required this.tags,
    required this.subtitle,
    required this.screenshotCaptions,
    required this.creatorParagraphs,
    required this.companyParagraphs,
    required this.belief,
  });

  final String title;
  final String description;
  final String author;
  final String authorBio;
  final String authorIntent;
  final String whyItBelongs;
  final String featureHelp;
  final List<String> tags;
  final String subtitle;
  final List<String> screenshotCaptions;
  final List<String> creatorParagraphs;

  /// Bark Wallet 설정의 만든 사람 화면에 보이는 Second와 Bark 소개
  final List<String> companyParagraphs;
  final String belief;
}

class ArkFeatureCopySource {
  static ArkFeatureCopy get current {
    switch (LocaleSettings.currentLocale) {
      case AppLocale.ko:
        return _ko;
      case AppLocale.en:
        return _en;
      case AppLocale.de:
        return _de;
      case AppLocale.es:
        return _es;
      case AppLocale.ja:
        return _ja;
      case AppLocale.th:
        return _th;
      case AppLocale.id:
        return _id;
    }
  }

  static const ArkFeatureCopy _ko = ArkFeatureCopy(
    title: 'Bark Wallet',
    description:
        '코코넛 안의 셀프 커스터디 지갑에서 라이트닝과 아크로 주고받아요. 채널을 열거나 노드를 돌리지 않아도 돼요.\n키는 내가 갖고 있고, 아크 서버를 쓸 수 없을 때도 비트코인을 직접 온체인으로 옮길 수 있어요.\n\n주요 기능\n• 빠르고 수수료가 적은 라이트닝 결제\n• 다른 Bark Wallet 사용자와 수수료 없는 아크 결제\n• 라이트닝과 아크를 QR 코드 하나로\n• 코코넛 핫월렛과 쉽게 주고받기',
    author: 'Second',
    authorBio: 'Bark를 만드는 팀',
    authorIntent: '내 키를 직접 가진 사람도 수탁 없이, 채널 관리 없이 라이트닝과 아크 결제를 쓰게 하고 싶었어요.',
    whyItBelongs: '코코넛의 다른 기능처럼 Bark Wallet도 셀프 커스터디 방식이에요. 아크 서버가 멈춰도 서버 없이 비트코인을 온체인으로 옮길 수 있어요.',
    featureHelp: 'Bark Wallet을 추가하면 코코넛 홈 화면의 바로가기나 위젯으로 열 수 있어요.',
    tags: ['라이트닝', '아크', '바크월렛'],
    subtitle: '라이트닝과 아크 결제',
    screenshotCaptions: [
      '코코넛 안에서 라이트닝과 아크로 결제해요',
      '잔액과 최근 결제를 봐요',
      'QR 코드 하나로 라이트닝과 아크를 받아요',
      '코코넛 핫월렛에서 비트코인을 채워요',
      '라이트닝 인보이스와 아크 주소로 보내요',
      '아크 잔액이 어떻게 구성되는지 확인해요',
    ],
    companyParagraphs: [
      'Second는 아크 프로토콜을 비트코인만으로 구현한 오픈 소스 Bark를 만들어요.',
      'Bark를 쓰면 코코넛 같은 지갑 앱이 셀프 커스터디 잔액 하나로 라이트닝과 아크 결제를 쉽게 넣을 수 있어요.',
      'Bark Wallet이 연결하는 아크 서버도 Second가 운영해요. Bark에 대해 묻거나 개발 소식을 보려면 https://community.second.tech 커뮤니티를 찾아 주세요.',
    ],
    creatorParagraphs: [
      'Second는 비트코인 지갑 앱에 라이트닝과 아크 결제를 넣는 오픈 소스 소프트웨어 Bark를 만드는 팀이에요.',
      '2026년 BTC Prague에서 코코넛에 아크를 넣은 데모를 보여 드렸어요. 코코넛 사용자는 이미 키를 직접 갖고 있으니, 같은 앱에서 채널 관리 없이 라이트닝과 아크 결제도 쓸 수 있으면 했어요.',
      '그 뒤 Bark로 개념 증명을 만들었고, 코코넛 팀과 함께 다듬어 지금 오픈 스토어의 Bark Wallet이 되었어요.',
    ],
    belief: '라이트닝을 사용한다고 셀프 커스터디를 포기할 필요는 없어요.',
  );

  static const ArkFeatureCopy _en = ArkFeatureCopy(
    title: 'Bark Wallet',
    description:
        'Send and receive Lightning and Ark payments, in a self-custodial wallet inside Coconut. Bark makes payments simple, with no channels to open and no node to run.\nYou hold the keys, and you can move your bitcoin back on-chain yourself if the Ark server is ever unavailable.\n\nKey features\n• Fast, low-cost Lightning payments\n• Free Ark payments to other Bark Wallet users\n• One QR code for Lightning and Ark\n• Easily move bitcoin to and from your Coconut hot wallet',
    author: 'Second',
    authorBio: 'The team that builds Bark',
    authorIntent:
        'We wanted people who hold their own keys to have Lightning and Ark payments without giving up custody and without managing channels.',
    whyItBelongs:
        'Like the rest of Coconut, Bark Wallet is self-custodial, so if the Ark server is ever unavailable, you can still move your bitcoin back on-chain without it.',
    featureHelp: 'After you add Bark Wallet, open it from its shortcut or widget on the Coconut home screen.',
    tags: ['Lightning', 'Ark'],
    subtitle: 'Lightning and Ark payments',
    screenshotCaptions: [
      'Lightning and Ark payments inside Coconut',
      'Your balance and recent payments',
      'One QR code for Lightning and Ark',
      'Add bitcoin from a Coconut hot wallet',
      'Pay Lightning invoices and Ark addresses',
      'See exactly what makes up your Ark balance',
    ],
    companyParagraphs: [
      'Second builds Bark, an open-source, bitcoin-only implementation of the Ark protocol.',
      'Bark makes it simple for wallet apps such as Coconut to add Lightning and Ark payments from a single self-custodial balance.',
      'Second also runs the Ark server that Bark Wallet connects to. To ask questions or follow the development of Bark, join the community at https://community.second.tech .',
    ],
    creatorParagraphs: [
      'Second is the team behind Bark, open-source software that brings Lightning and Ark payments to bitcoin wallet apps.',
      'At BTC Prague 2026, we showed a demo of Ark in Coconut. Coconut users already hold their own keys, and we wanted them to have Lightning and Ark payments in the same app, with no channels to manage.',
      'We then built a proof of concept with Bark, and the Coconut team refined it with us into Bark Wallet, now in the Open Store.',
    ],
    belief: 'Holding your own keys should never mean giving up Lightning.',
  );

  static const ArkFeatureCopy _de = ArkFeatureCopy(
    title: 'Bark Wallet',
    description:
        'Sende und empfange Lightning- und Ark-Zahlungen mit einer selbstverwahrten Wallet in Coconut. Bark macht Zahlungen einfach: keine Kanäle öffnen, keinen Node betreiben.\nDu hältst die Schlüssel und kannst deine Bitcoin selbst zurück on-chain bringen, falls der Ark-Server einmal nicht erreichbar ist.\n\nFunktionen\n• Schnelle, günstige Lightning-Zahlungen\n• Kostenlose Ark-Zahlungen an andere Nutzer von Bark Wallet\n• Ein QR-Code für Lightning und Ark\n• Bitcoin einfach mit deiner Coconut Hot Wallet austauschen',
    author: 'Second',
    authorBio: 'Das Team hinter Bark',
    authorIntent:
        'Wer seine Schlüssel selbst hält, sollte Lightning- und Ark-Zahlungen nutzen können, ohne Verwahrung abzugeben und ohne Kanäle zu verwalten.',
    whyItBelongs:
        'Wie der Rest von Coconut ist Bark Wallet selbstverwahrend. Ist der Ark-Server einmal nicht erreichbar, bringst du deine Bitcoin trotzdem ohne ihn zurück on-chain.',
    featureHelp:
        'Nach dem Hinzufügen öffnest du Bark Wallet über die Verknüpfung oder das Widget auf dem Coconut-Startbildschirm.',
    tags: ['Lightning', 'Ark'],
    subtitle: 'Lightning- und Ark-Zahlungen',
    screenshotCaptions: [
      'Lightning- und Ark-Zahlungen in Coconut',
      'Guthaben und letzte Zahlungen',
      'Ein QR-Code für Lightning und Ark',
      'Bitcoin aus einer Coconut Hot Wallet aufladen',
      'Lightning-Rechnungen und Ark-Adressen bezahlen',
      'Sieh genau, woraus dein Ark-Guthaben besteht',
    ],
    companyParagraphs: [
      'Second entwickelt Bark, eine quelloffene, reine Bitcoin-Implementierung des Ark-Protokolls.',
      'Mit Bark können Wallet-Apps wie Coconut Lightning- und Ark-Zahlungen aus einem einzigen selbstverwahrten Guthaben einfach anbieten.',
      'Second betreibt auch den Ark-Server, mit dem sich Bark Wallet verbindet. Für Fragen oder Neuigkeiten zu Bark besuche die Community unter https://community.second.tech .',
    ],
    creatorParagraphs: [
      'Second ist das Team hinter Bark, quelloffener Software, die Lightning- und Ark-Zahlungen in Bitcoin-Wallet-Apps bringt.',
      'Auf der BTC Prague 2026 haben wir eine Demo von Ark in Coconut gezeigt. Coconut-Nutzer halten ihre Schlüssel bereits selbst, und wir wollten ihnen in derselben App Lightning- und Ark-Zahlungen ohne Kanalverwaltung geben.',
      'Danach haben wir mit Bark einen Proof of Concept gebaut, und das Coconut-Team hat ihn mit uns zu Bark Wallet verfeinert, jetzt im Open Store.',
    ],
    belief: 'Wer seine Schlüssel selbst hält, muss nicht auf Lightning verzichten.',
  );

  static const ArkFeatureCopy _es = ArkFeatureCopy(
    title: 'Bark Wallet',
    description:
        'Envía y recibe pagos Lightning y Ark con una billetera de autocustodia dentro de Coconut. Bark simplifica los pagos: sin canales que abrir ni nodo que mantener.\nTú tienes las claves y puedes devolver tu bitcoin on-chain por tu cuenta si el servidor Ark deja de estar disponible.\n\nFunciones\n• Pagos Lightning rápidos y baratos\n• Pagos Ark gratis a otros usuarios de Bark Wallet\n• Un solo código QR para Lightning y Ark\n• Mueve bitcoin fácilmente desde y hacia tu billetera caliente de Coconut',
    author: 'Second',
    authorBio: 'El equipo que crea Bark',
    authorIntent:
        'Queríamos que quien guarda sus propias claves tuviera pagos Lightning y Ark sin ceder la custodia y sin gestionar canales.',
    whyItBelongs:
        'Como el resto de Coconut, Bark Wallet es de autocustodia: si el servidor Ark deja de estar disponible, puedes devolver tu bitcoin on-chain sin él.',
    featureHelp:
        'Después de añadir Bark Wallet, ábrela desde su acceso directo o su widget en la pantalla de inicio de Coconut.',
    tags: ['Lightning', 'Ark'],
    subtitle: 'Pagos Lightning y Ark',
    screenshotCaptions: [
      'Pagos Lightning y Ark dentro de Coconut',
      'Tu saldo y tus pagos recientes',
      'Un solo código QR para Lightning y Ark',
      'Añade bitcoin desde una billetera caliente de Coconut',
      'Paga facturas Lightning y direcciones Ark',
      'Mira de qué se compone tu saldo Ark',
    ],
    companyParagraphs: [
      'Second crea Bark, una implementación de código abierto y solo bitcoin del protocolo Ark.',
      'Bark facilita que billeteras como Coconut añadan pagos Lightning y Ark desde un único saldo de autocustodia.',
      'Second también opera el servidor Ark al que se conecta Bark Wallet. Para hacer preguntas o seguir el desarrollo de Bark, únete a la comunidad en https://community.second.tech .',
    ],
    creatorParagraphs: [
      'Second es el equipo detrás de Bark, software de código abierto que lleva los pagos Lightning y Ark a las billeteras de bitcoin.',
      'En BTC Prague 2026 mostramos una demo de Ark en Coconut. Los usuarios de Coconut ya guardan sus propias claves, y queríamos que tuvieran pagos Lightning y Ark en la misma app, sin canales que gestionar.',
      'Después creamos una prueba de concepto con Bark, y el equipo de Coconut la pulió con nosotros hasta convertirla en Bark Wallet, ya en la Open Store.',
    ],
    belief: 'Guardar tus propias claves no debería significar renunciar a Lightning.',
  );

  static const ArkFeatureCopy _ja = ArkFeatureCopy(
    title: 'Bark Wallet',
    description:
        'Coconutの中のセルフカストディウォレットで、ライトニングとArkの支払いを送受信できます。Barkならチャネルを開く必要も、ノードを動かす必要もありません。\n鍵は自分で持ち、Arkサーバーが使えないときも自分でビットコインをオンチェーンに戻せます。\n\n主な機能\n• 速くて手数料の安いライトニング決済\n• ほかのBark Walletユーザーへの手数料無料のArk決済\n• ライトニングとArkを1つのQRコードで\n• Coconutのホットウォレットとかんたんにやり取り',
    author: 'Second',
    authorBio: 'Barkを開発するチーム',
    authorIntent: '自分で鍵を持つ人も、カストディを手放さず、チャネル管理もなしにライトニングとArkの決済を使えるようにしたいと考えました。',
    whyItBelongs: 'Coconutのほかの機能と同じく、Bark Walletもセルフカストディです。Arkサーバーが使えなくなっても、サーバーなしでビットコインをオンチェーンに戻せます。',
    featureHelp: 'Bark Walletを追加したら、Coconutのホーム画面のショートカットやウィジェットから開けます。',
    tags: ['ライトニング', 'Ark'],
    subtitle: 'ライトニングとArkの決済',
    screenshotCaptions: [
      'Coconutの中でライトニングとArkの決済',
      '残高と最近の支払い',
      '1つのQRコードでライトニングとArk',
      'Coconutのホットウォレットから入金',
      'ライトニングのインボイスとArkアドレスに支払い',
      'Ark残高の中身を確認',
    ],
    companyParagraphs: [
      'Secondは、Arkプロトコルをビットコインだけで実装したオープンソースのBarkを開発しています。',
      'Barkを使えば、Coconutのようなウォレットアプリが1つのセルフカストディ残高でライトニングとArkの決済をかんたんに追加できます。',
      'Bark Walletが接続するArkサーバーもSecondが運営しています。Barkについての質問や開発の最新情報は、https://community.second.tech のコミュニティへどうぞ。',
    ],
    creatorParagraphs: [
      'Secondは、ビットコインウォレットアプリにライトニングとArkの決済を届けるオープンソースソフトウェアBarkを開発するチームです。',
      '2026年のBTC Pragueで、CoconutにArkを組み込んだデモをお見せしました。Coconutのユーザーはすでに自分で鍵を持っているので、同じアプリでチャネル管理なしにライトニングとArkの決済も使えるようにしたいと考えました。',
      'その後Barkで概念実証を作り、Coconutチームと一緒に磨き上げて、いまオープンストアにあるBark Walletになりました。',
    ],
    belief: '自分で鍵を持つことが、ライトニングをあきらめることであってはいけません。',
  );

  static const ArkFeatureCopy _th = ArkFeatureCopy(
    title: 'Bark Wallet',
    description:
        'ใช้กระเป๋าใน Coconut รับส่งเงินผ่าน Lightning และ Ark โดยคุณดูแลสินทรัพย์ด้วยตนเอง ไม่ต้องเปิดช่องทาง Lightning หรือรันโหนด\nคุณเก็บคีย์ไว้เอง แม้เซิร์ฟเวอร์ Ark จะใช้งานไม่ได้ คุณก็ยังโอนบิตคอยน์กลับมาแบบออนเชนได้ด้วยตนเอง\n\nฟังก์ชันหลัก\n• ชำระเงินผ่าน Lightning ได้รวดเร็วและมีค่าธรรมเนียมต่ำ\n• ชำระเงินผ่าน Ark กับผู้ใช้ Bark Wallet คนอื่นโดยไม่มีค่าธรรมเนียม\n• ใช้ QR เดียวสำหรับทั้ง Lightning และ Ark\n• รับส่งบิตคอยน์กับกระเป๋าร้อนของ Coconut ได้ง่าย ๆ',
    author: 'Second',
    authorBio: 'ทีมผู้พัฒนา Bark',
    authorIntent:
        'เราอยากให้คนที่เก็บคีย์ไว้เองชำระเงินผ่าน Lightning และ Ark ได้โดยไม่ต้องฝากบิตคอยน์ให้ใครดูแลและไม่ต้องจัดการช่องทาง Lightning เอง',
    whyItBelongs:
        'คุณดูแลสินทรัพย์ด้วยตนเองใน Bark Wallet ได้เช่นเดียวกับฟังก์ชันอื่นของ Coconut แม้เซิร์ฟเวอร์ Ark จะหยุดทำงาน คุณก็โอนบิตคอยน์กลับมาแบบออนเชนได้โดยไม่ต้องใช้เซิร์ฟเวอร์',
    featureHelp: 'เมื่อเพิ่ม Bark Wallet แล้ว คุณเปิดได้จากทางลัดหรือวิดเจ็ตบนหน้าหลักของ Coconut',
    tags: ['Lightning', 'Ark'],
    subtitle: 'ชำระเงินผ่าน Lightning และ Ark',
    screenshotCaptions: [
      'ชำระเงินผ่าน Lightning และ Ark ใน Coconut',
      'ดูยอดคงเหลือและการชำระเงินล่าสุด',
      'รับเงินผ่าน Lightning และ Ark ด้วย QR เดียว',
      'เติมบิตคอยน์จากกระเป๋าร้อนของ Coconut',
      'ส่งเงินได้ทั้งตามอินวอยซ์ Lightning และไปยังที่อยู่ Ark',
      'ดูว่ายอดคงเหลือใน Ark ของคุณประกอบด้วยอะไรบ้าง',
    ],
    companyParagraphs: [
      'Second พัฒนา Bark ซอฟต์แวร์โอเพนซอร์สที่นำโปรโตคอล Ark มาใช้กับบิตคอยน์เท่านั้น',
      'ด้วย Bark แอปกระเป๋าเงินอย่าง Coconut สามารถเพิ่มการชำระเงินผ่าน Lightning และ Ark ได้ง่าย โดยใช้ยอดคงเหลือเดียวที่ผู้ใช้ดูแลด้วยตนเอง',
      'Second ยังเป็นผู้ดูแลเซิร์ฟเวอร์ Ark ที่ Bark Wallet เชื่อมต่อด้วย หากมีคำถามเกี่ยวกับ Bark หรือต้องการติดตามข่าวการพัฒนา พบกับชุมชนได้ที่ https://community.second.tech',
    ],
    creatorParagraphs: [
      'Second คือทีมที่พัฒนา Bark ซอฟต์แวร์โอเพนซอร์สที่ช่วยให้แอปกระเป๋าบิตคอยน์รองรับการชำระเงินผ่าน Lightning และ Ark',
      'ที่งาน BTC Prague ปี 2026 เราสาธิตการใช้ Ark ใน Coconut ผู้ใช้ Coconut เก็บคีย์ไว้เองอยู่แล้ว เราจึงอยากให้พวกเขาชำระเงินผ่าน Lightning และ Ark ในแอปเดียวกันได้โดยไม่ต้องจัดการช่องทาง Lightning',
      'จากนั้นเราสร้างต้นแบบด้วย Bark เพื่อทดสอบแนวคิด แล้วร่วมกับทีม Coconut ปรับปรุงจนเป็น Bark Wallet ที่อยู่ใน Open Store วันนี้',
    ],
    belief: 'คุณไม่จำเป็นต้องเลิกดูแลสินทรัพย์ด้วยตนเองเพื่อใช้ Lightning',
  );

  static const ArkFeatureCopy _id = ArkFeatureCopy(
    title: 'Bark Wallet',
    description:
        'Kirim dan terima pembayaran lewat Lightning dan Ark dengan dompet self-custody di Coconut. Anda tidak perlu membuka kanal atau menjalankan node.\nAnda memegang kunci sendiri. Jika server Ark tidak tersedia, Anda tetap bisa menarik sendiri bitcoin Anda secara on-chain.\n\nFitur utama\n• Pembayaran Lightning yang cepat dan berbiaya rendah\n• Pembayaran Ark tanpa biaya antarpengguna Bark Wallet\n• Satu kode QR untuk Lightning dan Ark\n• Mudah memindahkan bitcoin dari dan ke hot wallet Coconut',
    author: 'Second',
    authorBio: 'Tim yang mengembangkan Bark',
    authorIntent:
        'Kami ingin orang yang memegang kunci sendiri bisa membayar lewat Lightning dan Ark tanpa harus menitipkan bitcoin atau mengelola kanal.',
    whyItBelongs:
        'Seperti fitur Coconut lainnya, Bark Wallet menggunakan self-custody. Jika server Ark berhenti berfungsi, Anda tetap bisa menarik bitcoin Anda secara on-chain tanpa bantuan server.',
    featureHelp: 'Setelah Bark Wallet ditambahkan, Anda bisa membukanya lewat pintasan atau widget di beranda Coconut.',
    tags: ['Lightning', 'Ark'],
    subtitle: 'Pembayaran Lightning dan Ark',
    screenshotCaptions: [
      'Bayar lewat Lightning dan Ark di Coconut',
      'Lihat saldo dan pembayaran terbaru',
      'Terima pembayaran Lightning dan Ark dengan satu kode QR',
      'Isi saldo dengan bitcoin dari hot wallet Coconut',
      'Bayar invoice Lightning dan kirim ke alamat Ark',
      'Lihat rincian saldo Ark Anda',
    ],
    companyParagraphs: [
      'Second mengembangkan Bark, implementasi sumber terbuka khusus Bitcoin dari protokol Ark.',
      'Dengan Bark, aplikasi dompet seperti Coconut bisa dengan mudah menambahkan pembayaran Lightning dan Ark dari satu saldo self-custody.',
      'Second juga mengoperasikan server Ark yang digunakan Bark Wallet. Kunjungi komunitas di https://community.second.tech untuk bertanya tentang Bark atau mengikuti perkembangannya.',
    ],
    creatorParagraphs: [
      'Second adalah tim yang mengembangkan Bark, perangkat lunak sumber terbuka untuk menambahkan pembayaran Lightning dan Ark ke aplikasi dompet Bitcoin.',
      'Di BTC Prague 2026, kami menunjukkan demo Ark di Coconut. Pengguna Coconut sudah memegang kunci sendiri. Kami ingin mereka juga bisa membayar lewat Lightning dan Ark di aplikasi yang sama tanpa perlu mengelola kanal.',
      'Kami lalu membuat bukti konsep dengan Bark. Bersama tim Coconut, kami menyempurnakannya menjadi Bark Wallet yang kini tersedia di Open Store.',
    ],
    belief: 'Anda tidak perlu menyerahkan kunci Anda untuk menggunakan Lightning.',
  );
}
