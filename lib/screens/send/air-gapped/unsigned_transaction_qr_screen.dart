import 'package:coconut_wallet/app/router/app_route_names.dart';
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
import 'package:coconut_wallet/ui/coconut/coconut_underlined_button.dart';
import 'package:coconut_wallet/ui/coconut/coconut_overlays.dart';
import 'package:coconut_wallet/ui/coconut/coconut_app_bar.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/constants/app_language.dart';
import 'package:coconut_wallet/enums/wallet_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/providers/send_info_provider.dart';
import 'package:coconut_wallet/providers/view_model/send/air-gapped/unsigned_transaction_qr_view_model.dart';
import 'package:coconut_wallet/utils/text_utils.dart';
import 'package:coconut_wallet/utils/vibration_util.dart';
import 'package:coconut_wallet/widgets/features/qr/adaptive_qr_image.dart';
import 'package:coconut_wallet/widgets/features/qr/animated_qr/view_data_handler/bc_ur_qr_view_handler.dart';
import 'package:coconut_wallet/widgets/common/buttons/fixed_bottom_button.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:flutter_svg/svg.dart';
import 'package:coconut_wallet/constants/icon_path.dart';

class UnsignedTransactionQrScreen extends StatefulWidget {
  final String walletName;

  const UnsignedTransactionQrScreen({super.key, required this.walletName});

  @override
  State<UnsignedTransactionQrScreen> createState() => _UnsignedTransactionQrScreenState();
}

class _UnsignedTransactionQrScreenState extends State<UnsignedTransactionQrScreen> {
  late final UnsignedTransactionQrViewModel _viewModel;
  late final SendInfoProvider _sendInfoProvider;
  late final String _psbtBase64;
  late final bool _isMultisig;
  late final WalletImportSource _walletImportSource;
  late final bool _isPayjoin;

