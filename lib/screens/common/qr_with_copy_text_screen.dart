import 'dart:io';
import 'dart:typed_data';

import 'package:coconut_wallet/utils/system_chrome_util.dart';
import 'package:coconut_wallet/analytics/analytics_screen_names.dart';
import 'package:coconut_wallet/constants/icon_path.dart';
import 'dart:ui' as ui;

import 'package:coconut_design_system/coconut_design_system.dart'
    hide CoconutAppBar, CoconutPulldownMenu, CoconutPulldownMenuItem, CoconutPulldownMenuGroup;
import 'package:coconut_wallet/ui/coconut/coconut_pulldown_menu.dart';
import 'package:coconut_wallet/widgets/features/utxo/header/utxo_list_dropdown_button.dart';
import 'package:coconut_wallet/app_guard.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/providers/view_model/common/receive_amount_view_model.dart';
import 'package:coconut_wallet/utils/address_util.dart';
import 'package:coconut_wallet/widgets/features/qr/input_and_share_overlay.dart';
import 'package:coconut_wallet/screens/common/bip21_amount_bottom_sheet.dart';
import 'package:coconut_wallet/widgets/common/icon/coconut_logo_icon.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:coconut_wallet/widgets/features/qr/qrcode_info.dart';
import 'package:coconut_wallet/widgets/features/qr/receive_amount_info.dart';
import 'package:coconut_wallet/widgets/features/qr/animated_qr/view_data_handler/bc_ur_qr_view_handler.dart';

class QrWithCopyTextScreen extends StatefulWidget {
  final String title;
  final Widget? tooltipDescription;

  final String qrData;

  // Data map used only when backing up a multisig wallet
  final Map<String, String>? qrDataMap;
  final Map<String, String>? textDataMap;

  final RichText? textRichText;
  final Widget? footer;

  final bool showPulldownMenu;

  final Widget? qrcodeTopWidget;

  final Widget? actionButton;

  final bool isAddress;

  final bool isBottom;

  final double? receiveAmount;
  final ScrollController? scrollController;
  final bool showBottomActions;
  final bool showQrEmbedImage;
  final Color? backgroundColor;
  final double? qrInternalPadding;
  final EdgeInsets qrPadding;
  final TextStyle? textStyle;

  const QrWithCopyTextScreen({
    super.key,
    required this.title,
    required this.qrData,
    this.tooltipDescription,
    this.qrDataMap,
    this.textDataMap,
    this.textRichText,
    this.footer,
    required this.showPulldownMenu,
    this.qrcodeTopWidget,
    this.actionButton,
    this.isAddress = false,
    this.isBottom = false,
    this.receiveAmount,
    this.scrollController,
    this.showBottomActions = false,
    this.showQrEmbedImage = false,
    this.backgroundColor,
    this.qrInternalPadding,
    this.qrPadding = const EdgeInsets.all(10),
    this.textStyle,
  });

  @override
  State<QrWithCopyTextScreen> createState() => _QrWithCopyTextScreenState();
}

class _QrWithCopyTextScreenState extends State<QrWithCopyTextScreen> {
  final GlobalKey _pulldownKey = GlobalKey();
  final GlobalKey _qrCaptureKey = GlobalKey();
  final GlobalKey _shareButtonKey = GlobalKey();
  final ReceiveAmountViewModel _receiveAmount = ReceiveAmountViewModel();

  String _selectedKey = "";

  final Map<String, String> _displayNames = {
    "BSMS": "BSMS",
    "BlueWallet Vault Multisig": "BlueWallet",
    "Coldcard Multisig": "Coldcard",
    "Keystone Multisig": "Keystone",
    "Output Descriptor": "Descriptor",
    "Specter Desktop": "Specter",
  };

  @override
  void initState() {
    super.initState();
    _receiveAmount.addListener(_onReceiveAmountChanged);
    if (widget.qrDataMap != null && widget.qrDataMap!.isNotEmpty) {
      _selectedKey = widget.qrDataMap!.keys.first;
    }
  }

  @override
  void dispose() {
    _receiveAmount.dispose();
    super.dispose();
  }

  void _onReceiveAmountChanged() => setState(() {});

  List<String> get _optionKeys {
    if (widget.qrDataMap == null || widget.qrDataMap!.isEmpty) {
      return [];
    }
    return widget.qrDataMap!.keys.toList();
  }

  int get _selectedIndex => _optionKeys.indexOf(_selectedKey);

  String get _displayTitle => _displayNames[_selectedKey] ?? _selectedKey;

  String get _currentQrData {
    final baseQrData =
        (!widget.showPulldownMenu || widget.qrDataMap == null)
            ? widget.qrData
            : widget.qrDataMap![_selectedKey] ?? widget.qrData;

    if (!widget.isAddress || _receiveAmount.sats == null) {
      return baseQrData;
    }

    return buildBip21Uri(extractAddressFromBip21(baseQrData), amount: _receiveAmount.sats);
  }

  String get _currentTextData {
    if (widget.isAddress && _receiveAmount.sats != null) {
      return _currentQrData;
    }

    if (!widget.showPulldownMenu) {
      return widget.qrData;
    }

    if (widget.textDataMap != null && widget.textDataMap!.containsKey(_selectedKey)) {
      return widget.textDataMap![_selectedKey]!;
    }

    if (widget.qrDataMap != null && widget.qrDataMap!.containsKey(_selectedKey)) {
      return widget.qrDataMap![_selectedKey]!;
    }

    return widget.qrData;
  }

