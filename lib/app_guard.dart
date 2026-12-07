import 'dart:async';
import 'dart:io';
import 'package:coconut_wallet/constants/icon_path.dart';

import 'package:coconut_design_system/coconut_design_system.dart'
    hide CoconutToolTip, CoconutTooltipType, CoconutTooltipState, CoconutToast, CoconutToastLevel, CoconutPopup;
import 'package:coconut_wallet/ui/coconut/coconut_overlays.dart';
import 'package:coconut_wallet/design_system/context/coconut_theme_context_extension.dart';
import 'package:coconut_wallet/enums/network_enums.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/providers/auth_provider.dart';
import 'package:coconut_wallet/providers/connectivity_provider.dart';
import 'package:coconut_wallet/providers/node_provider/node_provider.dart';
import 'package:coconut_wallet/providers/price_provider.dart';
import 'package:coconut_wallet/providers/wallet_provider.dart';
import 'package:coconut_wallet/utils/logger.dart';
import 'package:coconut_wallet/widgets/common/icon/coconut_logo_icon.dart';
import 'package:coconut_wallet/widgets/features/yubikey/yubikey_motion.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:screen_capture_event/screen_capture_event.dart';

/// 백그라운드 체류가 이보다 길었을 때만 resume 시 소켓 생존 여부 확인
const Duration _kBackgroundSocketHealthCheckThreshold = Duration(seconds: 30);

/// 백그라운드 체류가 이보다 길었으면 resume 시 모든 지갑을 다시 동기화
const Duration _kBackgroundResyncThreshold = Duration(minutes: 5);

enum ResumeConnectionCheck { none, probeSocket, resyncWallets }

/// 백그라운드 체류 시간에 따른 resume 시 연결 확인 방법
/// paused 시각은 resume 때 한 번만 쓰고 지움 (제어 센터 등 inactive → resumed에서 재사용 방지)
class BackgroundResumePolicy {
  final DateTime Function() _now;
  DateTime? _pausedAt;

  BackgroundResumePolicy({DateTime Function()? now}) : _now = now ?? DateTime.now;

  void onPaused() => _pausedAt = _now();

  ResumeConnectionCheck onResumed() {
    final pausedAt = _pausedAt;
    _pausedAt = null;
    if (pausedAt == null) return ResumeConnectionCheck.none;
    final backgroundDuration = _now().difference(pausedAt);
    if (backgroundDuration >= _kBackgroundResyncThreshold) return ResumeConnectionCheck.resyncWallets;
    if (backgroundDuration >= _kBackgroundSocketHealthCheckThreshold) return ResumeConnectionCheck.probeSocket;
    return ResumeConnectionCheck.none;
  }
}

// 앱 root 화면(HomeScreen)의 부모 위젯으로 설정하여 항상 활성화 된 위젯으로 유지
class AppGuard extends StatefulWidget {
  static bool _isPrivacyEnabled = true;
  static int _inactivePrivacyBypasses = 0;

  /// 진행 중인 [runWithoutPrivacyScreen] 수와, 그 작업들이 모두 끝나면 화면보호기를 다시 켤지.
  /// 겹친 작업 중 먼저 끝난 쪽이 아직 진행 중인 쪽의 예외까지 풀지 않게 합니다.
  static int _privacyBypasses = 0;
  static bool _enablePrivacyAfterBypasses = false;

  /// 화면보호기 활성화 여부를 반환합니다.
  static bool get isPrivacyEnabled => _isPrivacyEnabled;

  /// 화면보호기를 활성화합니다. 진행 중인 작업이 있어도 바로 적용됩니다.
  static void enablePrivacyScreen() {
    _isPrivacyEnabled = true;
    _enablePrivacyAfterBypasses = false;
  }

  /// 화면보호기를 비활성화합니다.
  static void disablePrivacyScreen() {
    _isPrivacyEnabled = false;
    _enablePrivacyAfterBypasses = false;
  }

