import 'package:coconut_wallet/services/payjoin/payjoin_config.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_session_manager.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final sentAt = DateTime(2026, 12, 2, 16, 29);

  test('a proposal waits fifteen minutes for a transaction before giving up', () {
    expect(PayjoinConfig.proposalTimeout, const Duration(minutes: 15));
    expect(hasPayjoinWaitTimedOut(since: sentAt, now: sentAt.add(const Duration(minutes: 14, seconds: 59))), isFalse);
    expect(hasPayjoinWaitTimedOut(since: sentAt, now: sentAt.add(const Duration(minutes: 15))), isTrue);
  });

  test('the remaining wait counts down to zero and stays there', () {
    expect(payjoinWaitRemaining(since: sentAt, now: sentAt.add(const Duration(minutes: 2, seconds: 15))),
        const Duration(minutes: 12, seconds: 45));
    expect(payjoinWaitRemaining(since: sentAt, now: sentAt.add(const Duration(hours: 13))), Duration.zero);
  });
}
