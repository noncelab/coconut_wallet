import 'dart:async';
import 'dart:math' as math;

import 'package:coconut_design_system/coconut_design_system.dart' hide CoconutAppBar;
import 'package:coconut_wallet/app_guard.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/providers/auth_provider.dart';
import 'package:coconut_wallet/providers/view_model/settings/yubikey_recovery_view_model.dart';
import 'package:coconut_wallet/screens/common/yubikey_gate.dart';
import 'package:coconut_wallet/screens/settings/yubikey/yubikey_expiry_pause.dart';
import 'package:coconut_wallet/screens/settings/yubikey/yubikey_pin_authentication.dart';
import 'package:coconut_wallet/screens/settings/yubikey/yubikey_route_attempt.dart';
import 'package:coconut_wallet/services/security/yubikey_subscription.dart';
import 'package:coconut_wallet/services/security/yubikey_recovery_code.dart';
import 'package:coconut_wallet/ui/coconut/coconut_app_bar.dart';
import 'package:coconut_wallet/widgets/common/icon/coconut_logo_icon.dart';
import 'package:coconut_wallet/widgets/common/loading/loading_indicator.dart';
import 'package:coconut_wallet/widgets/features/yubikey/yubikey_layout.dart';
import 'package:coconut_wallet/widgets/features/yubikey/yubikey_motion.dart';
import 'package:coconut_wallet/widgets/features/yubikey/yubikey_recovery_input.dart';
import 'package:coconut_wallet/widgets/features/yubikey/yubikey_setup_page.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

/// Used inside the startup lock screen and as the body of the management recovery route.
class YubikeyRecoveryEntry extends StatefulWidget {
  const YubikeyRecoveryEntry({
    super.key,
    required this.onCancel,
    required this.onRecovered,
    this.onRecoveryNotSaved,
    this.local,
    this.repairPin,
    this.action = YubikeyRecoveryAction.lostKey,
    this.pauseSubscription,
    this.onPauseStopped,
  }) : assert(action != YubikeyRecoveryAction.pause || (pauseSubscription != null && onPauseStopped != null));

  final VoidCallback onCancel;
  final Future<void> Function() onRecovered;
  final Future<void> Function()? onRecoveryNotSaved;
  final Future<bool> Function(YubikeyLocalStep, VoidCallback onResetDialogOpened)? local;
  final Future<bool> Function()? repairPin;
  final YubikeyRecoveryAction action;
  final YubikeySubscription? pauseSubscription;
  final Future<void> Function(String message)? onPauseStopped;

  @override
  State<YubikeyRecoveryEntry> createState() => _YubikeyRecoveryEntryState();
}

class _YubikeyRecoveryEntryState extends State<YubikeyRecoveryEntry> {
  final _input = TextEditingController();
  final _focus = FocusNode();
  late final YubikeyRecoveryViewModel _model;
  late final AppLifecycleListener _lifecycle;
  bool _covered = false;
  bool _repairing = false;
  YubikeyRouteAttempt? _attempt;
  bool _backgrounded = false;
  bool _restoreFocus = false;
  bool _restoreKeyboard = false;
  bool _closingPause = false;
  bool _pauseCheckScheduled = false;

  @override
  void initState() {
    super.initState();
    _model = YubikeyRecoveryViewModel(YubikeyGate.service, context.read<AuthProvider>(), action: widget.action);
    final state = WidgetsBinding.instance.lifecycleState;
    _covered = state != null && state != AppLifecycleState.resumed;
    _backgrounded = _isBackgrounded(state);
    _lifecycle = AppLifecycleListener(onStateChange: _visibilityChanged);
    widget.pauseSubscription?.addListener(_checkIdlePause);
    if (_backgrounded) {
      _model.foregroundChanged(false);
    } else {
      unawaited(_model.refresh());
    }
  }

  static bool _isBackgrounded(AppLifecycleState? state) =>
      state == AppLifecycleState.hidden || state == AppLifecycleState.paused || state == AppLifecycleState.detached;

