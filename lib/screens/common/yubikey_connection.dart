import 'dart:async';

import 'package:coconut_wallet/app_guard.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/model/security/yubikey_lock_state.dart';
import 'package:coconut_wallet/services/security/yubikey_platform.dart';
import 'package:coconut_wallet/widgets/common/overlays/common_bottom_sheets.dart';
import 'package:coconut_wallet/widgets/features/yubikey/yubikey_connect_sheet.dart';
import 'package:coconut_wallet/widgets/features/yubikey/yubikey_motion.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

typedef YubikeyConnection =
    ({
      YubikeyIosAlerts ios,
      bool Function() isCurrent,
      void Function(String requestId) onStarted,
      VoidCallback cancel,
      Future<void> Function() close,
    });

/// Runs a key connection flow and presents its native progress. Pass `connection.onStarted`
/// to the platform request so dismissal only cancels this ceremony, and use
/// `connection.close()` after the key has verified and before the next authentication step.
/// An iOS USB failure that can fall back to NFC may run the callback again after Retry.
/// [onTerminalFailure] observes the outcome before the sheet is dismissed.
Future<T> runYubikeyConnection<T>(
  BuildContext context, {
  required YubikeyPlatform platform,
  required bool Function() isCurrent,
  required Future<T> Function(YubikeyConnection connection) run,
  bool slowEntrance = false,
  void Function(Object failure)? onTerminalFailure,
  VoidCallback? onSheetOpened,
}) async {
  final session = _YubikeyConnectionSession(context, platform, isCurrent, slowEntrance, onSheetOpened);
  late final T result;
  var closedByCaller = false;
  try {
    await session.open();
    session.checkCurrent();
    final copy = t.yubikey_lock;
    final YubikeyConnection connection = (
      ios: (
        alertWaiting: copy.ios_waiting,
        alertReading: copy.nfc_reading,
        alertDone: copy.key_verified,
        alertFailed: copy.ios_failed,
      ),
      onStarted: session.start,
      isCurrent: session.isCurrent,
      cancel: session.cancel,
      close: () {
        closedByCaller = true;
        return session.handoff();
      },
    );
    while (true) {
      try {
        result = await run(connection);
        break;
      } on YubikeyPlatformException catch (failure) {
        if (!await session.retryWithNfc(failure)) rethrow;
      }
    }
  } catch (failure) {
    onTerminalFailure?.call(session.isCurrent() ? failure : const YubikeyPlatformException(YubikeyError.cancelled));
    rethrow;
  } finally {
    await session.dispose();
  }
  if (!closedByCaller) session.checkCurrent();
  return result;
}

class _YubikeyConnectionSession {
  _YubikeyConnectionSession(this.context, this.platform, this._callerIsCurrent, this._slowEntrance, this._onSheetOpened)
    : _origin = context.mounted ? ModalRoute.of(context) : null {
    _lifecycle = AppLifecycleListener(onStateChange: _onLifecycle);
  }

  final BuildContext context;
  final YubikeyPlatform platform;
  final bool Function() _callerIsCurrent;
  final bool _slowEntrance;
  final VoidCallback? _onSheetOpened;
  final ModalRoute<dynamic>? _origin;
  final _progress = ValueNotifier<({YubikeyEvent? event, bool verified, VoidCallback? onRetryNfc})>((
    event: null,
    verified: false,
    onRetryNfc: null,
  ));
  late final AppLifecycleListener _lifecycle;
  StreamSubscription<YubikeyEvent>? _events;
  Completer<ModalRoute<void>?>? _sheet;
  ModalRoute<void>? _sheetRoute;
  Future<void>? _closing;
  Future<void>? _handoff;
  Completer<void>? _nfcScope;
  Future<void>? _nfcPrivacy;
  VoidCallback? _releaseNfcBackdrop;
  Completer<void>? _foreground;
  Completer<void>? _nfcRetry;
  Completer<void>? _verificationFeedback;
  String? requestId;
  YubikeyTransport? _connectedTransport;
  bool _appleNfc = false;
  bool _cancelled = false;
  bool _handedOff = false;

  bool isCurrent() => !_cancelled && context.mounted && _callerIsCurrent();

  void checkCurrent({bool requireCurrentRoute = false}) {
    if (!isCurrent() || (requireCurrentRoute && _origin?.isCurrent == false)) {
      throw const YubikeyPlatformException(YubikeyError.cancelled);
    }
  }

