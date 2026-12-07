import 'dart:math' as math;

import 'package:coconut_wallet/model/safety/safety_state.dart';
import 'package:coconut_wallet/repository/shared_preference/safety_store.dart';
import 'package:coconut_wallet/services/safety/sweep_builder.dart';

enum FeeRateSource { fresh, lastGood, node }

typedef RescueFeeQuote = ({double rate, FeeRateSource source, DateTime? quotedAt, bool isConfirmed});

/// Resolves fees for rescue drafts, Move Now, and the Safety Assist review.
class RescueFeeResolver {
  RescueFeeResolver({SafetyStore? store, DateTime Function()? now}) : _store = store, _now = now ?? DateTime.now;

  final SafetyStore? _store;
  final DateTime Function() _now;
  ConfirmedRescueFee? _inMemoryConfirmation;
  ({double rate, DateTime at})? _lastUnconfirmedQuote;

  Future<RescueFeeQuote?> resolve({
    required Future<double?> Function() fetchApi,
    required Future<double?> Function() fetchElectrum,
    double? fallbackRate,
  }) async {
    final quotes = await Future.wait([_read(fetchApi), _read(fetchElectrum)]);
    final apiQuote = quotes[0];
    final electrumQuote = quotes[1];
    final store = _store;
    if (apiQuote != null && electrumQuote != null) {
      final confirmed = (rate: math.min(apiQuote.rate, electrumQuote.rate), at: _now().toUtc());
      if (store == null) {
        _inMemoryConfirmation = confirmed;
      } else {
        await store.update((state) => state.copyWith(confirmedRescueFee: confirmed));
      }
      return (rate: confirmed.rate, source: FeeRateSource.fresh, quotedAt: confirmed.at, isConfirmed: true);
    }

    final state = store?.load();
    final confirmed = _lastConfirmation(state);
    if (confirmed != null) return confirmed;

    final quote = apiQuote ?? electrumQuote;
    if (quote == null) return _offlineFallback(state, fallbackRate);
    _lastUnconfirmedQuote = quote;
    return (
      rate: quote.rate,
      source: apiQuote == null ? FeeRateSource.node : FeeRateSource.fresh,
      quotedAt: quote.at,
      isConfirmed: false,
    );
  }

  /// Reuses the available rate when a draft recalculates inside its quote interval.
  RescueFeeQuote? cached() {
    final state = _store?.load();
    return _lastConfirmation(state) ?? _offlineFallback(state, null);
  }

  RescueFeeQuote? _lastConfirmation(SafetyState? state) {
    final quote = state?.confirmedRescueFee ?? _inMemoryConfirmation;
    if (quote == null || !SweepFee.isSane(quote.rate)) return null;
    return (rate: quote.rate, source: FeeRateSource.lastGood, quotedAt: quote.at, isConfirmed: true);
  }

  RescueFeeQuote? _offlineFallback(SafetyState? state, double? fallbackRate) {
    final quote = SweepFee.isSane(fallbackRate) ? (rate: fallbackRate!, at: null) : _lastUnconfirmedQuote;
    final rate = quote?.rate ?? _lastDraftRate(state);
    return rate == null ? null : (rate: rate, source: FeeRateSource.lastGood, quotedAt: quote?.at, isConfirmed: false);
  }

  // Old drafts can still fund an offline estimate. Their historic quote metadata cannot confirm a rate.
  double? _lastDraftRate(SafetyState? state) {
    if (state == null) return null;
    RescueDraftSummary? latest;
    for (final entry in state.rescue.values) {
      final draft = entry.draft;
      if (draft == null || !SweepFee.isSane(draft.feeRate) || (draft.blocker != null && draft.feeRate == 0)) continue;
      if (latest == null || draft.preparedAt.isAfter(latest.preparedAt)) latest = draft;
    }
    return latest?.feeRate;
  }

  Future<({double rate, DateTime at})?> _read(Future<double?> Function() fetch) async {
    try {
      final rate = await fetch();
      return SweepFee.isSane(rate) ? (rate: rate!, at: _now().toUtc()) : null;
    } catch (_) {
      return null;
    }
  }
}
