import 'dart:convert';

import 'package:cbor/cbor.dart';
import 'package:coconut_design_system/coconut_design_system.dart'
    hide
        CoconutAppBar,
        CoconutToolTip,
        CoconutTooltipType,
        CoconutTooltipState,
        CoconutToast,
        CoconutToastLevel,
        CoconutPopup,
        CoconutUnderlinedButton;
import 'package:coconut_wallet/constants/icon_path.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/enums/wallet_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/providers/view_model/send/air-gapped/unsigned_transaction_qr_view_model.dart';
import 'package:coconut_wallet/ui/coconut/coconut_app_bar.dart';
import 'package:coconut_wallet/ui/coconut/coconut_overlays.dart';
import 'package:coconut_wallet/utils/logger.dart';
import 'package:coconut_wallet/ui/coconut/coconut_underlined_button.dart';
import 'package:coconut_wallet/widgets/common/buttons/fixed_bottom_button.dart';
import 'package:coconut_wallet/widgets/features/qr/adaptive_qr_image.dart';
import 'package:coconut_wallet/widgets/features/qr/animated_qr/coconut_qr_scanner.dart';
import 'package:coconut_wallet/widgets/features/qr/animated_qr/scan_data_handler/signed_psbt_scan_data_handler.dart';
import 'package:coconut_wallet/widgets/features/qr/animated_qr/view_data_handler/bc_ur_qr_view_handler.dart';
import 'package:coconut_wallet/widgets/features/qr/qr_density_slider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/svg.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:provider/provider.dart';
import 'package:ur/ur.dart';

/// Takes a payjoin PSBT to an air-gapped signer and back in one screen: the
/// PSBT as an animated QR for the signer to scan, in the density and format
/// it reads, then the scanner for its signed answer.
///
/// [accept] turns the scanned PSBT into the result the screen pops with,
/// and throws if the answer is not the one asked for; the screen then keeps
/// scanning. Pops with null when the user leaves.
class PayjoinVaultSignScreen extends StatefulWidget {
  const PayjoinVaultSignScreen({
    super.key,
    required this.psbtBase64,
    required this.walletImportSource,
    required this.instruction,
    required this.accept,
    this.confirmLeave,
  });

  final String psbtBase64;
  final WalletImportSource walletImportSource;
  final String instruction;
  final String Function(String signedPsbtBase64) accept;

  /// 떠나기 전에 묻고, 이 화면이 닫히며 돌려줄 값을 준다. null이면 머문다
  final Future<({Object? result})?> Function(BuildContext context)? confirmLeave;

  @override
  State<PayjoinVaultSignScreen> createState() => _PayjoinVaultSignScreenState();
}

class _PayjoinVaultSignScreenState extends State<PayjoinVaultSignScreen> {
  final SignedPsbtScanDataHandler _scanHandler = SignedPsbtScanDataHandler();
  MobileScannerController? _controller;
  bool _scanning = false;
  bool _processing = false;
  late final UnsignedTransactionQrViewModel _qrViewModel =
      UnsignedTransactionQrViewModel()..initializeBbqr(widget.psbtBase64, widget.walletImportSource);
  bool _densityInitialized = false;