  Future<void> open() async {
    checkCurrent(requireCurrentRoute: true);
    final capabilities = await platform.capabilities();
    checkCurrent(requireCurrentRoute: true);
    final nfc = capabilities.nfc && capabilities.nfcEnabled;
    final nfcDisabled = capabilities.nfc && !capabilities.nfcEnabled;
    final usb = capabilities.usb;
    if (!nfc && !usb) throw const YubikeyPlatformException(YubikeyError.nfcUnavailable);

    _appleNfc = defaultTargetPlatform == TargetPlatform.iOS && nfc;
    if (_appleNfc) {
      await _prepareNfcBackdrop();
    } else {
      await _openSheet(nfc: nfc, usb: usb, nfcDisabled: nfcDisabled);
    }
    checkCurrent();
    _events = platform.events.listen(
      (event) {
        if (!isCurrent() || event.requestId != requestId || _closing != null) return;
        if (event.phase == YubikeyPhase.connected) _connectedTransport = event.transport;
        _progress.value = (event: event, verified: false, onRetryNfc: null);
        if (_appleNfc && usb && event.transport == YubikeyTransport.usb && _sheet == null) {
          if (_origin?.isCurrent == false) {
            cancel();
            return;
          }
          unawaited(_closeNfcPrivacy());
          unawaited(_openSheet(nfc: false, usb: true));
        }
      },
      // Progress is advisory. The method response owns the terminal result.
      onError: (Object _) {},
    );
  }

  void start(String id) {
    checkCurrent();
    // The connection sheet is the only route that may cover the caller at native start.
    final onOwnSheet = _origin?.isActive != false && _sheetRoute?.isCurrent == true;
    if ((_origin?.isCurrent == false && !onOwnSheet) ||
        (_appleNfc && WidgetsBinding.instance.lifecycleState == AppLifecycleState.inactive)) {
      throw const YubikeyPlatformException(YubikeyError.cancelled);
    }
    requestId = id;
    _connectedTransport = null;
    if (_appleNfc) {
      // onStarted runs immediately before the method channel call.
      final scope = _nfcScope = Completer<void>();
      _nfcPrivacy = AppGuard.runWithoutPrivacyScreen(() => scope.future, keepCoveredInBackground: true);
    }
  }

  Future<bool> retryWithNfc(YubikeyPlatformException failure) async {
    final sheet = _sheet;
    if (failure.error != YubikeyError.unsupportedKey ||
        failure.reason != YubikeyUnsupportedReason.noFido2 ||
        !_appleNfc ||
        sheet == null ||
        _closing != null ||
        !isCurrent() ||
        failure.requestId != requestId ||
        _connectedTransport != YubikeyTransport.usb) {
      return false;
    }

    final route = await sheet.future;
    checkCurrent();
    if (route == null || !route.isCurrent) throw const YubikeyPlatformException(YubikeyError.cancelled);

    // iOS checks attached USB keys first. Wait for the user to move the key before starting again.
    requestId = null;
    final retry = _nfcRetry = Completer<void>();
    _progress.value = (event: null, verified: false, onRetryNfc: _finishNfcRetry);
    await retry.future;
    _nfcRetry = null;
    checkCurrent();

    if (!route.isCurrent) throw const YubikeyPlatformException(YubikeyError.cancelled);
    _sheet = null;
    _sheetRoute = null;
    await _dismissSheet(route);
    checkCurrent();
    await _waitForForeground();
    checkCurrent(requireCurrentRoute: true);
    await _prepareNfcBackdrop();
    checkCurrent(requireCurrentRoute: true);
    _progress.value = (event: null, verified: false, onRetryNfc: null);
    return true;
  }

  void _finishNfcRetry() {
    final retry = _nfcRetry;
    if (retry != null && !retry.isCompleted) retry.complete();
  }

  Future<void> _waitForForeground() async {
    while (isCurrent() && WidgetsBinding.instance.lifecycleState == AppLifecycleState.inactive) {
      await (_foreground ??= Completer<void>()).future;
    }
  }

