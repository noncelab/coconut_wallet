import 'package:coconut_wallet/ui/coconut/coconut_overlays.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/providers/auth_provider.dart';
import 'package:coconut_wallet/providers/preferences/preference_provider.dart';
import 'package:coconut_wallet/widgets/common/overlays/coconut_loading_overlay.dart';
import 'package:flutter/material.dart';
import 'package:coconut_wallet/utils/vibration_util.dart';
import 'package:coconut_wallet/widgets/features/auth/pin/pin_input_pad.dart';
import 'package:coconut_wallet/widgets/features/auth/pin/pin_length_toggle_button.dart';
import 'package:provider/provider.dart';

class PinCheckScreen extends StatefulWidget {
  final bool appEntrance;
  final Function? onComplete;
  final VoidCallback? onResetSucceeded;
  final VoidCallback? onResetFailed;
  final bool allowBiometrics;
  final bool requireCurrentRoute;
  final Future<bool> Function(String)? verifyExistingPin;
  final VoidCallback? onResetDialogOpened;

  /// 이 화면을 남겨 둔 채 인증을 여러 번 받는 곳(유비키 시작 잠금)에서 지금의 시도를 가리킨다.
  /// 값이 바뀌면 입력하던 숫자를 비우고, 바뀌기 전에 시작한 PIN·생체 확인의 성공은 [onComplete]로 알리지 않는다.
  /// 틀린 횟수는 그대로다.
  final Object? inputScope;
  const PinCheckScreen({
    super.key,
    this.appEntrance = false,
    this.onComplete,
    this.onResetSucceeded,
    this.onResetFailed,
    this.allowBiometrics = true,
    this.requireCurrentRoute = false,
    this.inputScope,
    this.verifyExistingPin,
    this.onResetDialogOpened,
  });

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
  int? _selectedLength;
  int get _pinLength => _selectedLength ?? _authProvider.pinLength;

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
  void didUpdateWidget(PinCheckScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.inputScope != oldWidget.inputScope) {
      pin = '';
      _selectedLength = null;
      _isLoading = false;
    }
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

  Future<void> _verifyBiometric() async {
    final pinScreen = widget;
    _setLoading(true);
    try {
      if (!await _authProvider.authenticateWithBiometrics()) return;
      if (pinScreen.appEntrance && !mounted) return;
      if (mounted && pinScreen.inputScope != widget.inputScope) return;
      if (!pinScreen.appEntrance && mounted && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.pop(context, true);
      }
      pinScreen.onComplete?.call();
    } finally {
      if (mounted && pinScreen.inputScope == widget.inputScope) _setLoading(false);
    }
  }

  void _verifyPin() async {
    _setLoading(true);
    final inputPin = pin;
    final scope = widget.inputScope;
    var isClosing = false;
    try {
      final verify = widget.verifyExistingPin ?? _authProvider.verifyPin;
      final isValid = await verify(inputPin);
      if (!mounted || scope != widget.inputScope) return;
      if ((widget.requireCurrentRoute || widget.verifyExistingPin != null) &&
          ModalRoute.isCurrentOf(context) == false) {
        return;
      }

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
    } on PinFlagStorageException {
      if (mounted && scope == widget.inputScope) {
        setState(() {
          pin = '';
          errorMessage = t.yubikey_lock.manage.pin_removal_flag_unsaved;
        });
      }
    } finally {
      if (mounted && scope == widget.inputScope && !isClosing) {
        _setLoading(false);
      }
    }
  }

  void _setLoading(bool value) {
    if (!mounted || _isLoading == value) return;
    setState(() => _isLoading = value);
  }

  void _onKeyTap(String value) {
    if (value == 'bio') {
      if (widget.allowBiometrics) _verifyBiometric();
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
      } else if (pin.length < _pinLength) {
        pin += value;
        vibrateExtraLight();
      }
    });

    if (pin.length == _pinLength) {
      _verifyPin();
    }
  }

  void _showResetConfirmDialog() async {
    vibrateMedium();

    final reset = showDialog<void>(
      context: context,
      builder: (BuildContext context) {
        return CoconutPopup(
          languageCode: context.read<PreferenceProvider>().language,
          title: t.alert.forgot_password.title,
          description: t.alert.forgot_password.description,
          stackActionsWhenNeeded: true,
          onTapRight: () async {
            var onResult = widget.onResetSucceeded ?? widget.onComplete;
            final onFailure = widget.onResetFailed;
            try {
              await _authProvider.resetPassword();
            } catch (_) {
              onResult = onFailure;
            }
            if (context.mounted && ModalRoute.of(context)?.isCurrent == true) {
              Navigator.of(context).pop();
            }
            if (mounted) onResult?.call();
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
    widget.onResetDialogOpened?.call();
    await reset;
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
          pinLength: _pinLength,
          centerWidget:
              widget.verifyExistingPin == null
                  ? null
                  : PinLengthToggleButton(
                    currentPinLength: _pinLength,
                    onToggle:
                        () => setState(() {
                          _selectedLength = _pinLength == 4 ? 6 : 4;
                          pin = '';
                          errorMessage = '';
                        }),
                  ),
        ),
        if (_isLoading) const Positioned.fill(child: CoconutLoadingOverlay(applyFullScreen: true)),
      ],
    );
  }
}