  void _showDropdownMenu() {
    final RenderBox? renderBox = _pulldownKey.currentContext?.findRenderObject() as RenderBox?;
    if (renderBox == null) return;

    final offset = renderBox.localToGlobal(Offset.zero);
    final size = renderBox.size;
    final screenWidth = MediaQuery.of(context).size.width;

    // 팝업 route로 연다. 이름 없는 PageRoute는 화면 기록에서 다른 화면으로 나간 것으로 보여, 닫을 때 이 화면이 한 번 더 기록된다.
    showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: Colors.transparent,
      transitionDuration: Duration.zero,
      pageBuilder: (context, _, __) {
        return Stack(
          children: [
            GestureDetector(
              onTap: () => Navigator.pop(context),
              behavior: HitTestBehavior.translucent,
              child: const SizedBox.expand(),
            ),
            Positioned(
              top: offset.dy + size.height + 8.0,
              right: screenWidth - (offset.dx + size.width),
              child: MediaQuery(
                data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.0)),
                child: CoconutPulldownMenu(
                  entries:
                      _optionKeys.map((key) {
                        return CoconutPulldownMenuItem(title: key);
                      }).toList(),

                  selectedIndex: _selectedIndex,

                  onSelected: (index, title) {
                    setState(() {
                      _selectedKey = _optionKeys[index];
                    });
                    Navigator.pop(context);
                  },
                  backgroundColor: context.coconutColors.pulldownMenuBackground,
                  shadowColor: context.coconutColors.shadowDefault,
                  dividerColor: context.coconutColors.pulldownMenuDividerColor,
                  splashColor: context.coconutColors.pulldownMenuPressedColor,
                  borderRadius: 8,
                  isSelectedItemBold: true,
                  buttonPadding: const EdgeInsets.only(right: 16, left: 16),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final displayQrData = _currentQrData;
    final displayTextData = _currentTextData;
    final currentUnit = context.read<PreferenceProvider>().currentUnit;
    final backgroundColor = widget.backgroundColor ?? context.coconutColors.background;
    final colors = context.coconutColors;
    final brightness = Theme.of(context).brightness;

    return Scaffold(
      backgroundColor: backgroundColor,
      resizeToAvoidBottomInset: false,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        centerTitle: true,
        toolbarHeight: widget.isBottom ? 60 : 56,
        systemOverlayStyle: buildSystemBarStyle(backgroundColor: backgroundColor, brightness: brightness),
        leading:
            Navigator.canPop(context)
                ? Align(
                  alignment: Alignment.centerLeft,
                  child: IconButton(
                    icon: SvgPicture.asset(
                      widget.isBottom ? CommonActionIconPath.close : CommonNavigationIconPath.arrowBack,
                      width: 24,
                      height: 24,
                      colorFilter: ColorFilter.mode(colors.primaryText, BlendMode.srcIn),
                    ),
                    onPressed: () {
                      Navigator.pop(context);
                    },
                  ),
                )
                : null,
        title:
            widget.title.isEmpty
                ? null
                : Text(widget.title, style: CoconutTypography.body1_16.setColor(colors.primaryText)),
        actions: [if (widget.actionButton != null) widget.actionButton!, CoconutLayout.spacing_100w],
      ),
      body: InputAndShareOverlay(
        scrollController: widget.scrollController,
        showBottomActions: widget.showBottomActions,
        shareButtonKey: _shareButtonKey,
        onEnterAmountTap: () async {
          final result = await Bip21AmountBottomSheet.show(
            context: context,
            currentUnit: currentUnit,
            initialAmountSats: _receiveAmount.sats,
            initialFiatInput: _receiveAmount.fiatInput,
            screenName: AnalyticsScreenNames.qrDetailSetAmountSheet,
          );
          if (!mounted) return;
          _receiveAmount.apply(result);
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
              ShareParams(files: [XFile(file.path)], text: displayTextData, sharePositionOrigin: sharePositionOrigin),
            );
          } catch (e, stack) {
            debugPrint('Failed to capture and share: $e');
            debugPrint('Stack: $stack');
          } finally {
            AppGuard.enablePrivacyScreen();
          }
        },
        child: SafeArea(
          child: Column(
            children: [
              if (widget.tooltipDescription != null) ...[
                Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: widget.tooltipDescription!),
              ],
              if (widget.showPulldownMenu && _optionKeys.isNotEmpty)
                Align(
                  alignment: Alignment.centerRight,
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 8, right: 16),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      decoration: BoxDecoration(
                        border: Border.all(color: context.coconutColors.border),
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: MediaQuery(
                        data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.0)),
                        child: UtxoListDropdownButton(
                          dropdownGlobalKey: _pulldownKey,
                          activeOption: _displayTitle,
                          isEnabled: true,
                          alignRight: false,
                          onTapDropdown: _showDropdownMenu,
                        ),
                      ),
                    ),
                  ),
                ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 20),
                child: QrCodeInfo(
                  qrCaptureKey: _qrCaptureKey,
                  qrcodeTopWidget: widget.qrcodeTopWidget,
                  // With fiat input off, the amount shows only in the QR and the address box, as before.
                  amountInfo:
                      widget.isAddress &&
                              _receiveAmount.sats != null &&
                              context.read<PreferenceProvider>().fiatAmountInput
                          ? ReceiveAmountInfo(amountSats: _receiveAmount.sats!)
                          : null,
                  qrData: displayQrData,
                  displayText: displayTextData,
                  embedWidget: widget.showQrEmbedImage ? const CoconutLogoIcon(size: 16) : null,
                  isAddress: widget.isAddress,
                  qrInternalPadding: widget.qrInternalPadding,
                  qrPadding: widget.qrPadding,
                  textStyle: widget.textStyle,
                  qrViewDataHandler:
                      _selectedKey == 'Keystone Multisig' ? Utf8BcUrQrViewHandler(displayTextData) : null,
                ),
              ),
              if (widget.footer != null) widget.footer!,
            ],
          ),
        ),
      ),
    );
  }
}
