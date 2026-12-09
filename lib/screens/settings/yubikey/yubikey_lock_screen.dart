import 'dart:async';

import 'package:coconut_design_system/coconut_design_system.dart' hide CoconutAppBar, CoconutPopup;
import 'package:coconut_lib/coconut_lib.dart' show NetworkType;
import 'package:coconut_wallet/analytics/analytics_screen_names.dart';
import 'package:coconut_wallet/app/router/app_route_names.dart';
import 'package:coconut_wallet/app/router/route_args.dart';
import 'package:coconut_wallet/app_guard.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/security/yubikey_lock_state.dart';
import 'package:coconut_wallet/providers/auth_provider.dart';
import 'package:coconut_wallet/providers/view_model/settings/yubikey_management_view_model.dart';
import 'package:coconut_wallet/providers/view_model/settings/yubikey_recovery_view_model.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/screens/common/yubikey_gate.dart';
import 'package:coconut_wallet/screens/premium/premium_paywall_screen.dart' show PaywallSource;
import 'package:coconut_wallet/screens/premium/premium_subscription_screen.dart';
import 'package:coconut_wallet/screens/settings/pin_setting_screen.dart';
import 'package:coconut_wallet/screens/settings/yubikey/yubikey_add_key_screen.dart';
import 'package:coconut_wallet/screens/settings/yubikey/yubikey_completion.dart';
import 'package:coconut_wallet/screens/settings/yubikey/yubikey_enable_screen.dart';
import 'package:coconut_wallet/screens/settings/yubikey/yubikey_expiry_pause.dart';
import 'package:coconut_wallet/screens/settings/yubikey/yubikey_pin_authentication.dart';
import 'package:coconut_wallet/screens/settings/yubikey/yubikey_recovery_code_screen.dart';
import 'package:coconut_wallet/screens/settings/yubikey/yubikey_recovery_entry.dart';
import 'package:coconut_wallet/screens/settings/yubikey/yubikey_route_attempt.dart';
import 'package:coconut_wallet/services/premium/entitlement_service.dart';
import 'package:coconut_wallet/services/security/yubikey_expiry_notice.dart';
import 'package:coconut_wallet/services/security/yubikey_lock_service.dart';
import 'package:coconut_wallet/services/security/yubikey_subscription.dart';
import 'package:coconut_wallet/ui/coconut/coconut_app_bar.dart';
import 'package:coconut_wallet/ui/coconut/coconut_overlays.dart' show CoconutPopup;
import 'package:coconut_wallet/widgets/common/buttons/single_button.dart';
import 'package:coconut_wallet/widgets/common/loading/loading_indicator.dart';
import 'package:coconut_wallet/widgets/common/overlays/common_bottom_sheets.dart';
import 'package:coconut_wallet/widgets/common/overlays/custom_loading_overlay.dart';
import 'package:coconut_wallet/widgets/features/yubikey/yubikey_expiry_banner.dart';
import 'package:coconut_wallet/widgets/features/yubikey/yubikey_layout.dart';
import 'package:coconut_wallet/widgets/features/yubikey/yubikey_setup_page.dart' show YubikeyReadingNotice;
import 'package:coconut_wallet/widgets/features/yubikey/yubikey_motion.dart';
import 'package:flutter/cupertino.dart' show CupertinoPageRoute;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

class YubikeyLockSettingsButton extends StatelessWidget {
  const YubikeyLockSettingsButton({super.key, required this.premium});

  final EntitlementService? premium;

  @override
  Widget build(BuildContext context) {
    final colors = context.coconutColors;
    final service = YubikeyGate.service;
    final subscription = context.read<YubikeySubscription?>();
    return ListenableBuilder(
      listenable: Listenable.merge([service.snapshot, subscription ?? premium?.state]),
      builder: (context, _) {
        final snapshot = service.snapshot.value;
        final row = yubikeySettingsRow(snapshot, premium, subscription: subscription);
        final copy = t.yubikey_lock.manage;
        final status =
            row.paused
                ? t.yubikey_lock.expiry.paused
                : switch (row.on) {
                  true => copy.on,
                  false => copy.off,
                  null => null,
                };
        return YubikeyNoticeDot(
          show: context.watch<YubikeyExpiryNotice?>()?.showDot ?? false,
          top: 7,
          end: 10,
          child: TweenAnimationBuilder<Color?>(
            tween: ColorTween(end: row.emphasized ? colors.primaryText : colors.tertiaryText),
            duration: yubikeyReduceMotion(context) ? Duration.zero : const Duration(milliseconds: 300),
            builder:
                (context, color, _) => LayoutBuilder(
                  builder:
                      (context, constraints) => SingleButton(
                        key: const ValueKey('settings-yubikey-lock'),
                        title: t.yubikey_lock.title,
                        wrapTitle: true,
                        titleStyle: CoconutTypography.body2_14_Bold.copyWith(color: color),
                        rightElement:
                            status == null
                                ? null
                                : ConstrainedBox(
                                  constraints: BoxConstraints(maxWidth: constraints.maxWidth * .4),
                                  child: Padding(
                                    padding: const EdgeInsetsDirectional.only(start: 8),
                                    child: Text(
                                      status,
                                      textAlign: TextAlign.end,
                                      style: CoconutTypography.body3_12.setColor(colors.secondaryText),
                                    ),
                                  ),
                                ),
                        showRightArrowWithRightElement: true,
                        enableShrinkAnim: true,
                        animationEndValue: .97,
                        buttonPosition: SingleButtonPosition.bottom,
                        onPressed: () {
                          final openPremium =
                              snapshot.state?.pausedForExpiry == true
                                  ? yubikeySettingsRow(
                                    service.snapshot.value,
                                    premium,
                                    subscription: subscription,
                                  ).openPremium
                                  : row.openPremium;
                          if (openPremium && premium != null) {
                            PremiumSubscriptionScreen.open(context, paywallSource: PaywallSource.yubikey);
                          } else {
                            YubikeyLockScreen.open(context);
                          }
                        },
                      ),
                ),
          ),
        );
      },
    );
  }
}

