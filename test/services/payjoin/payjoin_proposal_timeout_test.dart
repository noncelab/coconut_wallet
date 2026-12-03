import 'package:coconut_wallet/services/payjoin/payjoin_config.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_session_manager.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final sentAt = DateTime(2026, 12, 2, 16, 29);

  test('a proposal waits fifteen minutes for a transaction before giving up', () {
    expect(PayjoinConfig.proposalTimeout, const Duration(minutes: 15));
    expect(isPayjoinProposalUnanswered(sentAt: sentAt, now: sentAt.add(const Duration(minutes: 14, seconds: 59))), isFalse);
    expect(isPayjoinProposalUnanswered(sentAt: sentAt, now: sentAt.add(const Duration(minutes: 15))), isTrue);
  });
}
