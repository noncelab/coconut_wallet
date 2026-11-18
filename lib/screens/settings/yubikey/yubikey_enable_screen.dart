import 'dart:async';
import 'dart:math' show max;

import 'package:coconut_design_system/coconut_design_system.dart';
import 'package:coconut_lib/coconut_lib.dart' show NetworkType;
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/enums/wallet_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/providers/auth_provider.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/repository/secure_storage/yubikey_lock_repository.dart';
import 'package:coconut_wallet/screens/common/flutter_hot_wallet_authenticator.dart';
import 'package:coconut_wallet/screens/common/yubikey_connection.dart';
import 'package:coconut_wallet/screens/settings/yubikey/yubikey_recovery_code_screen.dart';
import 'package:coconut_wallet/services/premium/entitlement_service.dart';
import 'package:coconut_wallet/services/security/yubikey_lock_service.dart';
import 'package:coconut_wallet/services/security/yubikey_platform.dart';
import 'package:coconut_wallet/utils/vibration_util.dart';
import 'package:coconut_wallet/widgets/features/yubikey/yubikey_motion.dart';
import 'package:coconut_wallet/widgets/features/yubikey/yubikey_registration_guide.dart';
import 'package:coconut_wallet/widgets/features/yubikey/yubikey_setup_page.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

class YubikeyEnableScreen extends StatefulWidget {
  const YubikeyEnableScreen({
    super.key,
    required this.service,
    required this.requirements,
    required this.authenticateLocal,
    this.walletsLoaded,
  });

  final YubikeyLockService service;
  final YubikeyEnrollmentRequirements Function() requirements;
  final Future<bool> Function(BuildContext context) authenticateLocal;
  final bool Function()? walletsLoaded;

  static bool get debugEntryAllowed => kDebugMode && NetworkType.currentNetworkType == NetworkType.regtest;

  static Future<void> openDebug(BuildContext context) async {
    if (!debugEntryAllowed) return;
    final auth = context.read<AuthProvider>();
    final wallets = context.read<WalletProvider>();
    final premium = context.read<EntitlementService>();
    bool loaded() => wallets.walletLoadState == WalletLoadState.loadCompleted;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder:
            (context) => ListenableBuilder(
              listenable: Listenable.merge([
                auth,
                wallets.walletLoadStateNotifier,
                wallets.walletItemListNotifier,
                premium.state,
              ]),
              builder:
                  (context, _) => YubikeyEnableScreen(
                    service: YubikeyLockService.instance,
                    walletsLoaded: loaded,
                    requirements:
                        () => (
                          subscriptionIsActive: premium.state.value.isActive,
                          hasPin: auth.isSetPin,
                          allHotWalletsBackedUp:
                              loaded() &&
                              wallets.walletItemList.every(
                                (wallet) => !wallet.hasLocalKey || wallet.hotWalletMetadata!.backupVerified,
                              ),
                        ),
                    authenticateLocal: (context) => FlutterHotWalletAuthenticator(context).authenticate(),
                  ),
            ),
      ),
    );
  }

  @override
  State<YubikeyEnableScreen> createState() => _YubikeyEnableScreenState();
}

class _YubikeyEnableScreenState extends State<YubikeyEnableScreen> {
  late final AppLifecycleListener _lifecycle;
  _EnableAttempt? _attempt;
  _EnableAttempt? _localAuthAttempt;
  int _guideRevision = 0;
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

  List<String> _missingRequirements() {
    final copy = t.yubikey_lock;
    final requirements = widget.requirements();
    return [
      if (!requirements.subscriptionIsActive) copy.premium_required,
      if (!requirements.hasPin) copy.pin_required,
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

  Future<bool> _authenticateLocal(_EnableAttempt attempt, YubikeyConnection connection) async {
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
          ModalRoute.of(context)?.isCurrent == false ||
          _missingRequirements().isNotEmpty) {
        return false;
      }
      vibrateLight();
      return await Future.any([widget.authenticateLocal(localContext), attempt.localAuthCancelled.future]);
    } finally {
      if (mounted) setState(() => _localAuthAttempt = null);
    }
  }

  Future<void> _start() async {
    if (_attempt != null || _missingRequirements().isNotEmpty || ModalRoute.of(context)?.isCurrent == false) return;
    final attempt = _EnableAttempt(retrying: _error != null);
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
        YubikeyStorageException() => t.yubikey_lock.errors.storage_error,
        _ => null,
      };
    }

    try {
      final existing = await service.read();
      if (!mounted || !_isCurrent(attempt)) return;
      final copy = t.yubikey_lock;
      if (existing.enabledIntent) {
        error = copy.already_enabled;
        return;
      }
      if (noticeGone != null) {
        await noticeGone;
        if (!mounted || !_isCurrent(attempt)) return;
      }
      enabled = await runYubikeyConnection(
        context,
        platform: service.platform,
        isCurrent: () => _isCurrent(attempt),
        slowEntrance: attempt.retrying,
        onTerminalFailure: recordFailure,
        run: (connection) {
          attempt.cancelConnection = connection.cancel;
          return service.enable(
            registration: YubikeyRegisterRequest(ios: connection.ios, onStarted: connection.onStarted),
            requirements: widget.requirements,
            isCurrent: connection.isCurrent,
            authenticateLocal: () async {
              if (!_isCurrent(attempt)) return false;
              // Put the next step behind the sheet before its dismissal reveals this route.
              setState(() => attempt.finishing = true);
              return _authenticateLocal(attempt, connection);
            },
            reenterCode: (draft) async {
              if (!mounted || !connection.isCurrent() || ModalRoute.of(context)?.isCurrent == false) return null;
              attempt.recoveryOpen = true;
              try {
                final input = await YubikeyRecoveryCodeScreen.show(context, draft, saved: saved.future);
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
      if (noticeGone != null) await noticeGone;
      if (mounted) {
        setState(() {
          _attempt = null;
          if (!enabled) _guideRevision++;
          _showCancellation = error == null && !enabled && (cancelled || attempt.cancelled);
          _error = error;
          _noticeKey = error != null || _showCancellation ? GlobalKey() : null;
        });
      }
      saved.complete(enabled);
    }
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
    final missing = _missingRequirements();
    final localAuth = _localAuthAttempt;
    final retrying = _attempt?.retrying == true;
    final notice = _error ?? (_showCancellation ? copy.setup_cancelled : null);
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
            actionLabel: _error != null || retrying ? copy.retry : copy.start,
            onAction: !guideVisible || missing.isNotEmpty ? null : _start,
            hideAction: retrying,
            progressLabel: _attempt?.finishing == true ? copy.setup_in_progress : null,
            content: [
              Text(copy.setup, style: CoconutTypography.heading3_21_Bold.setColor(colors.primaryText)),
              const SizedBox(height: 12),
              Text(copy.setup_description, style: CoconutTypography.body1_16.setColor(colors.secondaryText)),
              const SizedBox(height: 20),
              if (missing.isEmpty)
                AnimatedOpacity(
                  opacity: guideVisible ? 1 : 0,
                  duration: fade,
                  curve: Curves.easeOutCubic,
                  child: TickerMode(
                    enabled: _attempt == null,
                    child: YubikeyRegistrationGuide(key: ValueKey(_guideRevision)),
                  ),
                ),
              for (final message in missing)
                Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(message, style: CoconutTypography.body2_14.setColor(colors.dangerText)),
                  ),
                ),
              AnimatedSwitcher(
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
  bool recoveryOpen = false;
}
