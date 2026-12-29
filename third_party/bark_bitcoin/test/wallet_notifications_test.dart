import 'dart:async';

import 'package:bark_bitcoin/bark_bitcoin.dart';
import 'package:bark_bitcoin/src/generated/bark.dart';
import 'package:test/test.dart';

/// Mirrors the native holder: each wait gets its own completer, and
/// [cancelNextNotificationWait] only affects a wait that is still pending.
class FakeNotificationHolder implements NotificationHolder {
  int cancelWaitCount = 0;
  int disposeCount = 0;
  int nextNotificationCallCount = 0;
  bool shouldThrow = false;

  Completer<WalletNotification?>? _pending;

  bool get isWaiting => _pending != null;

  /// Completes the pending wait with [event], as a wallet broadcast would.
  void deliver(WalletNotification event) {
    final pending = _pending;
    _pending = null;
    pending?.complete(event);
  }

  /// Fails the pending wait with [error], as a native wait failure would.
  void fail(Object error) {
    final pending = _pending;
    _pending = null;
    pending?.completeError(error);
  }

  @override
  void cancelNextNotificationWait() {
    cancelWaitCount++;
    final pending = _pending;
    _pending = null;
    pending?.complete(null);
  }

  @override
  Future<WalletNotification?> nextNotification() async {
    nextNotificationCallCount++;
    if (shouldThrow) {
      throw StateError('Simulated FFI failure');
    }
    final pending = Completer<WalletNotification?>();
    _pending = pending;
    return pending.future;
  }

  @override
  void dispose() {
    disposeCount++;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeWallet implements WalletInterface {
  final List<FakeNotificationHolder> createdHolders = [];
  FakeNotificationHolder Function()? holderFactory;

  @override
  NotificationHolder notifications() {
    final holder = holderFactory != null
        ? holderFactory!()
        : FakeNotificationHolder();
    createdHolders.add(holder);
    return holder;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('WalletNotificationStream Lifecycle', () {
    test(
      'disposes native holder exactly once on subscription cancellation',
      () async {
        final fakeWallet = FakeWallet();
        final stream = fakeWallet.notificationStream();

        final sub = stream.listen((_) {});
        expect(fakeWallet.createdHolders.length, equals(1));
        final holder = fakeWallet.createdHolders.first;

        expect(holder.nextNotificationCallCount, equals(1));
        expect(holder.disposeCount, equals(0));

        // Cancel subscription
        await sub.cancel();

        // Wait a microtask turn for the async polling loop finally block to run
        await pumpEventQueue();

        expect(holder.cancelWaitCount, equals(1));
        expect(holder.disposeCount, equals(1));
      },
    );

    test(
      'disposes native holder exactly once when nextNotification throws',
      () async {
        final fakeWallet = FakeWallet();
        final stream = fakeWallet.notificationStream();

        final fakeHolder = FakeNotificationHolder()..shouldThrow = true;
        fakeWallet.holderFactory = () => fakeHolder;

        final errorCompleter = Completer<Object>();
        final sub = stream.listen(
          (_) {},
          onError: (e) {
            if (!errorCompleter.isCompleted) errorCompleter.complete(e);
          },
        );

        final error = await errorCompleter.future;
        expect(error, isA<StateError>());

        await pumpEventQueue();
        expect(fakeHolder.disposeCount, equals(1));

        await sub.cancel();
      },
    );

    test('forwards notifications to the listener', () async {
      final fakeWallet = FakeWallet();
      final received = <WalletNotification>[];

      final sub = fakeWallet.notificationStream().listen(received.add);
      final holder = fakeWallet.createdHolders.single;

      final event = ChannelLaggingWalletNotification();
      holder.deliver(event);
      await pumpEventQueue();

      expect(received, equals([event]));
      expect(holder.isWaiting, isTrue);

      await sub.cancel();
    });

    test(
      'stops the old loop when re-subscribed while an event is in flight',
      () async {
        final fakeWallet = FakeWallet();
        final stream = fakeWallet.notificationStream();
        final received = <WalletNotification>[];

        final sub1 = stream.listen((_) {});
        final holder1 = fakeWallet.createdHolders.single;

        // The event resolves the native wait, so the cancel below finds
        // nothing pending and is a no-op. Re-subscribing in the same turn
        // gives the controller a listener again before the old loop resumes.
        holder1.deliver(ChannelLaggingWalletNotification());
        unawaited(sub1.cancel());
        final sub2 = stream.listen(received.add);
        final holder2 = fakeWallet.createdHolders[1];
        await pumpEventQueue();

        expect(holder1.disposeCount, equals(1));
        expect(holder1.isWaiting, isFalse);
        expect(holder1.nextNotificationCallCount, equals(1));
        expect(received, isEmpty);

        // Only the new holder feeds the stream from here on.
        final event = ChannelLaggingWalletNotification();
        holder2.deliver(event);
        await pumpEventQueue();
        expect(received, equals([event]));

        await sub2.cancel();
        await pumpEventQueue();
        expect(holder2.disposeCount, equals(1));
      },
    );

    test(
      'does not forward a replaced holder\'s wait failure to the new listener',
      () async {
        final fakeWallet = FakeWallet();
        final stream = fakeWallet.notificationStream();
        final errors = <Object>[];

        final sub1 = stream.listen((_) {});
        final holder1 = fakeWallet.createdHolders.single;

        // The failure resolves the native wait, so the cancel below finds
        // nothing pending and is a no-op. Re-subscribing in the same turn
        // gives the controller a listener again before the old loop resumes.
        holder1.fail(StateError('Simulated FFI failure'));
        unawaited(sub1.cancel());
        final sub2 = stream.listen((_) {}, onError: errors.add);
        final holder2 = fakeWallet.createdHolders[1];
        await pumpEventQueue();

        expect(errors, isEmpty);
        expect(holder1.disposeCount, equals(1));
        expect(holder2.isWaiting, isTrue);

        await sub2.cancel();
        await pumpEventQueue();
        expect(holder2.disposeCount, equals(1));
      },
    );

    test(
      're-subscribing creates a new holder and disposes both independently',
      () async {
        final fakeWallet = FakeWallet();
        final stream = fakeWallet.notificationStream();

        // First subscription
        final sub1 = stream.listen((_) {});
        expect(fakeWallet.createdHolders.length, equals(1));
        final holder1 = fakeWallet.createdHolders[0];

        await sub1.cancel();
        await pumpEventQueue();
        expect(holder1.disposeCount, equals(1));

        // Second subscription
        final sub2 = stream.listen((_) {});
        expect(fakeWallet.createdHolders.length, equals(2));
        final holder2 = fakeWallet.createdHolders[1];

        await sub2.cancel();
        await pumpEventQueue();
        expect(holder2.disposeCount, equals(1));
        expect(holder1.disposeCount, equals(1));
      },
    );
  });
}
