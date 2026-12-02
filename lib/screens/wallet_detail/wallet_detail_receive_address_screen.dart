import 'dart:async';
import 'package:coconut_wallet/app/router/app_route_names.dart';
import 'package:coconut_wallet/app/router/route_args.dart';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:coconut_design_system/coconut_design_system.dart' hide CoconutAppBar;
import 'package:coconut_wallet/analytics/analytics_screen_names.dart';
import 'package:coconut_wallet/ui/coconut/coconut_app_bar.dart';
import 'package:coconut_wallet/app_guard.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/node/wallet_update_info.dart';
import 'package:coconut_wallet/providers/node_provider/node_provider.dart';
import 'package:coconut_wallet/utils/logger.dart';
import 'package:coconut_wallet/model/wallet/wallet_address.dart';
import 'package:coconut_wallet/model/wallet/wallet_item_base.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/screens/send/select_wallet_bottom_sheet.dart';
import 'package:coconut_wallet/screens/payjoin/payjoin_vault_sign_screen.dart';
import 'package:coconut_wallet/screens/send/hot_wallet_passphrase_input_sheet.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_psbt.dart' show finalizeDeviceSignedPsbt;
import 'package:coconut_wallet/services/payjoin/payjoin_receiver.dart' show payjoinUriWithAmount;
import 'package:coconut_wallet/providers/connectivity_provider.dart';
import 'package:coconut_wallet/providers/view_model/wallet_detail/payjoin_receive_view_model.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_session_manager.dart';
import 'package:coconut_wallet/utils/address_util.dart';
import 'package:coconut_wallet/widgets/features/payjoin/payjoin_receive_status.dart';
import 'package:coconut_wallet/widgets/features/qr/input_and_share_overlay.dart';
import 'package:coconut_wallet/widgets/common/buttons/shrink_animation_button.dart';
import 'package:coconut_wallet/widgets/common/icon/coconut_logo_icon.dart';
import 'package:coconut_wallet/screens/common/bip21_amount_bottom_sheet.dart';
import 'package:coconut_wallet/constants/icon_path.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:coconut_wallet/widgets/features/qr/qrcode_info.dart';
import 'package:flutter/rendering.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

class ReceiveAddressScreen extends StatefulWidget {
  final int id;

  const ReceiveAddressScreen({super.key, required this.id});

  @override
  State<ReceiveAddressScreen> createState() => _ReceiveAddressScreenState();
}

class _ReceiveAddressScreenState extends State<ReceiveAddressScreen> {
  WalletItemBase? _selectedWalletItem;
  WalletAddress? _receiveAddress;
  int? _enteredReceiveAmountSats;
  late int _walletCount;
  StreamSubscription<WalletUpdateInfo>? _walletStateSubscription;
  final GlobalKey _qrCaptureKey = GlobalKey();
  final GlobalKey _shareButtonKey = GlobalKey();

  String get derivationPath {
    if (_receiveAddress == null) return "";
    return _receiveAddress!.derivationPath;
  }

  String get receiveAddressIndex {
    if (_receiveAddress == null) return "";
    return _receiveAddress!.derivationPath.split('/').last;
  }

  String get receiveAddress {
    if (_receiveAddress == null) return "";
    return _receiveAddress!.address;
  }

  String get qrData {
    if (_receiveAddress == null) return '';
    final pjUri = _payjoin?.pjUri;
    if (pjUri != null) return payjoinUriWithAmount(pjUri, _enteredReceiveAmountSats);
    if (_enteredReceiveAmountSats == null) return _receiveAddress!.address;
    return buildBip21UriFromWalletAddress(_receiveAddress!, amount: _enteredReceiveAmountSats);
  }

  PayjoinReceiveViewModel? _payjoin;

