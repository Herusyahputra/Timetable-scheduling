enum HazardAction { stop, uncertain }

enum HazardReason {
  hazardDetected,
  noObservation,
  staleObservation,
  invalidObservation,
  ambiguousObservation,
  modelAbsent,
  modelRejected,
  modelUnverified,
}

// This prototype has no approved navigation model.
enum HazardModelStatus { absent, rejected, unverified }

enum HazardSignal { observation, clear, danger, ambiguous }

class HazardObservation {
  const HazardObservation({
    required this.capturedAt,
    required this.signal,
    this.confidence,
  });

  /// Elapsed time on the same monotonic clock as the evaluator, not wall time.
  final Duration capturedAt;
  final HazardSignal signal;

  /// Null for categorical reports that do not supply a numeric model score.
  final double? confidence;
}

class HazardDecision {
  const HazardDecision._(this.action, this.reason);

  final HazardAction action;
  final HazardReason reason;
  bool get navigationAllowed => false;
  double? get distanceMeters => null;
}

class HazardDecisionEngine {
  const HazardDecisionEngine();

  static const maximumAge = Duration(milliseconds: 500);

  HazardDecision evaluate({
    required Duration now,
    required Iterable<HazardObservation> observations,
    HazardModelStatus modelStatus = HazardModelStatus.absent,
  }) {
    var hasObservation = false;
    var invalid = now.isNegative;
    var stale = false;
    var ambiguous = false;
    for (final observation in observations) {
      hasObservation = true;
      final confidence = observation.confidence;
      if (now.isNegative ||
          observation.capturedAt.isNegative ||
          observation.capturedAt > now ||
          (confidence != null &&
              (!confidence.isFinite ||
                  confidence < 0 ||
                  confidence > 1 ||
                  (confidence == 0 &&
                      observation.signal == HazardSignal.danger)))) {
        invalid = true;
        continue;
      }
      if (now - observation.capturedAt >= maximumAge) {
        stale = true;
        continue;
      }
      // A fresh warning can stop the user, but can never certify clearance.
      if (observation.signal == HazardSignal.danger) {
        return const HazardDecision._(
          HazardAction.stop,
          HazardReason.hazardDetected,
        );
      }
      ambiguous |= observation.signal == HazardSignal.ambiguous;
    }

    final reason = invalid
        ? HazardReason.invalidObservation
        : !hasObservation
        ? HazardReason.noObservation
        : stale
        ? HazardReason.staleObservation
        : ambiguous
        ? HazardReason.ambiguousObservation
        : switch (modelStatus) {
            HazardModelStatus.absent => HazardReason.modelAbsent,
            HazardModelStatus.rejected => HazardReason.modelRejected,
            HazardModelStatus.unverified => HazardReason.modelUnverified,
          };
    return HazardDecision._(HazardAction.uncertain, reason);
  }
}