  /// 생체인증처럼 앱이 일시적으로 inactive 상태가 되는 작업 동안 화면보호기를
  /// 비활성화하고, 성공·취소·예외 여부와 관계없이 이전 상태로 복원합니다.
  /// keepCoveredInBackground는 NFC 시스템 시트의 inactive 가림만 건너뜁니다.
  /// hidden부터는 프레임이 중단돼 가림은 다음 프레임에 그려집니다. NFC 호출 전에
  /// [holdYubikeyNfcBackdrop]으로 안전한 프레임을 준비해야 합니다.
  static Future<T> runWithoutPrivacyScreen<T>(
    Future<T> Function() action, {
    bool keepCoveredInBackground = false,
  }) async {
    if (keepCoveredInBackground) {
      _inactivePrivacyBypasses++;
      try {
        return await action();
      } finally {
        _inactivePrivacyBypasses--;
      }
    }
    // 먼저 끝난 작업이 미뤄 둔 '다시 켜기'는 새 작업이 이어받습니다.
    final wasPrivacyEnabled = _isPrivacyEnabled || _enablePrivacyAfterBypasses;
    _enablePrivacyAfterBypasses = false;
    _privacyBypasses++;
    _isPrivacyEnabled = false;
    try {
      return await action();
    } finally {
      _privacyBypasses--;
      if (wasPrivacyEnabled) _enablePrivacyAfterBypasses = true;
      if (_privacyBypasses == 0 && _enablePrivacyAfterBypasses) enablePrivacyScreen();
    }
  }

  static final _nfcBackdrops = ValueNotifier(0);

  /// Holds a safe connection prompt under the Apple NFC sheet and in the last Flutter frame.
  /// The caller waits for [waitForYubikeyNfcBackdrop] before starting the native request.
  static VoidCallback holdYubikeyNfcBackdrop() {
    _nfcBackdrops.value++;
    var released = false;
    return () {
      if (released) return;
      released = true;
      _nfcBackdrops.value--;
    };
  }

  static Future<void> waitForYubikeyNfcBackdrop(BuildContext context) async {
    await context.findAncestorStateOfType<_AppGuardState>()?._nfcTransition;
    await WidgetsBinding.instance.endOfFrame;
  }

  /// Whether this navigator is painted behind a privacy cover or a native connection backdrop.
  static bool coverVisibleOf(BuildContext context, {bool listen = false}) {
    final cover =
        listen
            ? context.dependOnInheritedWidgetOfExactType<_AppGuardCover>()
            : context.getInheritedWidgetOfExactType<_AppGuardCover>();
    return cover?.visible ?? false;
  }

  final Widget child;
  const AppGuard({super.key, required this.child});

  @override
  State<AppGuard> createState() => _AppGuardState();
}

class _AppGuardCover extends InheritedWidget {
  const _AppGuardCover({required this.visible, required super.child});

  final bool visible;

  @override
  bool updateShouldNotify(_AppGuardCover oldWidget) => visible != oldWidget.visible;
}

class _AppGuardState extends State<AppGuard> with SingleTickerProviderStateMixin {
  late PriceProvider _priceProvider;
  late AuthProvider _authProvider;
  late NodeProvider _nodeProvider;
  late WalletProvider _walletProvider;
  late ConnectivityProvider _connectivityProvider;
  final ScreenCaptureEvent _screenListener = ScreenCaptureEvent();
  bool _isPaused = false;
  bool _forceBackgroundCover = false;
  final BackgroundResumePolicy _resumePolicy = BackgroundResumePolicy();
  int _lifecycleGeneration = 0;
  late final AppLifecycleListener _lifecycleListener;
  late final _nfcCover = AnimationController(vsync: this, duration: const Duration(milliseconds: 400));
  late final _nfcChanges = Listenable.merge([AppGuard._nfcBackdrops, _nfcCover]);
  Future<void> _nfcTransition = Future<void>.value();

  /// 안드로이드에서 앱 실행 시 홈화면 시작 후, inactive -> resume이 항상 한번 실행되면서 PrivacyScreen이 보이는 문제
  bool _isFirstInactiveSkipped = false;

  @override
  void initState() {
    super.initState();

    _priceProvider = Provider.of<PriceProvider>(context, listen: false);
    _nodeProvider = Provider.of<NodeProvider>(context, listen: false);
    _walletProvider = Provider.of<WalletProvider>(context, listen: false);
    _authProvider = Provider.of<AuthProvider>(context, listen: false);
    _connectivityProvider = Provider.of<ConnectivityProvider>(context, listen: false);

    _lifecycleListener = AppLifecycleListener(onStateChange: _handleAppLifecycleState);
    AppGuard._nfcBackdrops.addListener(_updateNfcCover);

    _screenListener.addScreenShotListener((_) {
      CoconutToast.showToast(
        context: context,
        text: t.toast.screen_capture,
        seconds: 4,
        isVisibleIcon: true,
        iconPath: CommonStateIconPath.triangleWarning,
        iconSize: Sizes.size16,
      );
    });
    _screenListener.watch();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _updateNfcCover();
  }