  @override
  void initState() {
    super.initState();
    _sendInfoProvider = Provider.of<SendInfoProvider>(context, listen: false);
    _psbtBase64 = _sendInfoProvider.txWaitingForSign!;
    _isMultisig = _sendInfoProvider.isMultisig!;
    _walletImportSource = _sendInfoProvider.walletImportSource!;
    _isPayjoin = _sendInfoProvider.payjoinUri != null && _sendInfoProvider.feeBumpingType == null;
    _viewModel = UnsignedTransactionQrViewModel()..initializeBbqr(_psbtBase64, _walletImportSource);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final screenWidth = MediaQuery.of(context).size.width;
    _viewModel.initializeQrScanDensity(_walletImportSource, screenWidth);
  }

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider.value(
      value: _viewModel,
      child: Consumer<UnsignedTransactionQrViewModel>(
        builder: (context, viewModel, child) {
          return Scaffold(
            floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
            backgroundColor: context.coconutColors.background,
            appBar: CoconutAppBar.build(title: t.send, context: context),
            body: SafeArea(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  return Stack(
                    children: [
                      SafeArea(
                        child: SingleChildScrollView(
                          child: SizedBox(
                            width: MediaQuery.of(context).size.width,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Padding(
                                  padding: EdgeInsets.only(top: 8, bottom: _isPayjoin ? 24 : 40, left: 16, right: 16),
                                  child: _buildToolTip(),
                                ),
                                if (_isPayjoin)
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 16, left: 24, right: 24),
                                    child: Text(
                                      LocaleSettings.currentLocale == AppLocale.ko
                                          ? TextUtils.preventLineBreakInsideWords(t.payjoin.first_sign_note)
                                          : t.payjoin.first_sign_note,
                                      textAlign: TextAlign.center,
                                      style: CoconutTypography.body3_12.setColor(context.coconutColors.secondaryTextStrong),
                                    ),
                                  ),
                                AdaptiveQrImage(
                                  key:
                                      viewModel.isBbqrType && viewModel.hasBbqrParts
                                          ? ValueKey('bbqr-${viewModel.currentBbqrIndex}')
                                          : const ValueKey('ur'),
                                  qrData:
                                      viewModel.isBbqrType && viewModel.hasBbqrParts
                                          ? viewModel.bbqrParts[viewModel.currentBbqrIndex]
                                          : null,
                                  qrDensity: viewModel.isBbqrType ? null : viewModel.qrScanDensity,
                                  qrViewDataHandler:
                                      viewModel.isBbqrType
                                          ? null
                                          : BcUrQrViewHandler(_psbtBase64, viewModel.qrScanDensity, {
                                            'urType': 'crypto-psbt',
                                          }),
                                ),
                                if (!viewModel.isBbqrType) ...[
                                  CoconutLayout.spacing_800h,
                                  _buildDensitySliderWidget(context),
                                ],
                                Container(height: 150),
                              ],
                            ),
                          ),
                        ),
                      ),
                      FixedBottomButton(
                        onButtonClicked: () {
                          Navigator.pushNamed(context, AppRouteNames.signedPsbtScanner);
                        },
                        subWidget: CoconutUnderlinedButton(
                          text:
                              viewModel.isBbqrType
                                  ? t.unsigned_tx_qr_screen.view_ur
                                  : t.unsigned_tx_qr_screen.view_bbqr,
                          onTap: () {
                            viewModel.encodeBbqr(_psbtBase64);
                            viewModel.toggleBbqrType();
                          },
                        ),
                        text: t.next,
                      ),
                    ],
                  );
                },
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildDensitySliderWidget(BuildContext context) {
    return Consumer<UnsignedTransactionQrViewModel>(
      builder: (context, viewModel, child) {
        return MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.0)),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Container(
                  constraints: const BoxConstraints(maxWidth: 100),
                  child: Text(
                    t.unsigned_tx_qr_screen.low_density_qr,
                    style: CoconutTypography.body3_12.setColor(context.coconutColors.primaryText),
                    textAlign: TextAlign.center,
                  ),
                ),
                Expanded(
                  child: SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      activeTrackColor: context.coconutColors.switchTrackDisabled,
                      inactiveTrackColor: context.coconutColors.switchTrackDisabled,
                      trackHeight: 8,
                      thumbColor: context.coconutColors.secondaryText,
                      overlayColor: context.coconutColors.switchTrackDisabled.withValues(alpha: 0.2),
                      trackShape: const RoundedRectSliderTrackShape(),
                    ),
                    child: Slider(
                      value: viewModel.sliderValue,
                      min: 0,
                      max: 10.0,
                      divisions: 100,
                      onChanged: (double value) {
                        viewModel.updateSliderValue(value);
                      },
                      onChangeEnd: (double value) {
                        vibrateExtraLight();
                        viewModel.onSliderChangeEnd(value);
                      },
                    ),
                  ),
                ),
                Container(
                  constraints: const BoxConstraints(maxWidth: 100),
                  child: Text(
                    t.unsigned_tx_qr_screen.high_density_qr,
                    style: CoconutTypography.body3_12.setColor(context.coconutColors.primaryText),
                    textAlign: TextAlign.center,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildToolTip() {
    return CoconutToolTip(
      backgroundColor: context.coconutColors.tooltipBackground,
      borderColor: context.coconutColors.tooltipBackground,
      icon: SvgPicture.asset(
        CommonStateIconPath.circleInfo,
        width: 20,
        colorFilter: ColorFilter.mode(context.coconutColors.primaryText, BlendMode.srcIn),
      ),
      tooltipType: CoconutTooltipType.fixed,
      richText: RichText(
        text: TextSpan(
          style: CoconutTypography.body2_14.setColor(context.coconutColors.primaryText).copyWith(height: 1.3),
          children: _getGuideTextSpan(),
        ),
      ),
    );
  }

  List<TextSpan> _getGuideTextSpan() {
    final hasEnglishWordOrder = AppLanguage.fromCode(context.read<PreferenceProvider>().language).hasEnglishWordOrder;

    switch (_walletImportSource) {
      case WalletImportSource.coconutVault:
        {
          if (!hasEnglishWordOrder) {
            return [
              TextSpan(
                text: t.tooltip.unsigned_tx_qr.open_vault,
                style: CoconutTypography.body2_14.setColor(context.coconutColors.primaryText).copyWith(height: 1.2),
              ),
              TextSpan(
                text: ' ${t.tooltip.unsigned_tx_qr.select_wallet(name: widget.walletName)}',
                style: CoconutTypography.body2_14_Bold
                    .setColor(context.coconutColors.primaryText)
                    .copyWith(height: 1.2),
              ),
              TextSpan(
                text: ' ${t.tooltip.unsigned_tx_qr.select_menu(menu: '\'${_isMultisig ? t.sign_multisig : t.sign}\'')}',
                style: CoconutTypography.body2_14_Bold
                    .setColor(context.coconutColors.primaryText)
                    .copyWith(height: 1.2),
              ),
              TextSpan(
                text: t.tooltip.unsigned_tx_qr.scan_qr_below,
                style: CoconutTypography.body2_14.setColor(context.coconutColors.primaryText).copyWith(height: 1.2),
              ),
            ];
          } else {
            return [
              TextSpan(
                text: t.tooltip.unsigned_tx_qr.open_vault,
                style: CoconutTypography.body2_14.setColor(context.coconutColors.primaryText).copyWith(height: 1.2),
              ),
              TextSpan(
                text: ', ',
                style: CoconutTypography.body2_14.setColor(context.coconutColors.primaryText).copyWith(height: 1.2),
              ),
              TextSpan(
                text: ' ${t.tooltip.unsigned_tx_qr.select_wallet(name: widget.walletName)}',
                style: CoconutTypography.body2_14_Bold
                    .setColor(context.coconutColors.primaryText)
                    .copyWith(height: 1.2),
              ),
              TextSpan(
                text: ', ',
                style: CoconutTypography.body2_14.setColor(context.coconutColors.primaryText).copyWith(height: 1.2),
              ),
              TextSpan(
                text: t.tooltip.unsigned_tx_qr.select_menu(menu: '\'${_isMultisig ? t.sign_multisig : t.sign}\''),
                style: CoconutTypography.body2_14_Bold
                    .setColor(context.coconutColors.primaryText)
                    .copyWith(height: 1.2),
              ),
              TextSpan(
                text: ', ',
                style: CoconutTypography.body2_14.setColor(context.coconutColors.primaryText).copyWith(height: 1.2),
              ),
              TextSpan(
                text: t.tooltip.unsigned_tx_qr.scan_qr_below,
                style: CoconutTypography.body2_14.setColor(context.coconutColors.primaryText).copyWith(height: 1.2),
              ),
            ];
          }
        }
      case WalletImportSource.seedSigner:
        {
          if (!hasEnglishWordOrder) {
            return [
              TextSpan(text: '${t.third_party.seed_signer} ${t.unsigned_tx_qr_screen.hardware_wallet_screen_guide}\n'),
              TextSpan(text: ' ${t.unsigned_tx_qr_screen.guide_seedsigner.step1} '),
              _em(t.unsigned_tx_qr_screen.guide_seedsigner.step1_em),
              TextSpan(text: ' ${t.unsigned_tx_qr_screen.guide_seedsigner.step1_end}\n'),
              TextSpan(text: ' ${t.unsigned_tx_qr_screen.guide_seedsigner.step2}'),
            ];
          } else {
            return [
              TextSpan(text: '${t.third_party.seed_signer} ${t.unsigned_tx_qr_screen.hardware_wallet_screen_guide}\n'),
              TextSpan(text: ' ${t.unsigned_tx_qr_screen.guide_seedsigner.step1}'),
              TextSpan(text: '${t.unsigned_tx_qr_screen.guide_seedsigner.step1_end} '),
              _em('${t.unsigned_tx_qr_screen.guide_seedsigner.step1_em}\n'),
              TextSpan(text: ' ${t.unsigned_tx_qr_screen.guide_seedsigner.step2}'),
            ];
          }
        }
      case WalletImportSource.keystone:
        {
          if (!hasEnglishWordOrder) {
            return [
              TextSpan(text: '${t.third_party.keystone} ${t.unsigned_tx_qr_screen.hardware_wallet_screen_guide}\n'),
              TextSpan(text: ' ${t.unsigned_tx_qr_screen.guide_keystone.step1} '),
              _em(t.unsigned_tx_qr_screen.guide_keystone.step1_em),
              TextSpan(text: ' ${t.unsigned_tx_qr_screen.guide_keystone.step1_end}\n'),
              TextSpan(text: ' ${t.unsigned_tx_qr_screen.guide_keystone.step2}'),
            ];
          } else {
            return [
              TextSpan(text: '${t.third_party.keystone} ${t.unsigned_tx_qr_screen.hardware_wallet_screen_guide}\n'),
              TextSpan(text: ' ${t.unsigned_tx_qr_screen.guide_keystone.step1}'),
              TextSpan(text: '${t.unsigned_tx_qr_screen.guide_keystone.step1_end} '),
              _em('${t.unsigned_tx_qr_screen.guide_keystone.step1_em}\n'),
              TextSpan(text: ' ${t.unsigned_tx_qr_screen.guide_keystone.step2}'),
            ];
          }
        }
      case WalletImportSource.jade:
        {
          if (!hasEnglishWordOrder) {
            return [
              TextSpan(text: '${t.third_party.jade} ${t.unsigned_tx_qr_screen.hardware_wallet_screen_guide}\n'),
              TextSpan(text: ' ${t.unsigned_tx_qr_screen.guide_jade.step0}\n'),
              TextSpan(text: ' ${t.unsigned_tx_qr_screen.guide_jade.step1}'),
              _em(t.unsigned_tx_qr_screen.guide_jade.step1_em),
              TextSpan(text: ' ${t.unsigned_tx_qr_screen.guide_jade.step1_end}\n'),
              TextSpan(text: ' ${t.unsigned_tx_qr_screen.guide_jade.step2}'),
            ];
          } else {
            return [
              TextSpan(text: '${t.third_party.jade} ${t.unsigned_tx_qr_screen.hardware_wallet_screen_guide}\n'),
              TextSpan(text: ' ${t.unsigned_tx_qr_screen.guide_jade.step0}\n'),
              TextSpan(text: ' ${t.unsigned_tx_qr_screen.guide_jade.step1}'),
              TextSpan(text: ' ${t.unsigned_tx_qr_screen.guide_jade.step1_end} '),
              _em('${t.unsigned_tx_qr_screen.guide_jade.step1_em}\n'),
              TextSpan(text: ' ${t.unsigned_tx_qr_screen.guide_jade.step2}'),
            ];
          }
        }
      case WalletImportSource.coldCard:
        {
          return [
            TextSpan(text: '${t.third_party.cold_card} ${t.unsigned_tx_qr_screen.hardware_wallet_screen_guide}\n'),
            TextSpan(text: t.unsigned_tx_qr_screen.guide_coldcard.step1_preposition),
            _em(t.unsigned_tx_qr_screen.guide_coldcard.step1_em),
            TextSpan(text: t.unsigned_tx_qr_screen.guide_coldcard.step1_end),
          ];
        }
      case WalletImportSource.krux:
        {
          if (!hasEnglishWordOrder) {
            return [
              TextSpan(text: '${t.third_party.krux} ${t.unsigned_tx_qr_screen.hardware_wallet_screen_guide}\n'),
              TextSpan(text: ' ${t.unsigned_tx_qr_screen.guide_krux.step1} '),
              _em(t.unsigned_tx_qr_screen.guide_krux.step1_em),
              TextSpan(text: ' ${t.unsigned_tx_qr_screen.guide_krux.select}\n'),
              TextSpan(text: ' ${t.unsigned_tx_qr_screen.guide_krux.step2}'),
              _em(t.unsigned_tx_qr_screen.guide_krux.step2_em),
              TextSpan(text: ' ${t.unsigned_tx_qr_screen.guide_krux.select}\n'),
              TextSpan(text: ' ${t.unsigned_tx_qr_screen.guide_krux.step3}'),
              _em(t.unsigned_tx_qr_screen.guide_krux.step3_em),
            ];
          } else {
            return [
              TextSpan(text: '${t.third_party.krux} ${t.unsigned_tx_qr_screen.hardware_wallet_screen_guide}\n'),
              TextSpan(text: ' ${t.unsigned_tx_qr_screen.guide_krux.step1}'),
              TextSpan(text: '${t.unsigned_tx_qr_screen.guide_krux.select} '),
              _em('${t.unsigned_tx_qr_screen.guide_krux.step1_em}\n'),
              TextSpan(text: ' ${t.unsigned_tx_qr_screen.guide_krux.step2}'),
              TextSpan(text: '${t.unsigned_tx_qr_screen.guide_krux.select} '),
              _em('${t.unsigned_tx_qr_screen.guide_krux.step2_em}\n'),
              TextSpan(text: ' ${t.unsigned_tx_qr_screen.guide_krux.step3}'),
              _em(t.unsigned_tx_qr_screen.guide_krux.step3_em),
            ];
          }
        }
      case WalletImportSource.passport:
        {
          if (!hasEnglishWordOrder) {
            return [
              TextSpan(text: '${t.third_party.passport} ${t.unsigned_tx_qr_screen.hardware_wallet_screen_guide}\n'),
              TextSpan(text: ' ${t.unsigned_tx_qr_screen.guide_passport.step1} '),
              _em(t.unsigned_tx_qr_screen.guide_passport.step1_em),
              TextSpan(text: ' ${t.unsigned_tx_qr_screen.guide_passport.step1_end}\n'),
              TextSpan(text: ' ${t.unsigned_tx_qr_screen.guide_passport.step2}'),
            ];
          } else {
            return [
              TextSpan(text: '${t.third_party.passport} ${t.unsigned_tx_qr_screen.hardware_wallet_screen_guide}\n'),
              TextSpan(text: ' ${t.unsigned_tx_qr_screen.guide_passport.step1}'),
              TextSpan(text: '${t.unsigned_tx_qr_screen.guide_passport.step1_end} '),
              _em('${t.unsigned_tx_qr_screen.guide_passport.step1_em}\n'),
              TextSpan(text: ' ${t.unsigned_tx_qr_screen.guide_passport.step2}'),
            ];
          }
        }
      default:
        return [TextSpan(text: t.unsigned_tx_qr_screen.guide_hardware_wallet.step1)];
    }
  }

  TextSpan _em(String text) => TextSpan(
    text: text,
    style: CoconutTypography.body2_14_Bold.setColor(context.coconutColors.primaryText).copyWith(height: 1.3),
  );
}