class YubikeyLockScreen extends StatefulWidget {
  const YubikeyLockScreen({super.key});

  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push(CupertinoPageRoute<void>(builder: (_) => const YubikeyLockScreen()));

  @override
  State<YubikeyLockScreen> createState() => _YubikeyLockScreenState();
}

enum _LockApproval { key, recovery }

class _YubikeyLockScreenState extends State<YubikeyLockScreen> {
  late final YubikeyManagementViewModel _model;
  late final AppLifecycleListener _lifecycle;
  YubikeyRouteAttempt? _attempt;
  YubikeyEnrollmentChecklist? _checklistWhileAway;
  ({String message, YubikeyRouteAttempt route})? _pauseStopNotice;
  bool _busy = false;
  bool _resuming = false;
  bool _checkingPause = false;
  bool _wasBackgrounded = false;

  Duration get _fade => yubikeyReduceMotion(context) ? Duration.zero : const Duration(milliseconds: 300);

  @override
  void initState() {
    super.initState();
    _model = YubikeyManagementViewModel(
      lock: YubikeyGate.service,
      auth: context.read<AuthProvider>(),
      wallets: context.read<WalletProvider>(),
      premium: context.read<EntitlementService?>(),
      subscription: context.read<YubikeySubscription?>(),
    );
    _lifecycle = AppLifecycleListener(
      onHide: () => _wasBackgrounded = true,
      onResume: () {
        if (!_wasBackgrounded) return;
        _wasBackgrounded = false;
        unawaited(_model.refresh());
      },
    );
  }

  @override
  void dispose() {
    _attempt?.cancel();
    _pauseStopNotice?.route.dispose();
    _lifecycle.dispose();
    _model.dispose();
    super.dispose();
  }