  void _updateNfcCover() {
    final held = AppGuard._nfcBackdrops.value > 0;
    if (yubikeyReduceMotion(context) || !TickerMode.of(context)) {
      _nfcCover.value = held ? 1 : 0;
      _nfcTransition = Future<void>.value();
    } else if (held && !_nfcCover.isForwardOrCompleted) {
      _nfcTransition = _nfcCover.forward().orCancel.onError<TickerCanceled>((_, _) {});
    } else if (!held && _nfcCover.isForwardOrCompleted) {
      _nfcTransition = _nfcCover.reverse().orCancel.onError<TickerCanceled>((_, _) {});
    }
  }

  Future<void> _handleAppLifecycleState(AppLifecycleState state) async {
    final generation = ++_lifecycleGeneration;
    if ((AppGuard._inactivePrivacyBypasses > 0 || AppGuard._nfcBackdrops.value > 0) &&
        !_forceBackgroundCover &&
        (state == AppLifecycleState.hidden ||
            state == AppLifecycleState.paused ||
            state == AppLifecycleState.detached)) {
      setState(() => _forceBackgroundCover = true);
    }

    /// 안드로이드에서 앱 실행 시 홈화면 시작 후, inactive -> resume이 항상 한번 실행되면서 PrivacyScreen이 보이는 문제
    if (Platform.isAndroid && !_isFirstInactiveSkipped) {
      _isFirstInactiveSkipped = true;
      return;
    }
    Logger.log('AppGuard: AppLifecycleState: $state / AppGuard._isPrivacyEnabled: ${AppGuard._isPrivacyEnabled}');
    switch (state) {
      case AppLifecycleState.resumed:
        await _connectivityProvider.refreshConnectivity();
        if (!mounted || generation != _lifecycleGeneration) return;
        final resumeCheck = _resumePolicy.onResumed();
        if (_isPaused || _forceBackgroundCover) {
          setState(() {
            _isPaused = false;
            _forceBackgroundCover = false;
          });
          _authProvider.checkDeviceBiometrics();
          _priceProvider.resumePriceSources(force: true);
        } else {
          _authProvider.checkDeviceBiometrics();
          _priceProvider.resumePriceSources();
        }
        _handleNodeProviderReconnect(resumeCheck);
        for (final wallet in _walletProvider.walletItemList) {
          unawaited(_nodeProvider.syncDormantAddresses(wallet));
        }
        break;
      case AppLifecycleState.hidden:
      case AppLifecycleState.detached:
        break;
      case AppLifecycleState.paused:
        _resumePolicy.onPaused();
        _priceProvider.pausePriceSources();
        if (_isPaused) break;
        setState(() {
          _isPaused = true;
        });
        _handleNodeProviderDisconnect();
        break;
      case AppLifecycleState.inactive:
        setState(() {
          _isPaused = true;
        });
        break;
    }
  }

  /// NodeProvider 재연결
  Future<void> _handleNodeProviderReconnect(ResumeConnectionCheck resumeCheck) async {
    // 1. 초기화가 진행 중이면 reconnect 무시
    if (_nodeProvider.isInitializing) {
      Logger.log('AppGuard: NodeProvider is initializing, skipping reconnect');
      return;
    }

    // 2. 초기화 미완료 시 initialize 호출
    if (!_nodeProvider.isInitialized) {
      Logger.log('AppGuard: NodeProvider is not initialized yet, initializing instead of reconnect');
      try {
        await _nodeProvider.initialize();
      } catch (e) {
        // initialize() already exposes the connection failure through NodeProvider's state.
        Logger.log('AppGuard: NodeProvider initialization failed: $e');
      }
      return;
    }

    // 3. 초기 동기화(init/syncing) 중 reconnect 보류
    final nodeSyncState = _nodeProvider.state.nodeSyncState;
    if (nodeSyncState == NodeSyncState.init || nodeSyncState == NodeSyncState.syncing) {
      Logger.log('AppGuard: NodeProvider is syncing, skipping reconnect');
      return;
    }

    // 4. 연결 에러가 있거나 ping이 실패한 경우 재연결
    if (_nodeProvider.hasConnectionError || nodeSyncState == NodeSyncState.failed) {
      Logger.log('AppGuard: Connection issues detected, attempting reconnect');
      _nodeProvider.reconnect();
      return;
    }

    // 5. 플래그가 정상이어도 백그라운드 체류가 길면 소켓이 끊겼거나 알림을 놓쳤을 수 있음
    // 5분 이상이면 전체 재동기화, 30초 이상이면 소켓 확인
    if (resumeCheck == ResumeConnectionCheck.resyncWallets) {
      Logger.log('AppGuard: Long background, resyncing all wallets');
      unawaited(_nodeProvider.refreshWallets());
      return;
    }
    if (resumeCheck == ResumeConnectionCheck.none) {
      Logger.log('AppGuard: Connection is healthy, skipping reconnect');
      return;
    }

    final probe = await _nodeProvider.getLatestBlock();
    if (probe.isFailure) {
      Logger.log('AppGuard: Long background + held socket probe failed, forcing reconnect');
      _nodeProvider.reconnect();
    } else {
      Logger.log('AppGuard: Long background but held socket still alive, skipping reconnect');
    }
  }

