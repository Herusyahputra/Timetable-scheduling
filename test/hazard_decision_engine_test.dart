import 'package:flutter_test/flutter_test.dart';
import 'package:timetable/features/assistant/domain/services/hazard_decision_engine.dart';

void main() {
  const engine = HazardDecisionEngine();
  const now = Duration(seconds: 1);

  HazardDecision decide(
    List<HazardObservation> observations, {
    HazardModelStatus modelStatus = HazardModelStatus.absent,
    Duration at = now,
  }) => engine.evaluate(
    now: at,
    observations: observations,
    modelStatus: modelStatus,
  );

  test('no observations never grant navigation or invented distance', () {
    final decision = decide([]);
    expect(decision.action, HazardAction.uncertain);
    expect(decision.reason, HazardReason.noObservation);
    expect(decision.navigationAllowed, isFalse);
    expect(decision.distanceMeters, isNull);
  });

  for (final status in HazardModelStatus.values) {
    test('$status cannot turn a clear observation into navigation', () {
      final decision = decide([
        const HazardObservation(capturedAt: now, signal: HazardSignal.clear),
      ], modelStatus: status);
      expect(decision.action, HazardAction.uncertain);
      expect(decision.reason, switch (status) {
        HazardModelStatus.absent => HazardReason.modelAbsent,
        HazardModelStatus.rejected => HazardReason.modelRejected,
        HazardModelStatus.unverified => HazardReason.modelUnverified,
      });
      expect(decision.navigationAllowed, isFalse);
      expect(decision.distanceMeters, isNull);
    });
  }

  test('fresh hazard outranks clear, ambiguity and rejected models', () {
    const observations = [
      HazardObservation(capturedAt: now, signal: HazardSignal.clear),
      HazardObservation(capturedAt: now, signal: HazardSignal.ambiguous),
      HazardObservation(
        capturedAt: now,
        signal: HazardSignal.danger,
        confidence: 0.7,
      ),
    ];
    for (final ordered in [observations, observations.reversed.toList()]) {
      final decision = decide(ordered, modelStatus: HazardModelStatus.rejected);
      expect(decision.action, HazardAction.stop);
      expect(decision.reason, HazardReason.hazardDetected);
      expect(decision.navigationAllowed, isFalse);
      expect(decision.distanceMeters, isNull);
    }
  });

  test('categorical hazard needs no fabricated confidence', () {
    final decision = decide([
      const HazardObservation(capturedAt: now, signal: HazardSignal.danger),
    ]);
    expect(decision.action, HazardAction.stop);
  });

  for (final confidence in [
    double.nan,
    double.infinity,
    -double.infinity,
    -0.1,
    1.1,
    0.0,
  ]) {
    test(
      'invalid or contradictory hazard confidence $confidence is uncertain',
      () {
        final decision = decide([
          HazardObservation(
            capturedAt: now,
            signal: HazardSignal.danger,
            confidence: confidence,
          ),
        ]);
        expect(decision.action, HazardAction.uncertain);
        expect(decision.reason, HazardReason.invalidObservation);
      },
    );
  }

  test('500ms freshness boundary uses elapsed time, not wall time', () {
    const observation = HazardObservation(
      capturedAt: now,
      signal: HazardSignal.danger,
    );
    expect(
      decide([observation], at: now + const Duration(milliseconds: 499)).action,
      HazardAction.stop,
    );
    final stale = decide([
      observation,
    ], at: now + const Duration(milliseconds: 500));
    expect(stale.action, HazardAction.uncertain);
    expect(stale.reason, HazardReason.staleObservation);
  });

  test('future and negative timestamps are ambiguous, not fresh', () {
    for (final time in [now + const Duration(microseconds: 1), -now]) {
      final decision = decide([
        HazardObservation(capturedAt: time, signal: HazardSignal.danger),
      ]);
      expect(decision.action, HazardAction.uncertain);
      expect(decision.reason, HazardReason.invalidObservation);
    }
  });

  test('fresh hazard still outranks a stale or invalid other observation', () {
    final decision = decide([
      const HazardObservation(
        capturedAt: Duration.zero,
        signal: HazardSignal.clear,
      ),
      const HazardObservation(
        capturedAt: now,
        signal: HazardSignal.clear,
        confidence: double.nan,
      ),
      const HazardObservation(capturedAt: now, signal: HazardSignal.danger),
    ]);
    expect(decision.action, HazardAction.stop);
  });

  test('ambiguous observations remain explicitly uncertain', () {
    final decision = decide([
      const HazardObservation(capturedAt: now, signal: HazardSignal.ambiguous),
    ]);
    expect(decision.reason, HazardReason.ambiguousObservation);
    expect(decision.navigationAllowed, isFalse);
  });
}
