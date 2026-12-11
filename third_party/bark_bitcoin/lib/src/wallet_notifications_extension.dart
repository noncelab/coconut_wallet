import 'dart:async';
import 'generated/bark.dart';

extension WalletNotificationsExtension on WalletInterface {
  /// Returns a broadcast [Stream] of [WalletNotification]s.
  ///
  /// The stream starts a polling loop (backed by a [NotificationHolder]) the
  /// first time a listener subscribes, and cancels the underlying wait when
  /// the last listener unsubscribes. Re-subscribing after all listeners have
  /// cancelled creates a fresh [NotificationHolder] and restarts the loop.
  Stream<WalletNotification> notificationStream() {
    NotificationHolder? holder;
    late StreamController<WalletNotification> controller;

    controller = StreamController<WalletNotification>.broadcast(
      onListen: () {
        // Captured locally so the async loop is independent of later nulling.
        final localHolder = notifications();
        holder = localHolder;
        () async {
          // The loop stays live only while `holder` is still `localHolder`.
          // `controller.hasListener` is not enough: a cancel that lands while
          // no native wait is pending is a no-op, and a quick re-subscribe
          // would make this stale loop look live again.
          try {
            while (identical(holder, localHolder)) {
              final event = await localHolder.nextNotification();
              if (event == null || !identical(holder, localHolder)) {
                break; // null signals cancellation
              }
              controller.add(event);
            }
          } catch (e, st) {
            // A replaced holder's failure must not reach the new listener.
            if (identical(holder, localHolder)) {
              controller.addError(e, st);
            }
          } finally {
            localHolder.dispose();
            if (identical(holder, localHolder)) {
              holder = null;
            }
          }
        }();
      },
      onCancel: () {
        // Called when the last listener unsubscribes.
        holder?.cancelNextNotificationWait();
        holder = null;
      },
    );

    return controller.stream;
  }
}