  /// NodeProvider 연결 해제
  void _handleNodeProviderDisconnect() {
    // 초기화 중/미초기화 상태에서 연결 해제 시도 시 연결 해제 무시
    if (_nodeProvider.isInitializing || !_nodeProvider.isInitialized) {
      Logger.log('AppGuard: NodeProvider is not ready for disconnect, skipping closeConnection');
      return;
    }

    // 1. 네트워크가 끊어진 경우 연결 해제
    if (!_connectivityProvider.isInternetOn) {
      Logger.log('AppGuard: Network disconnected, closing connection');
      unawaited(_nodeProvider.closeConnection());
      return;
    }

    // 2. 연결 에러가 있거나 ping이 실패한 경우 연결 해제
    if (_nodeProvider.hasConnectionError || _nodeProvider.state.nodeSyncState == NodeSyncState.failed) {
      Logger.log('AppGuard: Connection issues detected, closing connection');
      unawaited(_nodeProvider.closeConnection());
      return;
    }

    // 3. 그 외 연결 유지 (ping이 정상적으로 작동 중)
    Logger.log('AppGuard: Connection is healthy, keeping connection alive');
  }

  @override
  Widget build(BuildContext context) {
    final background = context.coconutColors.background;
    return AnimatedBuilder(
      animation: _nfcChanges,
      child: widget.child,
      builder: (context, child) {
        final held = AppGuard._nfcBackdrops.value > 0;
        final presenting = held || !_nfcCover.isDismissed;
        final contentOpacity = 1 - _nfcFade(const Interval(0, .5).transform(_nfcCover.value));
        final promptOpacity = _nfcFade(const Interval(.5, 1).transform(_nfcCover.value));
        final privacy =
            _forceBackgroundCover ||
            (_isPaused && AppGuard._isPrivacyEnabled && AppGuard._inactivePrivacyBypasses == 0);
        return _AppGuardCover(
          visible: privacy || presenting,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (presenting) ColoredBox(color: background),
              Visibility(
                key: const ValueKey('app-content'),
                visible: contentOpacity > 0,
                maintainState: true,
                child: Opacity(
                  opacity: contentOpacity,
                  child: ExcludeSemantics(
                    excluding: presenting,
                    child: IgnorePointer(ignoring: presenting, child: child!),
                  ),
                ),
              ),
              if (promptOpacity > 0) Opacity(opacity: promptOpacity, child: const _YubikeyNfcBackdrop()),
              if (privacy) ColoredBox(color: background, child: const Center(child: CoconutLogoIcon())),
            ],
          ),
        );
      },
    );
  }

  // Keep the app's easing subtle enough that a 40ms step covers at most a quarter of the fade.
  static double _nfcFade(double progress) => .9 * progress + .1 * Curves.easeInOutCubic.transform(progress);

  @override
  void dispose() {
    AppGuard._nfcBackdrops.removeListener(_updateNfcCover);
    _nfcCover.dispose();
    _lifecycleListener.dispose();
    _screenListener.dispose();
    super.dispose();
  }
}

class _YubikeyNfcBackdrop extends StatelessWidget {
  const _YubikeyNfcBackdrop();

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Semantics(
          liveRegion: true,
          child: Text(
            t.yubikey_lock.connect,
            textAlign: TextAlign.center,
            style: CoconutTypography.body1_16_Bold
                .setColor(context.coconutColors.primaryText)
                .copyWith(decoration: TextDecoration.none),
          ),
        ),
      ),
    ),
  );
}