  /// 보낸 사람의 거래에 서명받아 세션에 넘긴다
  Future<void> _signPayjoin(PayjoinReceiveViewModel payjoin) async {
    final psbtToSign = payjoin.psbtToSign;
    if (psbtToSign == null) return;
    if (payjoin.isSigning) return;
    if (payjoin.signsWithPassphrase) {
      await _signPayjoinWithPassphrase(payjoin);
      return;
    }
    final signed = await Navigator.push<String>(
      context,
      MaterialPageRoute(
        builder:
            (_) => PayjoinVaultSignScreen(
              psbtBase64: psbtToSign,
              instruction: t.payjoin.vault_sign_receive(name: _selectedWalletItem!.name),
              accept: (answer) => finalizeDeviceSignedPsbt(answer, shownPsbtBase64: psbtToSign),
            ),
      ),
    );
    if (signed == null) return;
    await _runPayjoinSigning(payjoin, () => payjoin.submitSigned(signed));
  }

  Future<void> _runPayjoinSigning(PayjoinReceiveViewModel payjoin, Future<void> Function() sign) async {
    try {
      await payjoin.runSigning(sign);
    } catch (e) {
      Logger.error('Payjoin receive signing failed: $e');
      if (!mounted) return;
      CoconutToast.showToast(
        context: context,
        isVisibleIcon: true,
        iconPath: CommonStateIconPath.triangleWarning,
        text: t.send_confirm_screen.signing_failed_title,
        level: CoconutToastLevel.warning,
      );
    }
  }

  Future<void> _signPayjoinWithPassphrase(PayjoinReceiveViewModel payjoin) async {
    final passphrase = await promptHotWalletPassphrase(
      context,
      screenName: AnalyticsScreenNames.payjoinPassphraseSheet,
      validate: payjoin.validatePassphrase,
    );
    if (passphrase == null) return;
    try {
      await _runPayjoinSigning(
        payjoin,
        () => AppGuard.runWithoutPrivacyScreen(() => payjoin.signWithPassphrase(passphrase)),
      );
    } finally {
      passphrase.fillRange(0, passphrase.length, 0);
    }
  }

