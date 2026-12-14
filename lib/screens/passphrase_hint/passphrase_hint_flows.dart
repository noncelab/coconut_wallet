import 'package:coconut_design_system/coconut_design_system.dart'
    hide CoconutAppBar, CoconutPopup, CoconutTextField, CoconutToast, CoconutUnderlinedButton;
import 'package:coconut_lib/coconut_lib.dart';
import 'package:coconut_wallet/constants/app_info.dart';
import 'package:coconut_wallet/constants/icon_path.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/app/router/route_args.dart';
import 'package:coconut_wallet/enums/wallet_enums.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/model/wallet/watch_only_wallet.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/screens/home/wallet_add/air-gapped/airgap_wallet_add_scanner_screen.dart';
import 'package:coconut_wallet/screens/home/wallet_add/connected/bitbox02_connect_screen.dart';
import 'package:coconut_wallet/screens/home/wallet_add/connected/trezor_ble_connect_screen.dart';
import 'package:coconut_wallet/screens/home/wallet_add/connected/trezor_transport_select_screen.dart';
import 'package:coconut_wallet/screens/home/wallet_add/connected/trezor_usb_connect_screen.dart';
import 'package:coconut_wallet/screens/home/wallet_add/wallet_add_actions.dart';
import 'package:coconut_wallet/services/hardware_wallet/trezor_device.dart';
import 'package:coconut_wallet/utils/wallet_sync_result_util.dart';
import 'package:coconut_wallet/widgets/common/overlays/custom_loading_overlay.dart';
import 'package:coconut_wallet/screens/premium/premium_paywall_screen.dart';
import 'package:coconut_wallet/services/passphrase_hint/passphrase_hint_crypto.dart';
import 'package:coconut_wallet/services/passphrase_hint/passphrase_hint_service.dart';
import 'package:coconut_wallet/services/premium/entitlement_service.dart';
import 'package:coconut_wallet/services/wallet_add_service.dart';
import 'package:coconut_wallet/ui/coconut/coconut_app_bar.dart';
import 'package:coconut_wallet/ui/coconut/coconut_overlays.dart';
import 'package:coconut_wallet/ui/coconut/coconut_text_field.dart';
import 'package:coconut_wallet/ui/coconut/coconut_underlined_button.dart';
import 'package:coconut_wallet/utils/mfp_format.dart';
import 'package:coconut_wallet/widgets/common/buttons/fixed_bottom_button.dart';
import 'package:coconut_wallet/widgets/common/buttons/shrink_animation_button.dart';
import 'package:coconut_wallet/widgets/features/safety/safety_common_widgets.dart';
import 'package:flutter/cupertino.dart' show CupertinoPageRoute;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:in_app_review/in_app_review.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:shimmer/shimmer.dart';

part 'passphrase_hint_save.dart';
part 'passphrase_hint_found.dart';
part 'passphrase_hint_scan.dart';
part 'passphrase_hint_widgets.dart';

/// 지갑 정보 화면은 이 진입점만 부른다. 테스트에서는 [instance]를 바꿔 끼울 수 있다.
class PassphraseHintFlows {
  const PassphraseHintFlows();

  static PassphraseHintFlows instance = const PassphraseHintFlows();

  /// 조회 결과가 분석 기록에 남지 않도록 팝업까지 같은 이름을 쓴다.
  static const String routeName = '/passphrase-hint';

  /// 기기에서 지갑을 읽기만 한다(스캔 또는 연결). 지갑 목록에 넣지 않는다. 테스트에서 바꿔 끼운다.
  /// [base]는 열쇠만 만들 기본 지갑을 읽는다는 뜻이다. 이때는 쓰지 않을 마스터 핑거프린트를 묻지 않는다
  static Future<WatchOnlyWallet?> Function(BuildContext context, WalletImportSource source, {required bool base})
  readWallet = _readFromDevice;

  /// 힌트 보관 행을 둘 수 있는 지갑인지. 계정 키가 분명한 보기 전용 싱글시그만
  static bool canSave(WalletItemBase wallet) {
    final base = wallet.walletBase;
    return !wallet.hasLocalKey &&
        base is SingleSignatureWalletBase &&
        _accountPath(base, legacyUr: _legacyUr(wallet)) != null;
  }

