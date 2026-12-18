import 'package:coconut_wallet/ccos/features/ark/ark_wallet_provider.dart';
import 'package:coconut_wallet/ccos/ccos_feature_status.dart';
import 'package:coconut_wallet/ui/coconut/coconut_overlays.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/providers/auth_provider.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/repository/realm/realm_manager.dart';
import 'package:coconut_wallet/widgets/common/overlays/coconut_loading_overlay.dart';
import 'package:flutter/material.dart';
import 'package:coconut_wallet/utils/vibration_util.dart';
import 'package:coconut_wallet/widgets/features/auth/pin/pin_input_pad.dart';
import 'package:provider/provider.dart';

class PinCheckScreen extends StatefulWidget {
  final bool appEntrance;
  final Function? onComplete;
  final bool allowBiometrics;
  const PinCheckScreen({super.key, this.appEntrance = false, this.onComplete, this.allowBiometrics = true});

  @override
  State<PinCheckScreen> createState() => _PinCheckScreenState();
}

class _PinCheckScreenState extends State<PinCheckScreen> with WidgetsBindingObserver {
  static const kMaxNumberOfAttempts = 3;
  late String pin;
  late String errorMessage;
  // when widget.appEntrance is true
  int attempt = 0;
  final GlobalKey<PinInputPadState> _pinInputScreenKey = GlobalKey<PinInputPadState>();
  late List<String> _shuffledPinNumbers;
  late AuthProvider _authProvider;
  bool _isPause = false;
  bool _isLoading = false;

  @override
  void initState() {
    super.initState();
    pin = '';
    errorMessage = '';
    _authProvider = Provider.of<AuthProvider>(context, listen: false);
    _shuffledPinNumbers = _authProvider.getShuffledNumberPad();

    if (widget.appEntrance) {
      WidgetsBinding.instance.addObserver(this);
    }
  }

  void _shufflePinNumbers() {
    setState(() {
      _shuffledPinNumbers = _authProvider.getShuffledNumberPad();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (AppLifecycleState.paused == state) {
      _isPause = true;
    } else if (AppLifecycleState.resumed == state && _isPause) {
      _isPause = false;
      _authProvider.checkDeviceBiometrics();
    }
  }

  @override
  void dispose() {
    super.dispose();
    if (widget.appEntrance) {
      WidgetsBinding.instance.removeObserver(this);
    }
  }

  void _verifyBiometric() async {
    _setLoading(true);
    _authProvider
        .authenticateWithBiometrics()
        .then((value) {
          if (value) {
            if (!widget.appEntrance && mounted) {
              Navigator.pop(context, true);
            }
            widget.onComplete?.call();
          }
        })
        .whenComplete(() {
          _setLoading(false);
        });
  }

  void _verifyPin() async {
    _setLoading(true);
    final inputPin = pin;
    var isClosing = false;
    try {
      final isValid = await _authProvider.verifyPin(inputPin);
      if (!mounted) return;

      if (isValid) {
        _setLoading(false);
        isClosing = true;
        if (!widget.appEntrance) {
          Navigator.pop(context, true);
        }
        widget.onComplete?.call();
        return;
      }

      if (widget.appEntrance) {
        attempt += 1;
        if (attempt < 3) {
          errorMessage = t.errors.pin_check_error.trial_count(count: kMaxNumberOfAttempts - attempt);
          _shufflePinNumbers();
          vibrateLightDouble();
        } else {
          errorMessage = t.errors.pin_check_error.failed;
        }
      } else {
        errorMessage = t.errors.pin_check_error.incorrect;
        _shufflePinNumbers();
        vibrateLightDouble();
      }
      pin = '';
      setState(() {});
    } finally {
      if (mounted && !isClosing) {
        _setLoading(false);
      }
    }
  }

  void _setLoading(bool value) {
    if (!mounted || _isLoading == value) return;
    setState(() => _isLoading = value);
  }

  void _onKeyTap(String value) {
    if (value == 'bio' && widget.allowBiometrics) {
      _verifyBiometric();
      return;
    }

    if (widget.appEntrance && attempt == 3) {
      return;
    }

    setState(() {
      if (value == '<') {
        if (pin.isNotEmpty) {
          pin = pin.substring(0, pin.length - 1);
        }
      } else if (pin.length < _authProvider.pinLength) {
        pin += value;
        vibrateExtraLight();
      }
    });

    if (pin.length == _authProvider.pinLength) {
      _verifyPin();
    }
  }

  void _showResetConfirmDialog() async {
    vibrateMedium();

    await showDialog(
      context: context,
      builder: (BuildContext context) {
        return CoconutPopup(
          languageCode: context.read<PreferenceProvider>().language,
          title: t.alert.forgot_password.title,
          description:
              context.read<ArkWalletProvider>().hasStoredWallet
                  ? t.alert.forgot_password.description_with_bark_wallet.replaceAll('Bark Wallet', 'Bark\u00A0Wallet')
                  : t.alert.forgot_password.description,
          onTapRight: () async {
            final ccosFeatures = context.read<CcosFeatureStatusRegistry>();
            await _authProvider.resetPassword();
            await ccosFeatures.appReset();
            if (!context.mounted) return;
            // FIXME: 여기 await 안 넣어줘도 되는지??
            Provider.of<RealmManager>(context, listen: false).reset();
            widget.onComplete?.call();
            if (mounted) {
              Navigator.of(context).pop();
            }
          },
          onTapLeft: () {
            Navigator.of(context).pop();
          },
          rightButtonText: t.alert.forgot_password.btn_reset,
          rightButtonColor: context.coconutColors.danger,
          leftButtonText: t.cancel,
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        PinInputPad(
          key: _pinInputScreenKey,
          appBarVisible: !widget.appEntrance,
          title: widget.appEntrance ? '' : t.pin_check_screen.text,
          initOptionVisible: widget.appEntrance,
          pin: pin,
          errorMessage: errorMessage,
          onKeyTap: _onKeyTap,
          pinShuffleNumbers:
              widget.allowBiometrics
                  ? _shuffledPinNumbers
                  : _shuffledPinNumbers.map((value) => value == 'bio' ? '' : value).toList(),
          onClosePressed: () {
            Navigator.pop(context);
          },
          onReset:
              widget.appEntrance
                  ? () {
                    _showResetConfirmDialog();
                  }
                  : null,
          step: 0,
          pinLength: _authProvider.pinLength,
        ),
        if (_isLoading) const Positioned.fill(child: CoconutLoadingOverlay(applyFullScreen: true)),
      ],
    );
  }
}
