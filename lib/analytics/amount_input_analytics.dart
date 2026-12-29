import 'package:coconut_wallet/analytics/analytics_event_names.dart';
import 'package:coconut_wallet/analytics/analytics_parameter_names.dart';
import 'package:coconut_wallet/services/analytics_service.dart';

enum AmountInputScreen { receive, send }

extension AmountInputAnalytics on AnalyticsService {
  void logAmountInputUnitSwapped({required AmountInputScreen screen, required bool toFiat}) {
    logEvent(
      eventName: AnalyticsEventNames.amountInputUnitSwapped,
      parameters: {
        AnalyticsParameterNames.source: screen.name,
        AnalyticsParameterNames.inputMode: toFiat ? 'fiat' : 'bitcoin',
      },
    );
  }
}