  void _visibilityChanged(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive && !_covered && _focus.hasFocus) {
      _restoreFocus = true;
      _restoreKeyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
    }
    final covered = state != AppLifecycleState.resumed;
    if (_covered != covered) setState(() => _covered = covered);
    if (_isBackgrounded(state) && !_backgrounded) {
      _backgrounded = true;
      _forgetInputAndAttempt();
      _model.foregroundChanged(false);
    } else if (state == AppLifecycleState.resumed && _backgrounded) {
      _backgrounded = false;
      _model.foregroundChanged(true);
    }
  }

  void _restoreCodeFocus() {
    final guarded = AppGuard.coverVisibleOf(context, listen: true);
    final current = ModalRoute.isCurrentOf(context) != false;
    if (!current) _restoreFocus = false;
    if (!_restoreFocus || _covered || guarded) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_restoreFocus || _covered || AppGuard.coverVisibleOf(context)) return;
      _restoreFocus = false;
      if (ModalRoute.isCurrentOf(context) == false || !_model.canSubmit) return;
      _focus.requestFocus();
      // Preserve focus without reopening an IME the user had already dismissed.
      if (!_restoreKeyboard) _focus.consumeKeyboardToken();
    });
  }

  void _clear() {
    _input.clear();
    _focus.unfocus();
  }

  void _forgetInputAndAttempt() {
    _restoreFocus = false;
    _clear();
    _attempt?.cancel();
  }

  void _leave() {
    _forgetInputAndAttempt();
    widget.onCancel();
  }

  void _checkIdlePause() {
    if (!mounted || _attempt != null || _closingPause || _pauseCheckScheduled || _covered) return;
    if (widget.pauseSubscription?.confirmsRenewal != true) return;
    _pauseCheckScheduled = true;
    final binding = WidgetsBinding.instance;
    binding.addPostFrameCallback((_) {
      _pauseCheckScheduled = false;
      if (!mounted ||
          _attempt != null ||
          _closingPause ||
          _covered ||
          AppGuard.coverVisibleOf(context) ||
          ModalRoute.isCurrentOf(context) == false) {
        return;
      }
      if (widget.pauseSubscription?.confirmsRenewal == true) {
        unawaited(_closePause(t.yubikey_lock.expiry.pause_renewed));
      }
    });
    binding.ensureVisualUpdate();
  }

  Future<void> _closePause(String message) async {
    if (_closingPause) return;
    _closingPause = true;
    _forgetInputAndAttempt();
    await widget.onPauseStopped?.call(message);
  }

  Future<void> _repair() async {
    if (_repairing) return;
    setState(() => _repairing = true);
    try {
      await (widget.repairPin?.call() ?? restoreYubikeyPinFlag(context));
      if (mounted) await _model.refresh();
    } finally {
      if (mounted) setState(() => _repairing = false);
    }
  }

  Future<void> _submit() async {
    final code = _input.text;
    if (_attempt != null || code.isEmpty || !_model.canSubmit) return;
    final subscription = widget.action == YubikeyRecoveryAction.pause ? widget.pauseSubscription : null;
    if (subscription?.confirmsRenewal == true) {
      await _closePause(t.yubikey_lock.expiry.pause_renewed);
      return;
    }
    _clear();
    final attempt = _attempt = YubikeyRouteAttempt(context);
    final pause = subscription == null ? null : YubikeyExpiryPause(subscription, attempt);
    final onRecovered = widget.onRecovered;
    final onRecoveryNotSaved = widget.onRecoveryNotSaved;
    try {
      final submission = _model.submit(
        code,
        () => YubikeyGate.confirm(
          context,
          recoveryCode: code,
          change:
              (confirmation) =>
                  pause == null ? _model.lock.disable(confirmation) : pause.confirm(_model.lock, confirmation),
          local: (step) {
            final start = widget.local;
            if (start != null) return start(step, () => attempt.ownTopRoute(dismissOnCancel: false));
            if (pause != null) return pause.authenticateLocal(context, step);
            return requireYubikeyLocalAuth(
              context,
              step,
              onPinSheetOpened: attempt.ownTopRoute,
              onPinSheetCancelled: attempt.cancel,
            );
          },
          isCurrent: attempt.isCurrent,
          cancelled: attempt.cancelled,
        ),
      );
      final result = pause == null ? await submission : await pause.untilStopped(submission);
      if (result?.isPassed == true) {
        await onRecovered();
        return;
      }
      final stopped = pause?.stopMessage;
      if (mounted && stopped != null && ModalRoute.isCurrentOf(context) != false) {
        await _closePause(stopped);
        return;
      }
      await onRecoveryNotSaved?.call();
      if (result != null &&
          mounted &&
          attempt.canOpenRoute() &&
          !_model.unreadable &&
          _model.pin == YubikeyPinAccess.ready) {
        await showYubikeyGateFailure(context, result);
      }
    } finally {
      pause?.dispose();
      attempt.dispose();
      _attempt = null;
      _checkIdlePause();
    }
  }

  @override
  void dispose() {
    _attempt?.cancel();
    widget.pauseSubscription?.removeListener(_checkIdlePause);
    _lifecycle.dispose();
    _model.dispose();
    _input.clear();
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _restoreCodeFocus();
    _checkIdlePause();
    final colors = context.coconutColors;
    final copy = t.yubikey_lock.manage;
    final titleStyle = CoconutTypography.body1_16.setColor(colors.primaryText);
    final titleWidth = math.max(1.0, MediaQuery.sizeOf(context).width - 128);
    final titleHeight = measureYubikeyText(context, copy.recover_title, titleStyle, titleWidth).height;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          _forgetInputAndAttempt();
        } else {
          _leave();
        }
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          ExcludeFocus(
            excluding: _covered,
            child: ExcludeSemantics(
              excluding: _covered,
              child: IgnorePointer(
                ignoring: _covered,
                child: Opacity(
                  opacity: _covered ? 0 : 1,
                  child: Scaffold(
                    backgroundColor: colors.background,
                    appBar: CoconutAppBar.build(
                      context: context,
                      height: math.max(56, titleHeight + 16),
                      showBackOnRoot: true,
                      customTitle: SizedBox(
                        width: titleWidth,
                        child: Text(copy.recover_title, maxLines: 4, style: titleStyle, textAlign: TextAlign.center),
                      ),
                      onBackPressed: _leave,
                    ),
                    body: SafeArea(child: ListenableBuilder(listenable: _model, builder: _buildForm)),
                  ),
                ),
              ),
            ),
          ),
          if (_covered) ColoredBox(color: colors.background, child: const Center(child: CoconutLogoIcon())),
        ],
      ),
    );
  }

  Widget _buildForm(BuildContext context, Widget? _) {
    final copy = t.yubikey_lock.manage;
    final expiry = t.yubikey_lock.expiry;
    final pausing = widget.action == YubikeyRecoveryAction.pause;
    final colors = context.coconutColors;
    final pin = _model.pin;
    final failed = _model.unreadable || pin == YubikeyPinAccess.unknown;
    final missing = _model.hasRecoveryTarget && pin == YubikeyPinAccess.absent;
    final mismatch = _model.hasRecoveryTarget && pin == YubikeyPinAccess.flagMismatch;
    final message =
        failed
            ? t.yubikey_lock.errors.storage_error
            : missing
            ? (_model.canRecommendReinstall ? copy.recover_no_pin : t.yubikey_lock.pin_required)
            : mismatch
            ? copy.pin_flag_mismatch
            : !_model.hasRecoveryTarget
            ? copy.off
            : (pausing ? expiry.pause_recovery_description : copy.recover_description);
    final compactInsets = MediaQuery.sizeOf(context).width < 360 && MediaQuery.textScalerOf(context).scale(16) > 24;
    final messageStyle = CoconutTypography.body1_16.setColor(colors.secondaryText);
    return YubikeySetupForm(
      horizontalInset: compactInsets ? 12 : YubikeySetupForm.horizontalPadding,
      content: [
        if (_model.reading && !_model.canEnterCode)
          YubikeyReadingNotice(reference: pin == null ? '' : message, style: messageStyle)
        else if (pin != null)
          Text(message, style: messageStyle),
        if (_model.canEnterCode) ...[
          const SizedBox(height: 24),
          YubikeyRecoveryInput(
            controller: _input,
            focusNode: _focus,
            enabled: _model.canSubmit,
            onChanged: (_) {
              _model.clearError();
              setState(() {});
            },
          ),
          const SizedBox(height: 10),
          _notice(context),
        ],
      ],
      actionLabel:
          failed
              ? t.yubikey_lock.retry
              : mismatch
              ? copy.verify_existing_pin
              : _model.canEnterCode
              ? (pausing ? expiry.pause : copy.recover_action)
              : null,
      onAction: _model.unlessReading(
        failed
            ? _model.refresh
            : mismatch
            ? (_repairing ? null : _repair)
            : _model.canSubmit && _input.text.isNotEmpty
            ? _submit
            : null,
      ),
    );
  }

  Widget _notice(BuildContext context) {
    final settings = widget.local == null;
    final submitting = settings && _model.submitting;
    const spinnerRadius = 8.0;
    final copy = t.yubikey_lock.manage;
    final wait = _model.status.wait;
    final seconds = (wait.inMicroseconds / Duration.microsecondsPerSecond).ceil();
    final time = '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
    final format = t.yubikey_lock.recovery.invalid_format;
    final failures = _model.status.failures;
    final count = (5 - failures).clamp(1, 4);
    final wrong = copy.recover_incorrect(count: count);
    final remaining = copy.recover_attempts_left(count: count);
    final hasError =
        wait > Duration.zero ||
        _model.error == YubikeyRecoveryFailure.invalidFormat ||
        _model.error == YubikeyRecoveryFailure.incorrect;
    final message =
        wait > Duration.zero
            ? copy.recover_wait(time: time)
            : switch (_model.error) {
              YubikeyRecoveryFailure.invalidFormat => format,
              YubikeyRecoveryFailure.incorrect when failures > 0 && failures < 5 => wrong,
              _ when failures > 0 && failures < 5 => remaining,
              _ => '',
            };
    final colors = context.coconutColors;
    final style = CoconutTypography.body2_14.setColor(hasError ? colors.dangerText : colors.secondaryText);
    return LayoutBuilder(
      builder: (context, constraints) {
        final textHeight = [format, wrong, remaining, copy.recover_wait(time: '60:00')]
            .map((label) => measureYubikeyText(context, label, style, constraints.maxWidth).height)
            .reduce((a, b) => a > b ? a : b);
        final height = settings ? math.max(textHeight, spinnerRadius * 2) : textHeight;
        if (settings && _model.completed) return SizedBox(height: height);
        if (_model.reading && wait == Duration.zero && !submitting) {
          return ConstrainedBox(
            constraints: BoxConstraints(minHeight: height),
            child: YubikeyReadingNotice(reference: '', style: style),
          );
        }
        final notice = YubikeyFadeSwap(
          duration: yubikeyReduceMotion(context) ? Duration.zero : const Duration(milliseconds: 300),
          alignment: AlignmentDirectional.topStart,
          child: Semantics(key: ValueKey(message), liveRegion: true, child: Text(message, style: style)),
        );
        return ConstrainedBox(
          constraints: BoxConstraints(minHeight: height),
          child:
              settings
                  ? Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: notice),
                      if (submitting)
                        const Padding(
                          padding: EdgeInsetsDirectional.only(start: 8),
                          child: InlineLoadingIndicator(padding: EdgeInsets.zero, radius: spinnerRadius),
                        ),
                    ],
                  )
                  : notice,
        );
      },
    );
  }
}