  /// 이미 받은 주소는 다시 보여 주지 않는다
  void _moveToNextAddress(PayjoinReceiveViewModel payjoin) {
    final next = context.read<WalletProvider>().getReceiveAddress(selectedWalletId);
    if (next.address == receiveAddress) return;
    final toast = switch (payjoin.phase) {
      PayjoinReceivePhase.done => t.payjoin.receive.done,
      PayjoinReceivePhase.fallback => t.payjoin.receive.fallback,
      _ => null,
    };
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (toast != null) {
        CoconutToast.showToast(
          context: context,
          isVisibleIcon: true,
          iconPath: CommonStateIconPath.circleInfo,
          text: toast,
        );
      }
      setState(() => _receiveAddress = next);
      payjoin.attach(_selectedWalletItem!, next.address);
    });
  }

  Widget _buildPayjoinHeader(PayjoinReceiveViewModel payjoin) {
    final colors = context.coconutColors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CoconutSegmentedControl(
            key: const ValueKey('receive-qr-tab'),
            selectedColor: colors.segmentedControlSelected,
            segmentedControlContainerColor: colors.segmentedControlBackground,
            selectedTextColor: colors.segmentedControlSelectedText,
            unselectedTextColor: colors.segmentedControlUnselectedText,
            isSelected: [for (final tab in ReceiveQrTab.values) tab == payjoin.tab],
            onPressed: (index) => payjoin.selectTab(ReceiveQrTab.values[index]),
            children: [Text(t.payjoin.receive.tab_standard), Text(t.payjoin.receive.tab_payjoin)],
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 240),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child:
                payjoin.showsPayjoin
                    ? TweenAnimationBuilder<double>(
                      key: const ValueKey('payjoin-status-enter'),
                      tween: Tween(begin: 0, end: 1),
                      duration: const Duration(milliseconds: 240),
                      curve: Curves.easeOutCubic,
                      builder:
                          (context, value, child) => Opacity(
                            opacity: value,
                            child: Transform.translate(offset: Offset(0, -8 * (1 - value)), child: child),
                          ),
                      child: Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: PayjoinReceiveStatusPanel(
                          phase: payjoin.phase,
                          signWaited: payjoin.signWaited,
                          signing: payjoin.isSigning,
                          onSign: () => _signPayjoin(payjoin),
                          onRetry: payjoin.retry,
                          onStop: payjoin.stop,
                        ),
                      ),
                    )
                    : const SizedBox(width: double.infinity),
          ),
        ],
      ),
    );
  }

  int get selectedWalletId => _selectedWalletItem != null ? _selectedWalletItem!.id : -1;

  @override
  void initState() {
    super.initState();
    if (widget.id == -1) return;
    AppGuard.disablePrivacyScreen();

    final walletProvider = context.read<WalletProvider>();
    _selectedWalletItem = walletProvider.walletItemList.where((e) => e.id == widget.id).first;
    _receiveAddress = walletProvider.getReceiveAddress(_selectedWalletItem!.id);
    _walletCount = walletProvider.walletItemList.length;
    _payjoin = PayjoinReceiveViewModel(
      sessions: context.read<PayjoinSessionManager>(),
      wallets: walletProvider,
      connectivity: context.read<ConnectivityProvider>(),
    );
    _payjoin!.addListener(_onPayjoinChanged);
    if (_receiveAddress != null) _payjoin!.attach(_selectedWalletItem!, receiveAddress);
    _watchWalletState();
  }

  /// 받은 거래가 동기화되면 다음 주소로 넘어가도록 다시 그린다
  void _watchWalletState() {
    _walletStateSubscription?.cancel();
    _walletStateSubscription = context.read<NodeProvider>().getWalletStateStream(selectedWalletId).listen((_) {
      if (mounted) setState(() {});
    });
  }

  bool _wasQrPending = false;

  void _onPayjoinChanged() {
    final pending = _payjoin?.isQrPending ?? false;
    if (pending == _wasQrPending || !mounted) return;
    setState(() => _wasQrPending = pending);
  }

  @override
  void dispose() {
    _walletStateSubscription?.cancel();
    _payjoin?.removeListener(_onPayjoinChanged);
    _payjoin?.dispose();
    AppGuard.enablePrivacyScreen();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.coconutColors.background,
      resizeToAvoidBottomInset: false,
      appBar: CoconutAppBar.build(
        title: t.receive,
        customTitle: Column(
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  _selectedWalletItem?.name ?? t.send_screen.select_wallet,
                  style: CoconutTypography.body1_16.setColor(context.coconutColors.primaryText),
                ),
                if (_walletCount > 1) ...[
                  CoconutLayout.spacing_50w,
                  Icon(Icons.keyboard_arrow_down_sharp, color: context.coconutColors.iconPrimary, size: 16),
                ],
              ],
            ),
          ],
        ),
        onTitlePressed: _onAppBarTitlePressed,
        context: context,
        isBottom: true,
        actionButtonList: [
          _walletCount > 1 ? const SizedBox(width: 24, height: 24) : const SizedBox(width: 48, height: 48),
        ],
        onBackPressed: () {
          Navigator.of(context).pop();
        },
      ),
      body:
          _selectedWalletItem != null
              ? InputAndShareOverlay(
                actionsEnabled: !(_payjoin?.isQrPending ?? false),
                shareButtonKey: _shareButtonKey,
                onEnterAmountTap: () async {
                  final preferenceProvider = context.read<PreferenceProvider>();
                  final result = await Bip21AmountBottomSheet.show(
                    context: context,
                    currentUnit: preferenceProvider.currentUnit,
                    initialAmountSats: _enteredReceiveAmountSats,
                    screenName: AnalyticsScreenNames.receiveAddressSetAmountSheet,
                  );
                  if (!mounted || result == null || !result.didEdit) return;
                  setState(() {
                    _enteredReceiveAmountSats = result.amountInSats;
                  });
                },
                onShareTap: () async {
                  try {
                    final RenderRepaintBoundary boundary =
                        _qrCaptureKey.currentContext!.findRenderObject() as RenderRepaintBoundary;

                    final ui.Image image = await boundary.toImage(pixelRatio: 3.0);
                    final ByteData? byteData = await image.toByteData(format: ui.ImageByteFormat.png);
                    final Uint8List pngBytes = byteData!.buffer.asUint8List();

                    final directory = await getTemporaryDirectory();
                    final file = File('${directory.path}/share_qr_address.png');
                    await file.writeAsBytes(pngBytes);

                    // 버튼 위치 계산
                    final box = _shareButtonKey.currentContext?.findRenderObject() as RenderBox?;
                    final Rect sharePositionOrigin =
                        box != null ? box.localToGlobal(Offset.zero) & box.size : const Rect.fromLTWH(0, 400, 300, 50);

                    AppGuard.disablePrivacyScreen();
                    await SharePlus.instance.share(
                      ShareParams(files: [XFile(file.path)], text: qrData, sharePositionOrigin: sharePositionOrigin),
                    );
                  } catch (e, stack) {
                    debugPrint('Failed to capture and share: $e');
                    debugPrint('Stack: $stack');
                  } finally {
                    AppGuard.enablePrivacyScreen();
                  }
                },
                child: SafeArea(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 20),
                    child: ListenableBuilder(
                      listenable: Listenable.merge([_payjoin!, context.read<WalletProvider>()]),
                      builder: (context, _) {
                        final payjoin = _payjoin!;
                        _moveToNextAddress(payjoin);
                        return Column(
                          children: [
                            if (payjoin.isAvailable) _buildPayjoinHeader(payjoin),
                            QrCodeInfo(
                              qrCaptureKey: _qrCaptureKey,
                              qrcodeTopWidget: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 16.0),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  crossAxisAlignment: CrossAxisAlignment.center,
                                  children: [
                                    Expanded(
                                      child: FittedBox(
                                        alignment: Alignment.centerLeft,
                                        fit: BoxFit.scaleDown,
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              t.address_list_screen.address_index(index: receiveAddressIndex),
                                              style: CoconutTypography.body1_16.setColor(
                                                context.coconutColors.primaryText,
                                              ),
                                            ),
                                            Text(
                                              derivationPath,
                                              style: CoconutTypography.body2_14.setColor(
                                                context.coconutColors.secondaryText,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                    ShrinkAnimationButton(
                                      onPressed: _onAddressListButtonPressed,
                                      defaultColor: context.coconutColors.surface,
                                      pressedOverlayColor: context.coconutColors.surfacePressOverlay,
                                      borderRadius: 8,
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                        child: Text(
                                          t.view_all_addresses,
                                          style: CoconutTypography.body3_12.setColor(context.coconutColors.primaryText),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              qrData: qrData,
                              // The pj URI is long; show the address and copy the whole URI.
                              displayText: payjoin.pjUri == null ? null : receiveAddress,
                              embedWidget: const CoconutLogoIcon(size: 16),
                              isAddress: true,
                              qrOverlay:
                                  payjoin.isQrPending
                                      ? Container(
                                        key: const ValueKey('payjoin-qr-pending'),
                                        color: context.coconutColors.background.withValues(alpha: 0.92),
                                        alignment: Alignment.center,
                                        child:
                                            payjoin.phase == PayjoinReceivePhase.opening
                                                ? const SizedBox(
                                                  width: 24,
                                                  height: 24,
                                                  child: CircularProgressIndicator(strokeWidth: 2),
                                                )
                                                : const SizedBox.shrink(),
                                      )
                                      : null,
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ),
              )
              : const SizedBox(),
    );
  }

  void _onAddressListButtonPressed() {
    Navigator.pushNamed(
      context,
      AppRouteNames.addressList,
      arguments: AddressListRouteArgs(id: _selectedWalletItem!.id),
    );
  }

  void _onAppBarTitlePressed() {
    if (_walletCount <= 1) return;
    AppGuard.enablePrivacyScreen();
    SelectWalletBottomSheet.show(
      context: context,
      screenName: AnalyticsScreenNames.receiveAddressSelectWalletSheet,
      child: SelectWalletBottomSheet(
        showOnlyMfpWallets: false,

        currentUnit: context.read<PreferenceProvider>().currentUnit,
        walletId: selectedWalletId,
        onWalletChanged: (id) {
          final walletProvider = context.read<WalletProvider>();
          _selectedWalletItem = walletProvider.walletItemList.firstWhere((e) => e.id == id);
          _receiveAddress = walletProvider.getReceiveAddress(_selectedWalletItem!.id);
          _payjoin?.attach(_selectedWalletItem!, receiveAddress);
          _watchWalletState();
          setState(() {});
          Navigator.pop(context);
        },
      ),
    ).whenComplete(() => AppGuard.disablePrivacyScreen());
  }
}
