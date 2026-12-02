import 'package:coconut_wallet/services/payjoin/payjoin_config.dart';
import 'package:coconut_wallet/services/payjoin/payjoin_session_manager.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final sentAt = DateTime(2026, 12, 2, 16, 29);

  test('a proposal waits five minutes for a transaction before giving up', () {
    expect(PayjoinConfig.proposalTimeout, const Duration(minutes: 5));
    expect(isPayjoinProposalUnanswered(sentAt: sentAt, now: sentAt.add(const Duration(minutes: 4, seconds: 59))), isFalse);
    expect(isPayjoinProposalUnanswered(sentAt: sentAt, now: sentAt.add(const Duration(minutes: 5))), isTrue);
  });
}