  bool get _isVault => widget.walletImportSource == WalletImportSource.coconutVault;
  String get _device => widget.walletImportSource.displayName;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_densityInitialized) return;
    _densityInitialized = true;
    _qrViewModel.initializeQrScanDensity(widget.walletImportSource, MediaQuery.of(context).size.width);
  }

  @override
  void dispose() {
    _qrViewModel.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _onBack();
      },
      child: Scaffold(
        backgroundColor: context.coconutColors.background,
        appBar: CoconutAppBar.build(
          title:
              _scanning ? (_isVault ? t.payjoin.vault_waiting : t.payjoin.device_waiting) : t.payjoin.vault_sign_title,
          context: context,
          onBackPressed: _onBack,
        ),
        body: SafeArea(child: _scanning ? _buildScanner() : _buildQr()),
      ),
    );
  }

  Future<void> _onBack() async {
    if (_scanning) {
      setState(() => _scanning = false);
      return;
    }
    final confirmLeave = widget.confirmLeave;
    if (confirmLeave == null) {
      Navigator.pop(context);
      return;
    }
    final leaving = await confirmLeave(context);
    if (leaving != null && mounted) Navigator.pop(context, leaving.result);
  }

  Widget _buildQr() {
    return Stack(
      children: [
        SingleChildScrollView(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 8, bottom: 32, left: 16, right: 16),
                child: _buildGuide(widget.instruction, context.coconutColors.tooltipBackground),
              ),
              ListenableBuilder(
                listenable: _qrViewModel,
                builder: (context, _) {
                  final viewModel = _qrViewModel;
                  final showBbqr = viewModel.isBbqrType && viewModel.hasBbqrParts;
                  return Column(
                    children: [
                      AdaptiveQrImage(
                        key:
                            showBbqr
                                ? ValueKey('payjoin-psbt-bbqr-${viewModel.currentBbqrIndex}')
                                : const ValueKey('payjoin-vault-psbt-qr'),
                        qrData: showBbqr ? viewModel.bbqrParts[viewModel.currentBbqrIndex] : null,
                        qrDensity: viewModel.isBbqrType ? null : viewModel.qrScanDensity,
                        qrViewDataHandler:
                            viewModel.isBbqrType
                                ? null
                                : BcUrQrViewHandler(widget.psbtBase64, viewModel.qrScanDensity, {
                                  'urType': 'crypto-psbt',
                                }),
                      ),
                      if (!_isVault && !viewModel.isBbqrType) ...[
                        CoconutLayout.spacing_800h,
                        QrDensitySlider(viewModel: viewModel),
                      ],
                    ],
                  );
                },
              ),
              const SizedBox(height: 150),
            ],
          ),
        ),
        ListenableBuilder(
          listenable: _qrViewModel,
          builder:
              (context, _) => FixedBottomButton(
                onButtonClicked: () => setState(() => _scanning = true),
                text: t.payjoin.vault_scan_signed,
                subWidget:
                    _isVault
                        ? null
                        : CoconutUnderlinedButton(
                          text:
                              _qrViewModel.isBbqrType
                                  ? t.unsigned_tx_qr_screen.view_ur
                                  : t.unsigned_tx_qr_screen.view_bbqr,
                          onTap: () {
                            _qrViewModel.encodeBbqr(widget.psbtBase64);
                            _qrViewModel.toggleBbqrType();
                          },
                        ),
              ),
        ),
      ],
    );
  }

  Widget _buildScanner() {
    return Stack(
      children: [
        CoconutQrScanner(
          setMobileScannerController: (controller) => _controller = controller,
          onComplete: _onScanned,
          onFailed: (message, _) => _showError(t.alert.scan_failed_description(error: message)),
          qrDataHandler: _scanHandler,
        ),
        Padding(
          padding: const EdgeInsets.only(
            top: 20,
            left: CoconutLayout.defaultPadding,
            right: CoconutLayout.defaultPadding,
          ),
          child: _buildGuide(
            _isVault ? t.payjoin.vault_scan_guide : t.payjoin.device_scan_guide(device: _device),
            context.coconutColors.surface,
          ),
        ),
      ],
    );
  }

  Future<void> _onScanned(Object data) async {
    if (_processing) return;
    _processing = true;
    try {
      final result = widget.accept(_psbtFromScan(data));
      await _controller?.stop();
      if (mounted) Navigator.pop(context, result);
    } catch (e) {
      Logger.error('Payjoin: signer answer refused: $e');
      await _showError(
        _isVault ? t.payjoin.vault_signature_mismatch : t.payjoin.device_signature_mismatch(device: _device),
      );
    }
  }

  String _psbtFromScan(Object data) => switch (data) {
    UR ur => base64Encode((cbor.decode(ur.cbor) as CborBytes).bytes),
    String text => text,
    _ => throw FormatException('unexpected scan result ${data.runtimeType}'),
  };

  Future<void> _showError(String message) async {
    if (!mounted) return;
    _processing = true;
    try {
      await showDialog<void>(
        context: context,
        builder:
            (dialogContext) => CoconutPopup(
              languageCode: dialogContext.read<PreferenceProvider>().language,
              title: t.alert.scan_failed,
              description: message,
              onTapRight: () => Navigator.pop(dialogContext),
              rightButtonText: t.OK,
            ),
      );
    } finally {
      _processing = false;
    }
  }

  Widget _buildGuide(String text, Color background) {
    return CoconutToolTip(
      backgroundColor: background,
      borderColor: background,
      icon: SvgPicture.asset(
        CommonStateIconPath.circleInfo,
        width: 20,
        colorFilter: ColorFilter.mode(context.coconutColors.primaryText, BlendMode.srcIn),
      ),
      tooltipType: CoconutTooltipType.fixed,
      richText: RichText(
        text: TextSpan(
          text: text,
          style: CoconutTypography.body2_14.setColor(context.coconutColors.primaryText).copyWith(height: 1.3),
        ),
      ),
    );
  }
}
