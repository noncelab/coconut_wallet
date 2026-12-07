import 'dart:async';

import 'package:coconut_wallet/routes/route_observer.dart';
import 'package:flutter/material.dart';

/// A management operation may be covered only by the routes it pushes itself.
class YubikeyRouteAttempt with RouteAware {
  YubikeyRouteAttempt(this._context) : _origin = ModalRoute.of(_context) {
    final origin = _origin;
    if (origin != null) routeObserver.subscribe(this, origin);
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        if (state == AppLifecycleState.detached ||
            (!_nativeShare && (state == AppLifecycleState.hidden || state == AppLifecycleState.paused))) {
          cancel();
        }
      },
    );
  }

  final BuildContext _context;
  final ModalRoute<dynamic>? _origin;
  final _owned = <Route<dynamic>>{};
  final _dismissOnCancel = <Route<dynamic>>{};
  final _cancelled = Completer<void>();
  late final AppLifecycleListener _lifecycle;
  bool _nativeShare = false;
  bool _disposed = false;

  Future<void> get cancelled => _cancelled.future;
  bool get wasCancelled => _cancelled.isCompleted;

  void own(Route<dynamic> route, {bool dismissOnCancel = true}) {
    if (wasCancelled || route == _origin || !_owned.add(route)) return;
    if (dismissOnCancel) _dismissOnCancel.add(route);
    if (route is ModalRoute) routeObserver.subscribe(this, route);
  }

  void ownTopRoute({bool dismissOnCancel = true}) {
    final top = _topRoute();
    if (top != null) own(top, dismissOnCancel: dismissOnCancel);
  }

  Route<dynamic>? _topRoute() {
    Route<dynamic>? top;
    _origin?.navigator?.popUntil((route) {
      top = route;
      return true;
    });
    return top;
  }

  void keepOnCancel(Route<dynamic> route) => _dismissOnCancel.remove(route);

  void nativeShareChanged(bool open) => _nativeShare = open;

  bool canOpenRoute() => isCurrent() && _origin?.isCurrent != false;

  bool isCurrent() {
    if (_disposed || wasCancelled) return false;
    if (_context.mounted &&
        _origin?.isActive != false &&
        (_origin?.isCurrent != false || _owned.any((route) => route.isCurrent))) {
      return true;
    }
    cancel();
    return false;
  }

  @override
  void didPushNext() {
    final covering = _topRoute();
    scheduleMicrotask(() {
      if (_disposed) return;
      // Callers claim their own routes after push returns. Remember this push even if it is popped first.
      if (covering != null && covering != _origin && !_owned.contains(covering)) {
        cancel();
      } else {
        isCurrent();
      }
    });
  }

  @override
  void didPop() {
    if (_origin?.isActive == false) cancel();
  }

  void cancel() {
    if (wasCancelled) return;
    _cancelled.complete();
    final routes = _dismissOnCancel.toList().reversed;
    scheduleMicrotask(() {
      for (final route in routes) {
        if (route.isActive) route.navigator?.removeRoute(route);
      }
    });
  }

  void dispose() {
    _disposed = true;
    routeObserver.unsubscribe(this);
    _lifecycle.dispose();
  }
}