  /// 힌트 찾기 행을 둘 수 있는 지갑인지. 그 보기 전용 지갑이 기본 지갑(B) 노릇을 한다
  static bool canFind(WalletItemBase wallet) {
    final base = wallet.walletBase;
    return !wallet.hasLocalKey && base is SingleSignatureWalletBase && _isBase(base, legacyUr: _legacyUr(wallet));
  }

  // 서버 응답을 기다리는 동안 같은 화면에서 연속으로 누른 요청은 한 번만 처리한다.
  static final _busy = Expando<bool>();

  Future<void> _enter(
    BuildContext context,
    Future<void> Function(PassphraseHintService) run, {
    bool Function()? stillValid,
    VoidCallback? onSettled,
  }) async {
    final service = context.read<PassphraseHintService?>();
    if (service == null || _busy[context] == true || !_current(context)) return;
    _busy[context] = true;
    try {
      await run(service);
    } catch (_) {
      onSettled?.call();
      if (context.mounted && _current(context) && stillValid?.call() != false) await _unavailable(context);
    } finally {
      _busy[context] = null;
    }
  }

  Future<void> openSave(BuildContext context, {required WalletItemBase wallet}) => _enter(context, (service) async {
    final base = wallet.walletBase;
    if (wallet.hasLocalKey || base is! SingleSignatureWalletBase) return;
    final path = _accountPath(base, legacyUr: _legacyUr(wallet));
    if (path == null) return;
    final account = _Account(wallet, service, path: path);
    final copy = await service.load(wallet.id, protectedKey: account.protectedKey);
    if (!context.mounted || !_current(context)) return;
    if (copy != null) {
      // 사본이 있으면 기기 없이 바로 관리 화면이다
      await _push<void>(context, _Vault(account: account, copy: copy));
    } else {
      await (await _push<Future<void>>(context, _BaseLink(account: account)));
    }
  });

  /// [stillValid]가 false가 되면(지갑을 지우는 중 등) 늦게 온 결과로 화면이나 팝업을 띄우지 않는다.
  /// [onSettled]는 기다림이 끝나 팝업이나 화면을 띄우기 바로 전에 부른다. 부른 화면이 진행 문구를 먼저 내린다
  Future<void> openFind(
    BuildContext context, {
    required WalletItemBase wallet,
    bool Function()? stillValid,
    VoidCallback? onSettled,
  }) => _enter(context, stillValid: stillValid, onSettled: onSettled, (service) async {
    final base = wallet.walletBase;
    // 그 지갑을 기본 지갑으로 보고 찾는다. 답은 기기에서 읽어 확인한다
    if (wallet.hasLocalKey || base is! SingleSignatureWalletBase || !_isBase(base, legacyUr: _legacyUr(wallet))) return;
    final key = PassphraseHintCrypto.accountKey(base.keyStore.extendedPublicKey);
    final keys = service.keysFor(key);
    _wipe(key);
    await _lookup(
      context,
      service,
      keys,
      source: wallet.walletImportSource,
      stillValid: stillValid,
      onSettled: onSettled,
    );
  });
}

class _Account {
  /// [path]는 앱이 그 보기 전용 지갑에 쓰는 계정 경로다
  _Account(WalletItemBase wallet, this.service, {required this.path})
    : id = wallet.id,
      source = wallet.walletImportSource,
      protectedKey = PassphraseHintCrypto.accountKey(
        (wallet.walletBase as SingleSignatureWalletBase).keyStore.extendedPublicKey,
      );

  final PassphraseHintService service;
  final int id;
  final WalletImportSource source;
  final List<int> path;
  // 화면을 닫아도 대기열의 prepare가 지갑 xpub에서 복사한 이 값을 사용한다.
  final Uint8List protectedKey;

  Future<HintSaveResult> create(PassphraseHintKeys keys, String hint) async {
    try {
      return await service.create(walletId: id, keys: keys, protectedKey: protectedKey, hint: hint, path: path);
    } catch (_) {
      return const HintSaveFailed();
    }
  }
}

List<int> get _basePath => PassphraseHintService.pathOf(WalletUtility.getDerivationPath(AddressType.p2wpkh, 0));

void _wipe(Uint8List? bytes) => bytes?.fillRange(0, bytes.length, 0);