  void _onLifecycle(AppLifecycleState state) {
    if (_handedOff) return;
    switch (state) {
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
      case AppLifecycleState.detached:
        cancel();
      case AppLifecycleState.resumed:
        _foreground?.complete();
        _foreground = null;
      case AppLifecycleState.inactive:
        break;
    }
  }

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    _foreground?.complete();
    _foreground = null;
    _finishNfcRetry();
    _finishVerificationFeedback();
    final id = requestId;
    if (id != null) unawaited(_cancelNative(id));
    unawaited(close());
  }

  Future<void> _cancelNative(String id) async {
    try {
      await platform.cancel(id);
    } on YubikeyPlatformException {
      // All late replies are already invalid in this session.
    }
  }

  Future<void> _openSheet({required bool nfc, required bool usb, bool nfcDisabled = false}) async {
    checkCurrent(requireCurrentRoute: true);
    final sheet = _sheet = Completer<ModalRoute<void>?>();
    unawaited(
      CommonBottomSheets.showBottomSheet<void>(
        context: context,
        title: '',
        titlePadding: const EdgeInsets.only(top: 8),
        screenName: '',
        showDragHandle: true,
        height: YubikeyConnectSheet.heightFor(context),
        isDismissible: false,
        enableDrag: false,
        keyboardBottomPadding: 0,
        sheetAnimationStyle:
            _slowEntrance
                ? (yubikeyReduceMotion(context)
                    ? AnimationStyle.noAnimation
                    : const AnimationStyle(duration: Duration(milliseconds: 500)))
                : null,
        child: Builder(
          builder: (context) {
            if (!sheet.isCompleted) {
              _sheetRoute = ModalRoute.of<void>(context);
              sheet.complete(_sheetRoute);
            }
            if (ModalRoute.isCurrentOf(context) == false && _nfcRetry != null) {
              scheduleMicrotask(() {
                if (identical(_sheet, sheet) && _nfcRetry != null && _sheetRoute?.isCurrent == false) cancel();
              });
            }
            return ValueListenableBuilder(
              valueListenable: _progress,
              builder:
                  (context, progress, _) => YubikeyConnectSheet(
                    nfc: nfc,
                    usb: usb,
                    nfcDisabled: nfcDisabled,
                    event: progress.event,
                    onCancel: cancel,
                    onRetryNfc: progress.onRetryNfc,
                    verified: progress.verified,
                    onVerifiedShown: _finishVerificationFeedback,
                  ),
            );
          },
        ),
      ).then((_) {
        if (!sheet.isCompleted) sheet.complete(null);
        if (identical(_sheet, sheet) && _closing == null) cancel();
      }),
    );
    _onSheetOpened?.call();
    await sheet.future;
  }

  Future<void> _prepareNfcBackdrop() async {
    // Hidden/paused cannot paint a frame. Prepare the background while Flutter can paint,
    // but keep the ordinary inactive cover during the service's preflight reads.
    _releaseNfcBackdrop = AppGuard.holdYubikeyNfcBackdrop();
    await AppGuard.waitForYubikeyNfcBackdrop(context);
  }

  Future<void> _closeNfcPrivacy({bool waitForReveal = false}) async {
    final scope = _nfcScope;
    _nfcScope = null;
    scope?.complete();
    await _nfcPrivacy;
    final release = _releaseNfcBackdrop;
    _releaseNfcBackdrop = null;
    release?.call();
    if (waitForReveal && release != null && context.mounted && isCurrent()) {
      await AppGuard.waitForYubikeyNfcBackdrop(context);
    }
  }

  // Enrollment continues with local authentication after its verified register reply.
  // Core NFC can return the reply while the system sheet is still closing.
  Future<void> close() => _closing ??= _close();

  Future<void> handoff() => _handoff ??= _completeHandoff();

  Future<void> _completeHandoff() async {
    await (_closing ??= _close(verified: true));
    await _waitForForeground();
    checkCurrent(requireCurrentRoute: true);
    _handedOff = true;
  }

  void _finishVerificationFeedback() {
    final feedback = _verificationFeedback;
    if (feedback != null && !feedback.isCompleted) feedback.complete();
  }

  Future<void> _close({bool verified = false}) async {
    if (_nfcScope != null) await _waitForForeground();
    await _closeNfcPrivacy(waitForReveal: verified);
    final route = await _sheet?.future;
    if (route == null) return;
    if (verified && isCurrent() && route.isCurrent) {
      final feedback = _verificationFeedback = Completer<void>();
      _progress.value = (event: _progress.value.event, verified: true, onRetryNfc: null);
      final shown = await Future.any([feedback.future.then((_) => true), route.popped.then((_) => false)]);
      _verificationFeedback = null;
      if (!shown) {
        cancel();
        await route.completed;
        return;
      }
    }
    await _dismissSheet(route);
  }

  Future<void> _dismissSheet(ModalRoute<void> route) async {
    if (route.isActive) {
      final navigator = route.navigator!;
      if (route.isCurrent) {
        navigator.pop();
      } else {
        navigator.removeRoute(route);
      }
    }
    await route.completed;
  }

  Future<void> dispose() async {
    // Close the sheet while the platform stream is tearing down.
    unawaited(_events?.cancel());
    await close();
    _lifecycle.dispose();
    _progress.dispose();
  }
}

String yubikeyErrorMessage(YubikeyError error) {
  final copy = t.yubikey_lock.errors;
  return switch (error) {
    YubikeyError.cancelled => copy.cancelled,
    YubikeyError.timeout => copy.timeout,
    YubikeyError.tagLost => copy.tag_lost,
    YubikeyError.unsupportedKey => copy.unsupported_key,
    YubikeyError.alreadyRegistered => copy.already_registered,
    YubikeyError.noMatchingCredential => copy.wrong_key,
    YubikeyError.upMissing => copy.up_missing,
    YubikeyError.invalidResponse => copy.invalid_response,
    YubikeyError.invalidArgument => copy.invalid_argument,
    YubikeyError.listLimit => copy.list_limit,
    YubikeyError.busy => copy.busy,
    YubikeyError.nfcUnavailable => copy.nfc_unavailable,
    YubikeyError.usbPermissionDenied => copy.usb_permission_denied,
    YubikeyError.internal => copy.internal,
  };
}