  Future<void> _openEnrollment() => _routeAction(() async {
    final attempt = YubikeyRouteAttempt(context);
    try {
      if (!_model.subscribed ||
          !await _model.confirmPinStored() ||
          !_model.requirements.allHotWalletsBackedUp ||
          !mounted ||
          !attempt.canOpenRoute()) {
        return;
      }
    } finally {
      attempt.dispose();
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder:
            (_) => ListenableBuilder(
              listenable: _model,
              builder:
                  (context, _) => YubikeyEnableScreen(
                    service: _model.lock,
                    walletsLoaded: () => _model.walletsLoaded,
                    requirements: () => _model.requirements,
                    management: _model,
                    confirmPinStored: _model.confirmPinStored,
                  ),
            ),
      ),
    );
  });

  Future<void> _openWalletBackup(int walletId) => _routeAction(() async {
    final metadata = _model.enrollmentBackupFor(walletId);
    if (metadata == null || ModalRoute.of(context)?.isCurrent != true) return;
    await _runChecklistRoute(
      () => Navigator.of(context).pushNamed<void>(
        AppRouteNames.hotWalletMnemonicBackupGuide,
        arguments: HotWalletMnemonicBackupGuideRouteArgs(
          walletId: walletId,
          secureStorageKey: metadata.secureStorageKey,
          enterPassphraseWhenSigning: metadata.enterPassphraseWhenSigning,
          showWalletCreatedIntro: false,
          continueToAppLockGuide: false,
          returnToPreviousOnExit: true,
        ),
      ),
    );
  });

  Future<void> _openPinSetup() => _routeAction(() async {
    if (!_model.canSetEnrollmentPin) return;
    final attempt = YubikeyRouteAttempt(context);
    try {
      await Future.any([_model.refresh(), attempt.cancelled]);
      if (!mounted || !_model.canSetEnrollmentPin || !attempt.canOpenRoute()) return;
    } finally {
      attempt.dispose();
    }
    await _runChecklistRoute(
      () => CommonBottomSheets.showCustomHeightBottomSheet<void>(
        context: context,
        screenName: AnalyticsScreenNames.appSettingsPinSetSheet,
        heightRatio: 0.9,
        child: const CustomLoadingOverlay(child: PinSettingScreen(useBiometrics: true, popParentOnComplete: false)),
      ),
    );
    // After the sheet closes, only the latest read should keep the checklist disabled.
    if (mounted) unawaited(_model.refreshPin());
  });

  Future<void> _runChecklistRoute(Future<void> Function() open) async {
    // Keep the card visible until the return transition finishes, so its collapse can be seen.
    final origin = ModalRoute.of(context);
    final navigator = Navigator.of(context);
    _checklistWhileAway = _model.enrollmentChecklist;
    try {
      final popped = open();
      TransitionRoute<dynamic>? opened;
      navigator.popUntil((route) {
        if (route != origin && route is TransitionRoute<dynamic>) opened = route;
        return true;
      });
      await popped;
      await opened?.completed;
    } finally {
      if (mounted) setState(() => _checklistWhileAway = null);
    }
  }

  Future<void> _addKey() => _routeAction(() async {
    late final PageRoute<void> route;
    route = yubikeyFadeRoute<void>(
      context,
      background: context.coconutColors.background,
      builder:
          (_) => YubikeyAddKeyScreen(
            model: _model,
            onAdded: (number) async {
              _closeOperationRoute(route);
              if (mounted) {
                showYubikeyCompletionToast(
                  context,
                  t.yubikey_lock.manage.added(key: t.yubikey_lock.key_name(number: number)),
                );
              }
            },
          ),
    );
    await Navigator.of(context).push(route);
    await route.completed;
  });

  Future<void> _recover() => _routeAction(() async {
    if (_model.body == YubikeyLockBody.paused && !_model.showSubscribed) return;
    await _openRecovery(YubikeyRecoveryAction.lostKey);
  });

  Future<void> _openRecovery(YubikeyRecoveryAction action) async {
    final pausing = action == YubikeyRecoveryAction.pause;
    late final PageRoute<void> route;
    route = yubikeyFadeRoute<void>(
      context,
      background: context.coconutColors.background,
      builder:
          (_) => YubikeyRecoveryEntry(
            action: action,
            pauseSubscription: pausing ? _model.subscription : null,
            onCancel: () => _closeOperationRoute(route),
            onPauseStopped:
                pausing
                    ? (message) async {
                      _closeOperationRoute(route);
                      await route.completed;
                      _announcePauseStop(message);
                    }
                    : null,
            onRecovered: () async {
              _closeOperationRoute(route);
              if (!mounted) return;
              final message = pausing ? t.yubikey_lock.expiry.paused_success : t.yubikey_lock.manage.disabled;
              await showYubikeyCompletionToastAfterExit(context, message, route.completed, atBottom: pausing);
            },
          ),
    );
    await Navigator.of(context).push(route);
    await route.completed;
  }

  void _closeOperationRoute(PageRoute<void> route) {
    if (route.isCurrent) {
      route.navigator?.pop();
    } else if (route.isActive) {
      route.navigator?.removeRoute(route);
    }
  }

  Future<void> _repairPin() => _routeAction(() async {
    await restoreYubikeyPinFlag(context);
    if (mounted) await _model.refreshPin();
  });

  Future<void> _routeAction(Future<void> Function() action) async {
    if (_busy || _model.reading) return;
    setState(() => _busy = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _manage({
    String? title,
    String? description,
    String? confirmLabel,
    bool destructive = false,
    bool Function()? allowed,
    required Future<bool> Function(YubikeyLockConfirmation, YubikeyRouteAttempt) change,
    String? success,
  }) => _routeAction(() async {
    bool eligible() => allowed?.call() ?? _model.canManage;
    if (!eligible()) return;
    final attempt = _attempt = YubikeyRouteAttempt(context);
    try {
      if (!attempt.canOpenRoute()) return;
      final approval =
          title == null
              ? _LockApproval.key
              : await _askForApproval(attempt, title, description!, confirmLabel!, destructive: destructive);
      if (approval == null || !attempt.canOpenRoute()) return;
      if (allowed != null && !eligible()) return;
      final hasPin = await _model.confirmPinStored();
      if (!mounted || !attempt.canOpenRoute()) return;
      if (!hasPin || (allowed != null && !eligible())) return;
      final result = await _confirmByKey(attempt, (confirmation) => change(confirmation, attempt));
      if (!mounted) return;
      if (result.isPassed) {
        if (success != null) showYubikeyCompletionToast(context, success);
      } else if (attempt.canOpenRoute() && !_model.lock.snapshot.value.unreadable) {
        if (allowed == null || eligible()) await showYubikeyGateFailure(context, result);
      }
    } finally {
      attempt.dispose();
      _attempt = null;
    }
  });

  Future<YubikeyGateResult> _confirmByKey(
    YubikeyRouteAttempt attempt,
    Future<bool> Function(YubikeyLockConfirmation) change, {
    YubikeyExpiryPause? pause,
  }) => YubikeyGate.confirm(
    context,
    change: change,
    local: (step) {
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
    onConnectionSheetOpened: attempt.ownTopRoute,
  );

  Future<_LockApproval?> _askForApproval(
    YubikeyRouteAttempt attempt,
    String title,
    String description,
    String confirmLabel, {
    bool destructive = false,
    bool pausing = false,
  }) async {
    final route = DialogRoute<_LockApproval>(
      context: context,
      builder: (dialogContext) {
        void close([_LockApproval? approval]) {
          if (ModalRoute.isCurrentOf(dialogContext) == true && attempt.isCurrent()) {
            Navigator.pop(dialogContext, approval);
          }
        }

        final expiry = t.yubikey_lock.expiry;
        return CoconutPopup(
          languageCode: LocaleSettings.currentLocale.languageCode,
          title: title,
          description: description,
          descriptionSpan:
              pausing
                  ? TextSpan(
                    children: [
                      TextSpan(text: expiry.pause_warning, style: const TextStyle(fontWeight: FontWeight.bold)),
                      TextSpan(text: '\n\n$description\n\n${expiry.pause_bonus}'),
                    ],
                  )
                  : null,
          footerAction:
              pausing
                  ? TextButton(
                    onPressed: () => close(_LockApproval.recovery),
                    style: TextButton.styleFrom(
                      foregroundColor: dialogContext.coconutColors.secondaryText,
                      textStyle: CoconutTypography.body2_14_Bold,
                      padding: const EdgeInsets.symmetric(vertical: 6),
                    ),
                    child: Text(expiry.verify_recovery, textAlign: TextAlign.center),
                  )
                  : null,
          stackActionsWhenNeeded: pausing,
          leftButtonText: t.cancel,
          rightButtonText: confirmLabel,
          rightButtonColor: destructive ? dialogContext.coconutColors.danger : null,
          onTapLeft: close,
          onTapRight: () => close(_LockApproval.key),
        );
      },
    );
    attempt.own(route);
    final approval = await Navigator.of(context).push(route);
    await route.completed;
    return approval;
  }

  Future<void> _pause() => _routeAction(() async {
    final subscription = _model.subscription;
    if (subscription == null || !_model.expired || !_model.canManage) return;
    final attempt = _attempt = YubikeyRouteAttempt(context);
    final pause = YubikeyExpiryPause(
      subscription,
      attempt,
      onChecking: (value) {
        if (mounted) setState(() => _checkingPause = value);
      },
    );
    final copy = t.yubikey_lock.expiry;
    try {
      if (!attempt.canOpenRoute()) return;
      final approval = await _askForApproval(
        attempt,
        copy.pause_title,
        copy.pause_description,
        copy.verify_key,
        pausing: true,
      );
      if (approval == null || !attempt.canOpenRoute()) return;
      if (approval == _LockApproval.recovery) {
        pause.dispose();
        await _openRecovery(YubikeyRecoveryAction.pause);
        return;
      }
      if (await pause.untilStopped(_model.confirmPinStored()) != true || !attempt.canOpenRoute()) return;
      final result = await pause.untilStopped(
        _confirmByKey(attempt, (confirmation) => pause.confirm(_model.lock, confirmation), pause: pause),
      );
      if (!mounted || result == null) return;
      if (result.isPassed) {
        showYubikeyCompletionToast(context, copy.paused_success, atBottom: true);
      } else if (attempt.canOpenRoute() && !_model.lock.snapshot.value.unreadable) {
        await showYubikeyGateFailure(context, result);
      }
    } finally {
      final stopped = pause.stopMessage;
      if (stopped != null) _announcePauseStop(stopped);
      pause.dispose();
      attempt.dispose();
      _attempt = null;
    }
  });

  void _announcePauseStop(String message) {
    if (!mounted || _model.body != YubikeyLockBody.on || ModalRoute.isCurrentOf(context) == false) return;
    if (!AppGuard.coverVisibleOf(context)) {
      showYubikeyCompletionToast(context, message);
      return;
    }
    // A completed biometric prompt can return focus before AppGuard removes the cover.
    _pauseStopNotice?.route.dispose();
    setState(() => _pauseStopNotice = (message: message, route: YubikeyRouteAttempt(context)));
  }

  void _showPauseStopAfterCover() {
    final notice = _pauseStopNotice;
    if (notice == null || AppGuard.coverVisibleOf(context, listen: true)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _pauseStopNotice != notice || AppGuard.coverVisibleOf(context)) return;
      _pauseStopNotice = null;
      final current = notice.route.canOpenRoute();
      notice.route.dispose();
      if (current && _model.body == YubikeyLockBody.on) {
        showYubikeyCompletionToast(context, notice.message);
      }
    });
  }

  Future<void> _resume() => _manage(
    allowed: () => _model.canResume,
    change: (confirmation, attempt) async {
      if (!mounted || !attempt.isCurrent()) return false;
      setState(() => _resuming = true);
      try {
        return await _model.lock.resume(
          confirmation,
          mayResume: () => _model.subscribed,
          confirmPinStored: _model.confirmPinStored,
        );
      } finally {
        if (mounted) setState(() => _resuming = false);
      }
    },
    success: t.yubikey_lock.expiry.resumed_success,
  );

  Future<void> _disable([YubikeyCredential? soleKey]) {
    final copy = t.yubikey_lock.manage;
    return _manage(
      title: soleKey == null ? copy.disable_title : copy.last_key_title,
      description:
          soleKey == null ? copy.disable_description : '${copy.last_key_description} ${copy.disable_description}',
      confirmLabel: copy.disable_action,
      destructive: true,
      change: (confirmation, _) => _model.lock.disable(confirmation, onlyIfSoleKey: soleKey?.key.id),
      success: copy.disabled,
    );
  }

  Future<void> _remove(YubikeyCredential key) {
    if (_model.keys.length == 1) return _disable(key);
    final copy = t.yubikey_lock.manage;
    final name = t.yubikey_lock.key_name(number: key.displayNumber);
    return _manage(
      title: copy.remove_title(key: name),
      description: copy.remove_description,
      confirmLabel: copy.remove_action,
      destructive: true,
      change: (confirmation, _) => _model.lock.removeKey(confirmation, credentialId: key.key.id),
      success: copy.removed(key: name),
    );
  }

  Future<void> _replace() {
    final copy = t.yubikey_lock.manage;
    return _manage(
      title: copy.replace_title,
      description: copy.replace_description,
      confirmLabel: copy.replace_action,
      destructive: false,
      change: (confirmation, attempt) async {
        final saved = Completer<bool>();
        var result = false;
        try {
          result = await _model.lock.replaceRecoveryCode(
            confirmation,
            reenterCode: (draft) async {
              if (!attempt.canOpenRoute()) return null;
              return YubikeyRecoveryCodeScreen.show(
                context,
                draft,
                saved: saved.future,
                purpose: YubikeyRecoveryPurpose.replace,
                onRouteOpened: attempt.own,
                onCodeSubmitted: attempt.keepOnCancel,
                onNativeShareChanged: attempt.nativeShareChanged,
              );
            },
          );
          return result;
        } finally {
          saved.complete(result);
        }
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    _showPauseStopAfterCover();
    final colors = context.coconutColors;
    return Scaffold(
      backgroundColor: colors.background,
      appBar: CoconutAppBar.build(context: context, title: t.yubikey_lock.title),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: _model,
          builder: (context, _) {
            final body = _model.body;
            return YubikeyFadeSwap(duration: _fade, child: KeyedSubtree(key: ValueKey(body), child: _body(body)));
          },
        ),
      ),
    );
  }

  Widget _body(YubikeyLockBody body) => switch (body) {
    YubikeyLockBody.loading => const Center(child: InlineLoadingIndicator()),
    YubikeyLockBody.unreadable => ListenableBuilder(
      listenable: _model,
      builder:
          (context, _) => _list([
            _message(t.yubikey_lock.errors.storage_error, reading: _model.reading),
            const SizedBox(height: 16),
            SingleButton(title: t.yubikey_lock.retry, onPressed: _model.unlessReading(_model.refreshLock)),
          ]),
    ),
    YubikeyLockBody.paused => _paused(),
    YubikeyLockBody.off => _off(),
    YubikeyLockBody.on => _on(),
  };

  Widget _list(List<Widget> children, {Widget? footer}) => SizedBox.expand(
    child: Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 500),
        child: CustomScrollView(
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
              sliver: SliverList.list(children: children),
            ),
            if (footer != null)
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                sliver: SliverFillRemaining(
                  hasScrollBody: false,
                  child: Align(alignment: Alignment.bottomCenter, child: footer),
                ),
              ),
          ],
        ),
      ),
    ),
  );

  Widget _message(String text, {bool reading = false}) {
    final style = CoconutTypography.body1_16.setColor(context.coconutColors.secondaryText);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
      child: reading ? YubikeyReadingNotice(reference: text, style: style) : Text(text, style: style),
    );
  }

  Widget _lockSwitch({required bool on, VoidCallback? change}) {
    final colors = context.coconutColors;
    final copy = t.yubikey_lock.manage;
    return SingleButton(
      title: on ? copy.on : copy.off,
      rightElement: Semantics(
        enabled: change != null,
        label: t.yubikey_lock.title,
        child: IgnorePointer(
          ignoring: change == null,
          child: CoconutSwitch(
            isOn: on,
            onChanged: (_) => change?.call(),
            scale: .75,
            activeTrackColor: colors.switchActiveTrack,
            activeThumbColor: colors.switchActiveThumb,
            inactiveTrackColor: colors.switchInactiveTrack,
            inactiveThumbColor: colors.switchInactiveThumb,
          ),
        ),
      ),
    );
  }

  Widget _off() {
    final copy = t.yubikey_lock;
    final requirements = _model.requirements;
    return _list([
      _lockSwitch(
        on: false,
        change:
            !_busy && requirements.subscriptionIsActive && requirements.hasPin && requirements.allHotWalletsBackedUp
                ? _openEnrollment
                : null,
      ),
      const SizedBox(height: 12),
      _message(copy.manage.off_description),
      if (!requirements.subscriptionIsActive) _message(copy.premium_required),
      if (!_model.walletsLoaded) _message(copy.wallets_loading),
      _enrollmentChecklist(),
      ..._pinNotices(showMissingPin: false),
    ]);
  }

  Widget _enrollmentChecklist() {
    final checklist = _model.walletsLoaded ? _checklistWhileAway ?? _model.enrollmentChecklist : null;
    final copy = t.yubikey_lock.before_enabling;
    final colors = context.coconutColors;
    final canAct = !_busy && !_model.reading;
    final duration = _fade;
    final needsPin = checklist?.needsPin == true;
    final pinTask = _enrollmentTask(
      label: copy.password,
      status: copy.set_up,
      done: false,
      onTap: canAct && needsPin ? _openPinSetup : null,
    );
    return YubikeyFadeSwap(
      key: const ValueKey('yubikey-enrollment-checklist-slot'),
      alignment: Alignment.topCenter,
      duration: duration,
      transitionBuilder: _checklistTransition,
      child:
          checklist == null
              ? const SizedBox.shrink(key: ValueKey(false))
              : Column(
                key: const ValueKey(true),
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Material(
                    color: colors.surface,
                    borderRadius: BorderRadius.circular(16),
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
                          child: Semantics(
                            header: true,
                            child: Text(
                              copy.title,
                              style: CoconutTypography.body1_16_Bold.setColor(colors.primaryText),
                            ),
                          ),
                        ),
                        for (final wallet in checklist.wallets)
                          _enrollmentTask(
                            label: wallet.name,
                            status: wallet.backedUp ? t.done : copy.backup,
                            done: wallet.backedUp,
                            onTap: canAct && !wallet.backedUp ? () => _openWalletBackup(wallet.id) : null,
                          ),
                        if (duration != Duration.zero)
                          AnimatedCrossFade(
                            duration: duration,
                            firstCurve: const Interval(0, .55, curve: Curves.easeOut),
                            crossFadeState: needsPin ? CrossFadeState.showFirst : CrossFadeState.showSecond,
                            firstChild: pinTask,
                            secondChild: const SizedBox.shrink(),
                          )
                        else if (needsPin)
                          pinTask,
                        const SizedBox(height: 4),
                      ],
                    ),
                  ),
                  _message(copy.reason),
                ],
              ),
    );
  }

  static Widget _checklistTransition(Widget child, Animation<double> animation) =>
      SizeTransition(sizeFactor: animation, axisAlignment: -1, child: yubikeyFadeTransition(child, animation));

  Widget _enrollmentTask({
    required String label,
    required String status,
    required bool done,
    required VoidCallback? onTap,
  }) {
    final colors = context.coconutColors;
    final statusStyle = CoconutTypography.body2_14_Bold.setColor(
      done || onTap == null ? colors.secondaryText : colors.primaryText,
    );
    final titleStyle = CoconutTypography.body2_14.setColor(colors.primaryText);
    final title = Text(label, style: titleStyle);
    final trailing = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(child: Text(status, textAlign: TextAlign.end, style: statusStyle)),
        const SizedBox(width: 4),
        Icon(done ? Icons.check : Icons.chevron_right, size: 18, color: done ? colors.success : statusStyle.color),
      ],
    );
    return InkWell(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: LayoutBuilder(
          builder: (context, constraints) {
            const gap = 8.0;
            const iconAndGap = 22.0;
            final titleWidth = measureYubikeyText(context, label, titleStyle, double.infinity).width;
            final trailingWidth = measureYubikeyText(context, status, statusStyle, double.infinity).width + iconAndGap;
            if (titleWidth + gap + trailingWidth > constraints.maxWidth) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  title,
                  const SizedBox(height: 4),
                  Align(alignment: AlignmentDirectional.centerEnd, child: trailing),
                ],
              );
            }
            return Row(children: [Expanded(child: title), const SizedBox(width: gap), trailing]);
          },
        ),
      ),
    );
  }

  List<Widget> _pinNotices({bool showMissingPin = true}) {
    final copy = t.yubikey_lock;
    final reading = _model.reading;
    return switch (_model.pin) {
      YubikeyPinAccess.absent when showMissingPin => [_message(copy.pin_required, reading: reading)],
      YubikeyPinAccess.unknown => [
        _message(copy.errors.storage_error, reading: reading),
        SingleButton(title: copy.retry, onPressed: _model.unlessReading(_model.refreshPin)),
      ],
      YubikeyPinAccess.flagMismatch => [
        _message(copy.manage.pin_flag_mismatch, reading: reading),
        SingleButton(
          title: copy.manage.verify_existing_pin,
          onPressed: _model.unlessReading(_busy ? null : _repairPin),
        ),
      ],
      _ => const [],
    };
  }

  Widget _on() {
    final copy = t.yubikey_lock.manage;
    final keys = _model.keys;
    final manage = !_busy && _model.canManage;
    final atLimit = keys.length >= YubikeyLockService.maximumKeys;
    return _list([
      _lockSwitch(on: true, change: manage ? _disable : null),
      _noticeSlot(
        _model.expired || _checkingPause
            ? YubikeyExpiryNoticeLine(
              key: const ValueKey(YubikeyExpiryBanner.expired),
              kind: YubikeyExpiryBanner.expired,
              message: t.yubikey_lock.expiry.expired_description,
              actions: [
                _noticeAction(t.yubikey_lock.expiry.resubscribe, _resubscribe),
                _noticeAction(
                  t.yubikey_lock.expiry.pause,
                  manage ? _pause : null,
                  primary: false,
                  status: _pauseProgress(),
                ),
              ],
            )
            : null,
      ),
      ..._pinNotices(),
      const SizedBox(height: 24),
      Text(copy.registered_keys, style: CoconutTypography.body1_16_Bold.setColor(context.coconutColors.primaryText)),
      const SizedBox(height: 10),
      _YubikeyKeyControls(
        key: const ValueKey(#keyControls),
        duration: _fade,
        items: [
          for (final key in keys) _keyRow(key, manage),
          if (atLimit)
            KeyedSubtree(key: const ValueKey(#keyLimit), child: _message(copy.key_limit))
          else if (_model.showSubscribed)
            Padding(
              key: const ValueKey(#addKey),
              padding: const EdgeInsets.only(top: 8),
              child: SingleButton(title: copy.add_key, onPressed: manage && _model.subscribed ? _addKey : null),
            ),
          if (keys.length == 1) KeyedSubtree(key: const ValueKey(#spareKey), child: _message(copy.spare_key)),
        ],
      ),
      const SizedBox(height: 12),
      SingleButton(title: copy.replace_code, onPressed: manage ? _replace : null),
    ], footer: _lostKeyLink());
  }

  Widget _paused() {
    final copy = t.yubikey_lock.expiry;
    final subscribed = _model.showSubscribed;
    final resume = !_busy && _model.canResume ? _resume : null;
    return _list([
      _message(t.yubikey_lock.manage.paused_description),
      _noticeSlot(
        !subscribed
            ? null
            : NetworkType.currentNetworkType == NetworkType.regtest
            ? SingleButton(
              key: const ValueKey(#regtestResume),
              title: copy.resume,
              rightElement: _resumeProgress(),
              onPressed: resume,
            )
            : YubikeyExpiryNoticeLine(
              key: const ValueKey(YubikeyExpiryBanner.renewal),
              kind: YubikeyExpiryBanner.renewal,
              message: copy.renewal_description,
              actions: [_noticeAction(copy.resume, resume, status: _resumeProgress())],
            ),
      ),
      if (subscribed) ..._pinNotices(),
    ], footer: subscribed ? _lostKeyLink() : null);
  }

  Widget _noticeSlot(Widget? line) => AnimatedSize(
    duration: _fade,
    alignment: Alignment.topCenter,
    child: YubikeyFadeSwap(
      duration: _fade,
      alignment: Alignment.topCenter,
      child: line ?? const SizedBox.shrink(key: ValueKey(#noExpiryNotice)),
    ),
  );

  Widget _pauseProgress() => SizedBox.square(
    dimension: 16,
    child: YubikeyFadeSwap(
      duration: _fade,
      child:
          _checkingPause
              ? const InlineLoadingIndicator(
                key: ValueKey('yubikey-pause-progress'),
                radius: 8,
                padding: EdgeInsets.zero,
              )
              : const SizedBox.shrink(key: ValueKey(#noPauseProgress)),
    ),
  );

  Widget _resumeProgress() => SizedBox.square(
    dimension: 16,
    child:
        _resuming || _model.reading
            ? const InlineLoadingIndicator(
              key: ValueKey('yubikey-resume-progress'),
              radius: 8,
              padding: EdgeInsets.zero,
            )
            : null,
  );

  Widget _noticeAction(String label, VoidCallback? action, {bool primary = true, Widget? status}) => TextButton(
    onPressed: _busy || _model.reading ? null : action,
    style: TextButton.styleFrom(
      foregroundColor: primary ? context.coconutColors.primaryText : context.coconutColors.secondaryText,
      textStyle: CoconutTypography.body2_14_Bold,
    ),
    child:
        status == null
            ? Text(label, textAlign: TextAlign.center)
            : Row(
              mainAxisSize: MainAxisSize.min,
              children: [Flexible(child: Text(label, textAlign: TextAlign.center)), const SizedBox(width: 8), status],
            ),
  );

  Future<void> _resubscribe() => _routeAction(() async {
    if (_model.expired && _model.premium != null && ModalRoute.isCurrentOf(context) != false) {
      await PremiumSubscriptionScreen.open(context, paywallSource: PaywallSource.yubikey);
    }
  });

  Widget _lostKeyLink() => TextButton(
    onPressed: _model.unlessReading(_busy ? null : _recover),
    style: TextButton.styleFrom(
      foregroundColor: context.coconutColors.secondaryText,
      textStyle: CoconutTypography.body2_14_Bold,
    ),
    child: Text(t.yubikey_lock.manage.lost_all_keys, textAlign: TextAlign.center),
  );

  Widget _keyRow(YubikeyCredential key, bool manage) {
    final copy = t.yubikey_lock;
    final colors = context.coconutColors;
    final date = DateFormat(copy.manage.registered_on_format, 'en_US').format(key.createdAt.toLocal());
    final title = copy.key_name(number: key.displayNumber);
    final registeredOn = copy.manage.registered_on(date: date);
    final style = CoconutTypography.body2_14.setColor(colors.primaryText);
    final action = TextButton(
      onPressed: manage ? () => _remove(key) : null,
      style: TextButton.styleFrom(foregroundColor: colors.dangerText, textStyle: CoconutTypography.body2_14_Bold),
      child: Text(copy.manage.remove_action),
    );
    return Padding(
      key: ValueKey(key.key.id),
      padding: const EdgeInsets.only(bottom: 4),
      child: DecoratedBox(
        decoration: BoxDecoration(color: colors.surface, borderRadius: BorderRadius.circular(16)),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final actionWidth =
                  measureYubikeyText(
                    context,
                    copy.manage.remove_action,
                    CoconutTypography.body2_14_Bold,
                    constraints.maxWidth,
                  ).width +
                  32;
              final wordWidth = '$title $registeredOn'
                  .split(' ')
                  .map((word) => measureYubikeyText(context, word, style, double.infinity).width)
                  .reduce((a, b) => a > b ? a : b);
              if (wordWidth + actionWidth + 8 > constraints.maxWidth) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SizedBox(height: 8),
                    Text(title, style: style),
                    Text(registeredOn, style: style),
                    Align(alignment: AlignmentDirectional.centerEnd, child: action),
                  ],
                );
              }
              return Row(
                children: [
                  Expanded(child: Text('$title · $registeredOn', style: style)),
                  const SizedBox(width: 8),
                  action,
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// Collapse each outgoing row in place so the controls below follow its changing height.
class _YubikeyKeyControls extends StatefulWidget {
  const _YubikeyKeyControls({super.key, required this.items, required this.duration});

  final List<Widget> items;
  final Duration duration;

  @override
  State<_YubikeyKeyControls> createState() => _YubikeyKeyControlsState();
}

class _YubikeyKeyControlsState extends State<_YubikeyKeyControls> {
  final _list = GlobalKey<AnimatedListState>();

  @override
  void didUpdateWidget(covariant _YubikeyKeyControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    final list = _list.currentState;
    if (list == null) return;
    final oldKeys = oldWidget.items.map((item) => item.key).toSet();
    final newKeys = widget.items.map((item) => item.key).toSet();
    for (final (index, item) in oldWidget.items.indexed.toList().reversed) {
      if (newKeys.contains(item.key)) continue;
      list.removeItem(
        index,
        (_, animation) =>
            _transition(animation, ExcludeFocus(child: ExcludeSemantics(child: IgnorePointer(child: item)))),
        duration: widget.duration,
      );
    }
    for (final (index, item) in widget.items.indexed) {
      if (!oldKeys.contains(item.key)) list.insertItem(index, duration: widget.duration);
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedList(
    key: _list,
    padding: EdgeInsets.zero,
    shrinkWrap: true,
    primary: false,
    physics: const NeverScrollableScrollPhysics(),
    initialItemCount: widget.items.length,
    itemBuilder: (_, index, animation) => _transition(animation, widget.items[index]),
  );

  Widget _transition(Animation<double> animation, Widget item) {
    // Incoming and outgoing heights change together. Fade only at full height.
    const heightStart = .22;
    const heightEnd = 1 - heightStart;
    final size = animation.drive(CurveTween(curve: const Interval(heightStart, heightEnd, curve: Curves.easeInOut)));
    final opacity = animation.drive(CurveTween(curve: const Interval(heightEnd, 1, curve: Curves.easeInOut)));
    return SizeTransition(sizeFactor: size, axisAlignment: -1, child: yubikeyFadeTransition(item, opacity));
  }
}
