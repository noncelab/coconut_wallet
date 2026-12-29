import 'dart:async';
import 'dart:typed_data';

import 'package:coconut_wallet/repository/realm/payjoin_session_repository.dart';
import 'package:coconut_wallet/services/payjoin/ohttp_relay_pool.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_send_attempt.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_sender.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_session_persister.dart';
import 'package:convert/convert.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:payjoin/payjoin.dart' as pj;

import '../../repository/realm/test_realm_manager.dart';
import 'payjoin_test_vectors.dart';

void main() {
  late TestRealmManager realmManager;
  late PayjoinSessionRepository repository;

  setUp(() {
    realmManager = TestRealmManager();
    repository = PayjoinSessionRepository(realmManager);
  });

  tearDown(() => realmManager.dispose());

  test("sends the Original when every relay is run by the directory's operator", () async {
    final bip21 =
        pj.ReceiverBuilder(
          address: kTestReceiverAddress,
          directory: 'https://pj.bobspacebkk.com',
          ohttpKeys: pj.OhttpKeys.decode(bytes: Uint8List.fromList(hex.decode(kTestOhttpKeysHex))),
        ).build().save(persister: StoredReceiverSessionPersister(InMemoryPayjoinEventStore(), 'r')).pjUri().asString();
    final posted = <String>[];
    final attempt = PayjoinSendAttempt(
      repository: repository,
      sender: PayjoinSender(
        store: repository,
        relays: OhttpRelayPool(const ['https://relay.bobspacebkk.com']),
        post: (url, _, __) async {
          posted.add(url);
          return Uint8List(0);
        },
      ),
    );
    addTearDown(attempt.dispose);

    final running = attempt.run(
      walletId: 1,
      bip21: bip21,
      signedOriginalPsbt: kTestOriginalPsbt,
      originalTxHex: '00',
      feeRateSatPerVb: 2,
    );
    await pumpEventQueue();
    expect(attempt.stage.value, PayjoinSendStage.serverUnreachable);
    attempt.abandon();
    final outcome = await running;

    expect(outcome, isA<PayjoinSendFallsBack>());
    expect((outcome as PayjoinSendFallsBack).reason, isA<NoIndependentRelayException>());
    expect(posted, isEmpty);
    expect(repository.find(outcome.sessionId!)!.isClosed, isTrue);
  });

  group('when the receiver refuses the Original', () {
    late _SilentSender sender;
    late PayjoinSendAttempt attempt;
    late Future<PayjoinSendOutcome> running;
    var onNode = false;

    setUp(() async {
      onNode = false;
      sender = _SilentSender()..refuses = true;
      attempt = PayjoinSendAttempt(
        repository: repository,
        sender: sender,
        patience: const Duration(milliseconds: 30),
        pollInterval: const Duration(milliseconds: 5),
      );
      running = attempt.run(
        walletId: 1,
        bip21: 'bitcoin:x',
        signedOriginalPsbt: kTestOriginalPsbt,
        originalTxHex: '00',
        feeRateSatPerVb: 2,
        isOriginalOnNode: () async => onNode,
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });

    tearDown(() => attempt.dispose());

    test('waits for the sender and marks the refusal', () async {
      expect(attempt.stage.value, PayjoinSendStage.cannotJoin);
      attempt.abandon();
      expect(await running, isA<PayjoinSendFallsBack>());
    });

    test('ends as sent once the receiver broadcasts the Original', () async {
      onNode = true;
      final outcome = await running;
      expect(outcome, isA<PayjoinSendOriginalSent>());
      expect(repository.find(outcome.sessionId!)!.isClosed, isTrue);
      expect(repository.readValue(outcome.sessionId!, PayjoinSendValues.interruptedAt), isNull);
    });

    test('closes without sending when the sender closes', () async {
      attempt.close();
      final outcome = await running;
      expect(outcome, isA<PayjoinSendClosed>());
      expect(sender.cancelled, isTrue);
      expect(repository.find(outcome.sessionId!)!.isClosed, isTrue);
      expect(repository.readValue(outcome.sessionId!, PayjoinSendValues.interruptedAt), isNotNull);
    });
  });

  group('when the receiver does not answer in time', () {
    late _SilentSender sender;
    late PayjoinSendAttempt attempt;
    late Future<PayjoinSendOutcome> running;
    var inWallet = false;

    setUp(() async {
      inWallet = false;
      sender = _SilentSender();
      attempt = PayjoinSendAttempt(
        repository: repository,
        sender: sender,
        patience: const Duration(milliseconds: 30),
        pollInterval: const Duration(milliseconds: 5),
      );
      running = attempt.run(
        walletId: 1,
        bip21: 'bitcoin:x',
        signedOriginalPsbt: kTestOriginalPsbt,
        originalTxHex: '00',
        feeRateSatPerVb: 2,
        isOriginalInWallet: () => inWallet,
      );
      await Future<void>.delayed(const Duration(milliseconds: 80));
    });

    tearDown(() => attempt.dispose());

    test('keeps waiting without sending the Original', () async {
      expect(attempt.stage.value, PayjoinSendStage.receiverSilent);
      expect(attempt.deadline.value, isNull);
      final steps = sender.steps;
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(sender.steps, greaterThan(steps));
      expect(sender.cancelled, isFalse);

      attempt.abandon();
      expect(await running, isA<PayjoinSendFallsBack>());
      expect(sender.cancelled, isTrue);
    });

    test('ends as sent once the Original shows up in the wallet', () async {
      inWallet = true;

      final outcome = await running.timeout(const Duration(milliseconds: 200));
      expect(outcome, isA<PayjoinSendOriginalSent>());
      expect(sender.cancelled, isTrue);
      expect(repository.find(outcome.sessionId!)!.isClosed, isTrue);
      expect(repository.readValue(outcome.sessionId!, PayjoinSendValues.interruptedAt), isNull);
    });

    test('ends as sent even during a long server request', () async {
      sender.hold = Completer<void>();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      inWallet = true;

      final outcome = await running.timeout(const Duration(milliseconds: 200));
      expect(outcome, isA<PayjoinSendOriginalSent>());
      sender.hold!.complete();
    });

    test('closing while waiting sends nothing and closes the session', () async {
      final id = repository.openSessions(role: PayjoinRole.send).single.id;

      attempt.close();

      final outcome = await running;
      expect(outcome, isA<PayjoinSendClosed>());
      expect(sender.cancelled, isTrue);
      expect(repository.find(id)!.isClosed, isTrue);
      expect(repository.readValue(id, PayjoinSendValues.interruptedAt), isNotNull);
    });

    test('closing during a long server request closes at once', () async {
      sender.hold = Completer<void>();
      await Future<void>.delayed(const Duration(milliseconds: 20));

      attempt.close();

      final outcome = await running.timeout(const Duration(milliseconds: 200));
      expect(outcome, isA<PayjoinSendClosed>());
      sender.hold!.complete();
    });

    test('sending without payjoin during a long server request sends at once', () async {
      sender.hold = Completer<void>();
      await Future<void>.delayed(const Duration(milliseconds: 20));

      attempt.abandon();

      final outcome = await running.timeout(const Duration(milliseconds: 200));
      expect(outcome, isA<PayjoinSendFallsBack>());
      sender.hold!.complete();
    });

    test('the receiver has the Original once it answered', () async {
      expect(attempt.originalDelivered, isTrue);
      attempt.abandon();
      await running;
    });

    test('an unexpected error after the receiver has the Original asks before sending', () async {
      sender.error = StateError('unreadable answer');
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(attempt.stage.value, PayjoinSendStage.cannotJoin);
      attempt.close();
      expect(await running, isA<PayjoinSendClosed>());
    });

    test("still takes the receiver's late proposal", () async {
      sender.proposal = true;
      expect(await running, isA<PayjoinSendProposal>());
    });
  });

  test('closing before the Original reached the receiver leaves no stopped send', () async {
    final sender = _SilentSender()..error = const NoOhttpRelayAvailableException('down');
    final attempt = PayjoinSendAttempt(
      repository: repository,
      sender: sender,
      patience: const Duration(seconds: 5),
      pollInterval: const Duration(milliseconds: 5),
    );
    addTearDown(attempt.dispose);
    final running = attempt.run(
      walletId: 1,
      bip21: 'bitcoin:x',
      signedOriginalPsbt: kTestOriginalPsbt,
      originalTxHex: '00',
      feeRateSatPerVb: 2,
    );
    await Future<void>.delayed(const Duration(milliseconds: 30));
    final id = repository.openSessions(role: PayjoinRole.send).single.id;
    expect(attempt.originalDelivered, isFalse);

    attempt.close();

    expect(await running, isA<PayjoinSendClosed>());
    expect(repository.find(id)!.isClosed, isTrue);
    expect(repository.readValue(id, PayjoinSendValues.interruptedAt), isNull);
  });

  test('an unexpected error before the receiver has the Original asks before sending', () async {
    final sender = _SilentSender()..error = StateError('bad request');
    final attempt = PayjoinSendAttempt(
      repository: repository,
      sender: sender,
      patience: const Duration(seconds: 5),
      pollInterval: const Duration(milliseconds: 5),
    );
    addTearDown(attempt.dispose);
    final running = attempt.run(
      walletId: 1,
      bip21: 'bitcoin:x',
      signedOriginalPsbt: kTestOriginalPsbt,
      originalTxHex: '00',
      feeRateSatPerVb: 2,
    );
    await Future<void>.delayed(const Duration(milliseconds: 30));

    expect(attempt.stage.value, PayjoinSendStage.serverUnreachable);
    expect(attempt.sessionId, isNotNull);
    attempt.close();
    expect(await running, isA<PayjoinSendClosed>());
    expect(repository.readValue(attempt.sessionId!, PayjoinSendValues.interruptedAt), isNull);
  });

  group('detaching from the screen', () {
    late _SilentSender sender;
    late PayjoinSendAttempt attempt;

    setUp(() {
      sender = _SilentSender();
      attempt = PayjoinSendAttempt(
        repository: repository,
        sender: sender,
        patience: const Duration(milliseconds: 30),
        pollInterval: const Duration(milliseconds: 5),
      );
    });

    tearDown(() => attempt.dispose());

    Future<PayjoinSendOutcome> start({Map<String, String> resumeValues = const {}}) => attempt.run(
      walletId: 1,
      bip21: 'bitcoin:x',
      signedOriginalPsbt: kTestOriginalPsbt,
      originalTxHex: '00',
      feeRateSatPerVb: 2,
      resumeValues: resumeValues,
    );

    test('detach keeps the session open and returns detached', () async {
      final running = start();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final id = repository.openSessions(role: PayjoinRole.send).single.id;

      attempt.detach();

      final outcome = await running;
      expect(outcome, isA<PayjoinSendDetached>());
      expect(outcome.sessionId, id);
      expect(sender.cancelled, isFalse);
      expect(repository.find(id)!.isClosed, isFalse);
      expect(repository.readValue(id, PayjoinSendValues.interruptedAt), isNull);
      expect(repository.readValue(id, PayjoinSendValues.detachedAt), isNotNull);
    });

    test('detach while asking about the server keeps the session open', () async {
      sender.error = const NoOhttpRelayAvailableException(null);
      final running = start();
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(attempt.stage.value, PayjoinSendStage.serverUnreachable);

      attempt.detach();

      final outcome = await running;
      expect(outcome, isA<PayjoinSendDetached>());
      expect(repository.find(outcome.sessionId!)!.isClosed, isFalse);
    });

    test('run saves resume values', () async {
      final running = start(
        resumeValues: {PayjoinSendValues.unsignedPsbt: 'unsigned', PayjoinSendValues.feeRate: '2.0'},
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final id = repository.openSessions(role: PayjoinRole.send).single.id;

      expect(repository.readValue(id, PayjoinSendValues.unsignedPsbt), 'unsigned');
      expect(repository.readValue(id, PayjoinSendValues.feeRate), '2.0');
      attempt.detach();
      await running;
    });

    test('waiting records that the receiver has the Original', () async {
      final running = start();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final id = repository.openSessions(role: PayjoinRole.send).single.id;

      expect(repository.readValue(id, PayjoinSendValues.delivered), isNotNull);
      attempt.detach();
      await running;
    });

    test('a proposal records when it arrived', () async {
      sender.proposal = true;
      final outcome = await start();

      expect(outcome, isA<PayjoinSendProposal>());
      expect(
        DateTime.tryParse(repository.readValue(outcome.sessionId!, PayjoinSendValues.proposalAt) ?? ''),
        isNotNull,
      );
    });
  });
}

class _SilentSender implements PayjoinSender {
  int steps = 0;
  bool cancelled = false;
  bool proposal = false;
  bool refuses = false;
  Completer<void>? hold;
  Object? error;

  @override
  void begin({
    required String sessionId,
    required String bip21,
    required String originalPsbt,
    required double feeRateSatPerVb,
  }) {}

  @override
  Future<PayjoinSendProgress> step(String sessionId) async {
    steps++;
    await hold?.future;
    if (error case final error?) throw error;
    if (refuses) return const PayjoinSendFallback('refused');
    if (proposal) return const PayjoinCheckedProposal.forTesting('psbt');
    return const PayjoinSendWaiting();
  }

  @override
  void cancel(String sessionId) => cancelled = true;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
