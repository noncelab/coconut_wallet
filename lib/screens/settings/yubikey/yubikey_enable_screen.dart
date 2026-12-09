import 'dart:async';
import 'dart:math' show max;

import 'package:coconut_design_system/coconut_design_system.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/providers/auth_provider.dart';
import 'package:coconut_wallet/providers/view_model/settings/yubikey_management_view_model.dart';
import 'package:coconut_wallet/repository/secure_storage/yubikey_lock_repository.dart';
import 'package:coconut_wallet/screens/common/flutter_hot_wallet_authenticator.dart';
import 'package:coconut_wallet/screens/common/yubikey_connection.dart';
import 'package:coconut_wallet/screens/settings/yubikey/yubikey_recovery_code_screen.dart';
import 'package:coconut_wallet/screens/settings/yubikey/yubikey_route_attempt.dart';
import 'package:coconut_wallet/services/security/yubikey_lock_service.dart';
import 'package:coconut_wallet/services/security/yubikey_platform.dart';
import 'package:coconut_wallet/utils/vibration_util.dart';
import 'package:coconut_wallet/widgets/common/loading/loading_indicator.dart';
import 'package:coconut_wallet/widgets/features/yubikey/yubikey_motion.dart';
import 'package:coconut_wallet/widgets/features/yubikey/yubikey_registration_guide.dart';
import 'package:coconut_wallet/widgets/features/yubikey/yubikey_setup_page.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';

class YubikeyEnableScreen extends StatefulWidget {
  const YubikeyEnableScreen({
    super.key,
    required this.service,
    required this.requirements,
    this.authenticateLocal,
    this.walletsLoaded,
    this.confirmPinStored,
    this.management,
  });

  final YubikeyLockService service;
  final YubikeyEnrollmentRequirements Function() requirements;
  final Future<bool> Function(BuildContext context)? authenticateLocal;
  final bool Function()? walletsLoaded;
  final Future<bool> Function()? confirmPinStored;
  final YubikeyManagementViewModel? management;

  @override
  State<YubikeyEnableScreen> createState() => _YubikeyEnableScreenState();
}

class _YubikeyEnableScreenState extends State<YubikeyEnableScreen> {
  late final AppLifecycleListener _lifecycle;
  _EnableAttempt? _attempt;
  _EnableAttempt? _localAuthAttempt;
  String? _error;
  GlobalKey? _noticeKey;
  ({Size viewportSize, TextScaler textScaler})? _noticeLayout;
  double _noticeMinHeight = 0;
  bool _showCancellation = false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        if (state == AppLifecycleState.detached ||
            (_attempt?.recoveryOpen != true &&
                (state == AppLifecycleState.hidden || state == AppLifecycleState.paused))) {
          _cancel();
        }
      },
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final layout = (viewportSize: MediaQuery.sizeOf(context), textScaler: MediaQuery.textScalerOf(context));
    if (_noticeLayout != layout) {
      _noticeLayout = layout;
      // The next attempt measures the notice again in the new layout.
      _noticeMinHeight = 0;
    }
  }

  bool get _checkingEligibility => widget.management?.reading == true;

  bool get _eligibilityUnreadable =>
      widget.management?.pin == YubikeyPinAccess.unknown || widget.management?.body == YubikeyLockBody.unreadable;

  List<String> _missingRequirements() {
    final copy = t.yubikey_lock;
    final requirements = widget.requirements();
    return [
      if (!requirements.subscriptionIsActive) copy.premium_required,
      if (!_checkingEligibility)
        if (_eligibilityUnreadable) copy.errors.storage_error else if (!requirements.hasPin) copy.pin_required,
      if (widget.walletsLoaded?.call() == false)
        copy.wallets_loading
      else if (!requirements.allHotWalletsBackedUp)
        copy.backup_required,
    ];
  }

  bool _isCurrent(_EnableAttempt attempt) =>
      mounted && identical(_attempt, attempt) && !attempt.cancelled && ModalRoute.of(context)?.isActive != false;

  void _cancel() {
    final attempt = _attempt;
    if (attempt == null || attempt.cancelled) return;
    attempt.cancelled = true;
    attempt.cancelConnection?.call();
    attempt.localAuthCancelled.complete(false);
    scheduleMicrotask(() {
      final navigator = attempt.localAuthNavigator.currentState;
      if (navigator != null && navigator.mounted && navigator.canPop()) navigator.pop();
    });
  }

  Future<bool> _authenticateLocal(
    _EnableAttempt attempt,
    YubikeyConnection connection,
    YubikeyRouteAttempt origin,
  ) async {
    setState(() => _localAuthAttempt = attempt);
    try {
      // The existing authenticator checks its context after biometrics. Its PIN sheet and
      // context belong to this attempt, so a cancellation removes both from the screen.
      await WidgetsBinding.instance.endOfFrame;
      await connection.close();
      final localContext = attempt.localAuthContext.currentContext;
      if (!mounted ||
          localContext == null ||
          !localContext.mounted ||
          !connection.isCurrent() ||
          !origin.canOpenRoute() ||
          _checkingEligibility ||
          _missingRequirements().isNotEmpty) {
        return false;
      }
      vibrateLight();
      return await Future.any([
        widget.authenticateLocal?.call(localContext) ??
            FlutterHotWalletAuthenticator(
              localContext,
              requireStoredPin: true,
              onPinSheetOpened: () => setState(() => attempt.pinSheetOpen = true),
              isCurrent: () => origin.canOpenRoute() && _isCurrent(attempt),
            ).authenticate(),
        attempt.localAuthCancelled.future,
        origin.cancelled.then((_) => false),
      ]);
    } finally {
      if (mounted) setState(() => _localAuthAttempt = null);
    }
  }

  Future<void> _start() async {
    if (_attempt != null ||
        _checkingEligibility ||
        _missingRequirements().isNotEmpty ||
        ModalRoute.of(context)?.isCurrent == false) {
      return;
    }
    final attempt = _EnableAttempt(retrying: _error != null);
    final origin = YubikeyRouteAttempt(context);
    unawaited(
      origin.cancelled.then((_) {
        if (mounted && identical(_attempt, attempt)) _cancel();
      }),
    );
    final noticeHeight = _noticeKey?.currentContext?.size?.height ?? 0.0;
    setState(() {
      _attempt = attempt;
      _noticeMinHeight = max(_noticeMinHeight, noticeHeight);
      _error = null;
      _noticeKey = null;
      _showCancellation = false;
    });
    final noticeGone = attempt.retrying ? waitForYubikeyRetryFade(context) : null;
    final service = widget.service;
    String? error;
    final saved = Completer<bool>();
    var enabled = false;
    var cancelled = false;

    void recordFailure(Object failure) {
      if (error != null || cancelled) return;
      if (attempt.cancelled || (failure is YubikeyPlatformException && failure.error == YubikeyError.cancelled)) {
        cancelled = true;
        return;
      }
      error = switch (failure) {
        YubikeyPlatformException(:final error) => yubikeyErrorMessage(error),
        YubikeyStorageException() =>
          widget.management != null && service.snapshot.value.unreadable ? null : t.yubikey_lock.errors.storage_error,
        _ => null,
      };
    }

    try {
      if (noticeGone != null) {
        await noticeGone;
        if (!origin.canOpenRoute()) return;
      }
      final existing = await service.read();
      if (!mounted || !_isCurrent(attempt) || !origin.canOpenRoute()) return;
      final copy = t.yubikey_lock;
      if (existing.enabledIntent) {
        error = copy.already_enabled;
        return;
      }
      enabled = await runYubikeyConnection(
        context,
        platform: service.platform,
        isCurrent: () => _isCurrent(attempt) && origin.isCurrent(),
        slowEntrance: attempt.retrying,
        onTerminalFailure: recordFailure,
        onSheetOpened: origin.ownTopRoute,
        run: (connection) {
          attempt.cancelConnection = connection.cancel;
          return service.enable(
            registration: YubikeyRegisterRequest(ios: connection.ios, onStarted: connection.onStarted),
            requirements: widget.requirements,
            confirmPinStored: widget.confirmPinStored,
            isCurrent: connection.isCurrent,
            authenticateLocal: () async {
              if (!_isCurrent(attempt)) return false;
              // Put the next step behind the sheet before its dismissal reveals this route.
              setState(() => attempt.finishing = true);
              return _authenticateLocal(attempt, connection, origin);
            },
            reenterCode: (draft) async {
              if (!mounted || !connection.isCurrent() || !origin.canOpenRoute()) return null;
              attempt.recoveryOpen = true;
              try {
                final input = await YubikeyRecoveryCodeScreen.show(
                  context,
                  draft,
                  saved: saved.future,
                  onRouteOpened: origin.own,
                  onCodeSubmitted: origin.keepOnCancel,
                  onNativeShareChanged: origin.nativeShareChanged,
                );
                final lifecycle = WidgetsBinding.instance.lifecycleState;
                return lifecycle == null || lifecycle == AppLifecycleState.resumed ? input : null;
              } finally {
                attempt.recoveryOpen = false;
              }
            },
          );
        },
      );
      if (!enabled && mounted && _missingRequirements().isEmpty) {
        cancelled = true;
      }
    } on YubikeyPlatformException catch (failure) {
      recordFailure(failure);
    } on YubikeyStorageException catch (failure) {
      recordFailure(failure);
    } finally {
      origin.dispose();
      if (noticeGone != null) await noticeGone;
      if (mounted) {
        setState(() {
          _attempt = null;
          _showCancellation = error == null && !enabled && (cancelled || attempt.cancelled);
          _error = error;
          _noticeKey = error != null || _showCancellation ? GlobalKey() : null;
        });
      }
      saved.complete(enabled);
    }
  }

  Future<void> _retryEligibility() async {
    final management = widget.management;
    if (management == null || management.reading) return;
    setState(() {
      _error = null;
      _noticeKey = null;
      _showCancellation = false;
    });
    await management.refresh();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final copy = t.yubikey_lock;
    final colors = context.coconutColors;
    final flow = copy.enrollment_flow;
    final missing = _missingRequirements();
    final localAuth = _localAuthAttempt;
    final retrying = _attempt?.retrying == true;
    final checking = _checkingEligibility;
    final retryRead = !checking && _eligibilityUnreadable;
    final notice = checking || retryRead ? null : _error ?? (_showCancellation ? copy.setup_cancelled : null);
    final reduceMotion = yubikeyReduceMotion(context);
    final fade = reduceMotion ? Duration.zero : const Duration(milliseconds: 180);
    final guideVisible =
        _attempt == null ||
        ((retrying || defaultTargetPlatform == TargetPlatform.iOS) && ModalRoute.isCurrentOf(context) != false);
    return PopScope<void>(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _cancel();
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          YubikeySetupPage(
            title: copy.title,
            actionLabel:
                retryRead
                    ? copy.retry
                    : _error != null || retrying || _showCancellation
                    ? flow.reconnect
                    : flow.ready_connect,
            onAction:
                !guideVisible || checking
                    ? null
                    : retryRead
                    ? _retryEligibility
                    : missing.isEmpty
                    ? _start
                    : null,
            hideAction: retrying,
            progressLabel:
                localAuth?.pinSheetOpen == true
                    ? null
                    : localAuth != null
                    ? '${YubikeyEnrollmentProgress.stepNumber(2)}  ${flow.auth_status}'
                    : _attempt?.finishing == true
                    ? copy.setup_in_progress
                    : null,
            content: [
              YubikeyEnrollmentProgress(step: 1, label: flow.step_key),
              const SizedBox(height: 16),
              if (missing.isEmpty && notice == null && !retrying)
                YubikeyAnimatedOpacity(
                  opacity: guideVisible ? 1 : 0,
                  duration: fade,
                  curve: Curves.easeOutCubic,
                  child: TickerMode(enabled: _attempt == null, child: const YubikeyRegistrationGuide()),
                )
              else
                const SizedBox.shrink(),
              if (checking) const Center(child: InlineLoadingIndicator(radius: 8)),
              for (final message in missing)
                Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(message, style: CoconutTypography.body2_14.setColor(colors.dangerText)),
                  ),
                ),
              AnimatedSwitcher(
                transitionBuilder: yubikeyFadeTransition,
                duration: reduceMotion ? Duration.zero : yubikeyRetryNoticeFade,
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                layoutBuilder:
                    (current, previous) => Stack(
                      alignment: AlignmentDirectional.topStart,
                      children: [
                        // Keep the scroll extent while a notice fades out or a shorter one replaces it.
                        SizedBox(height: _noticeMinHeight),
                        ...previous,
                        if (current != null) current,
                      ],
                    ),
                child:
                    notice == null
                        ? const SizedBox.shrink()
                        : Padding(
                          key: _noticeKey,
                          padding: const EdgeInsets.only(top: 16),
                          child: Semantics(
                            liveRegion: true,
                            child: Text(
                              notice,
                              style: CoconutTypography.body2_14.setColor(
                                _showCancellation ? colors.secondaryText : colors.dangerText,
                              ),
                            ),
                          ),
                        ),
              ),
            ],
          ),
          if (localAuth != null)
            NavigatorPopHandler<Object?>(
              onPopWithResult: (result) => localAuth.localAuthNavigator.currentState?.pop(result),
              child: Navigator(
                key: localAuth.localAuthNavigator,
                onGenerateRoute:
                    (_) => PageRouteBuilder<void>(
                      opaque: false,
                      transitionDuration: Duration.zero,
                      reverseTransitionDuration: Duration.zero,
                      pageBuilder: (_, _, _) => SizedBox.shrink(key: localAuth.localAuthContext),
                    ),
              ),
            ),
        ],
      ),
    );
  }
}

class _EnableAttempt {
  _EnableAttempt({required this.retrying});

  final bool retrying;
  final localAuthNavigator = GlobalKey<NavigatorState>();
  final localAuthContext = GlobalKey();
  final localAuthCancelled = Completer<bool>();
  VoidCallback? cancelConnection;
  bool cancelled = false;
  bool finishing = false;
  bool pinSheetOpen = false;
  bool recoveryOpen = false;
}
