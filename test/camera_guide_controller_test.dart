import 'dart:async';
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:google_mlkit_object_detection/google_mlkit_object_detection.dart';
import 'package:timetable/features/assistant/data/datasources/vision_guide_remote_data_source.dart';
import 'package:timetable/features/assistant/domain/services/hazard_decision_engine.dart';
import 'package:timetable/features/assistant/presentation/controllers/camera_guide_controller.dart';
import 'package:timetable/features/assistant/presentation/pages/camera_guide_page.dart';
import 'package:timetable/features/assistant/presentation/models/camera_guide_copy.dart';

import 'helpers/localized_test_app.dart';
import 'package:timetable/features/assistant/presentation/models/room_exit_demo.dart';

class _RecordingTts extends FlutterTts {
  final calls = <String>[];
  Completer<void>? stopGate;
  Completer<void>? languageGate;

  @override
  Future<dynamic> stop() async {
    calls.add('stop');
    await stopGate?.future;
  }

  @override
  Future<dynamic> setLanguage(String language) async {
    await languageGate?.future;
    return 1;
  }

  @override
  Future<dynamic> speak(String text, {bool focus = false}) async =>
      calls.add('speak:$text');
}

class _TestCamera extends CameraController {
  _TestCamera({this.initialization, this.streaming})
    : super(
        const CameraDescription(
          name: 'test',
          lensDirection: CameraLensDirection.back,
          sensorOrientation: 90,
        ),
        ResolutionPreset.medium,
      ) {
    value = value.copyWith(isInitialized: initialization == null);
  }

  final Completer<void>? initialization;
  final Completer<void>? streaming;
  void Function(CameraImage)? onFrame;
  int disposals = 0;

  @override
  Future<void> initialize() async {
    await initialization?.future;
    value = value.copyWith(isInitialized: true);
  }

  @override
  Future<void> startImageStream(onLatestImageAvailable onAvailable) async {
    await streaming?.future;
    onFrame = onAvailable;
    value = value.copyWith(isStreamingImages: true);
  }

  @override
  Future<void> stopImageStream() async {
    value = value.copyWith(isStreamingImages: false);
  }

  @override
  // Allow the fake to deliver late native callbacks after disposal.
  // ignore: must_call_super
  Future<void> dispose() async {
    disposals++;
  }
}

class _TestDetector extends ObjectDetector {
  _TestDetector()
    : super(
        options: ObjectDetectorOptions(
          mode: DetectionMode.stream,
          classifyObjects: true,
          multipleObjects: true,
        ),
      );

  bool fail = false;
  Completer<List<DetectedObject>>? pending;
  int closes = 0;

  @override
  Future<List<DetectedObject>> processImage(InputImage inputImage) async {
    if (fail) throw StateError('test detector failure');
    if (pending != null) return pending!.future;
    return [
      DetectedObject(
        boundingBox: const Rect.fromLTWH(0, 0, 1, 1),
        labels: [Label(text: 'test object', confidence: 0.8, index: 0)],
        trackingId: 1,
      ),
    ];
  }

  @override
  Future<void> close() async {
    closes++;
  }
}

class _TestVision extends VisionGuideRemoteDataSource {
  final requests = <Completer<VisionGuideResult?>>[];
  Completer<void> requested = Completer<void>();

  @override
  Future<VisionGuideResult?> analyzeJpeg(
    Uint8List bytes, {
    required String languageTag,
  }) {
    final pending = Completer<VisionGuideResult?>();
    requests.add(pending);
    if (!requested.isCompleted) requested.complete();
    return pending.future;
  }
}

class _TestTick implements Timer {
  _TestTick(this.callback);
  final void Function() callback;
  @override
  bool isActive = true;
  @override
  int tick = 0;
  void fire() {
    if (!isActive) return;
    tick++;
    callback();
  }

  @override
  void cancel() => isActive = false;
}

// The public legacy constructor avoids adding a platform-interface dependency.
CameraImage _frame({int format = 17, int stride = 2}) =>
    // ignore: deprecated_member_use
    CameraImage.fromPlatformData({
      'format': format,
      'width': 2,
      'height': 2,
      'planes': [
        {
          'bytes': Uint8List.fromList([90, 90, 90, 90, 128, 128]),
          'bytesPerRow': stride,
          'bytesPerPixel': 1,
        },
      ],
    });

class _SafetyHarness {
  _SafetyHarness({this.demoEnabled = false});
  final bool demoEnabled;
  final tts = _RecordingTts();
  final vision = _TestVision();
  final cameras = <_TestCamera>[];
  final detectors = <_TestDetector>[];
  Duration now = Duration.zero;
  Completer<void>? nextInitialization;
  Completer<void>? nextStreaming;
  late _TestTick timer;
  late final controller = CameraGuideController(
    demoEnabled: demoEnabled,
    tts: tts,
    vision: vision,
    monotonicNow: () => now,
    scheduleWatchdog: (_, callback) => timer = _TestTick(callback),
    cameraFactory: () async {
      final camera = _TestCamera(
        initialization: nextInitialization,
        streaming: nextStreaming,
      );
      nextInitialization = null;
      nextStreaming = null;
      cameras.add(camera);
      return camera;
    },
    detectorFactory: () {
      final detector = _TestDetector();
      detectors.add(detector);
      return detector;
    },
  );

  Future<void> start() => controller.start();

  Future<void> frame() async {
    cameras.last.onFrame!(_frame());
    await flush();
  }

  Future<void> flush() => Future<void>.delayed(Duration.zero);

  Future<void> close() async {
    await controller.stop();
    controller.dispose();
    await flush();
  }
}

class _TrackingCameraGuideController extends CameraGuideController {
  _TrackingCameraGuideController() : super(tts: _RecordingTts());

  int restartCalls = 0;
  int announceCalls = 0;

  @override
  Future<void> start() async {}

  @override
  Future<void> restart() async {
    restartCalls += 1;
  }

  @override
  Future<void> announceGuideActive(String message) async {
    announceCalls += 1;
  }

  void activate() {
    state = CameraGuideState.active;
    notifyListeners();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'manual demo speaks concise directions and never enables navigation',
    () async {
      final h = _SafetyHarness(demoEnabled: true);
      addTearDown(h.close);
      await h.start();
      await h.frame();
      await h.controller.announceDemoStep(RoomExitDemoStep.straight);
      expect(h.tts.calls.last, 'speak:Maju ke depan');
      expect(h.controller.safetyDecision.navigationAllowed, isFalse);
      h.now = const Duration(seconds: 1);
      final count = h.tts.calls.where((c) => c == 'speak:Belok ke kiri').length;
      await h.controller.announceDemoStep(RoomExitDemoStep.left);
      await h.flush();
      expect(h.tts.calls.where((c) => c == 'speak:Belok ke kiri').length, count);
    },
  );

  test('disabled demo is silent', () async {
    final h = _SafetyHarness();
    addTearDown(h.close);
    await h.start();
    await h.frame();
    await h.controller.announceDemoStep(RoomExitDemoStep.straight);
    expect(h.tts.calls, isNot(contains('speak:Maju ke depan')));
  });

  test('danger overrides a requested demo step', () async {
    final h = _SafetyHarness(demoEnabled: true);
    addTearDown(h.close);
    await h.start();
    await h.frame();
    await h.vision.requested.future;
    h.vision.requests.single.complete(
      const VisionGuideResult(spokenText: 'ignored', hazardLevel: 'danger'),
    );
    await h.flush();
    await h.controller.announceDemoStep(RoomExitDemoStep.right);
    await h.flush();
    expect(h.tts.calls, isNot(contains('speak:Belok ke kanan')));
    expect(h.tts.calls.last, 'speak:${h.controller.copy.safetyStop}');
  });

  test('continuous same-label frames do not restart safety speech', () async {
    final h = _SafetyHarness();
    addTearDown(h.close);
    await h.start();
    await h.frame();
    final initialCalls = List<String>.of(h.tts.calls);
    for (var milliseconds = 200; milliseconds <= 2200; milliseconds += 200) {
      h.now = Duration(milliseconds: milliseconds);
      await h.frame();
      h.timer.fire();
      await h.flush();
    }
    expect(h.tts.calls, initialCalls);
    h.now = const Duration(milliseconds: 2800);
    h.timer.fire();
    await h.flush();
    expect(
      h.tts.calls.where((call) => call == 'stop').length,
      initialCalls.where((call) => call == 'stop').length + 1,
    );
  });

  for (final pendingSpeech in [false, true]) {
    test(
      'speech evidence expires despite an already stale remote reason (pending: $pendingSpeech)',
      () async {
        final h = _SafetyHarness();
        addTearDown(h.close);
        await h.start();
        await h.frame();
        await h.vision.requested.future;
        h.vision.requests.single.complete(
          const VisionGuideResult(
            spokenText: 'Ignored scene text',
            hazardLevel: 'clear',
          ),
        );
        await h.flush();
        h.now = const Duration(milliseconds: 500);
        h.timer.fire();
        await h.flush();
        expect(
          h.controller.safetyDecision.reason,
          HazardReason.staleObservation,
        );
        h.now = const Duration(milliseconds: 4500);
        if (pendingSpeech) h.tts.languageGate = Completer<void>();
        await h.frame();
        final speechStart = h.tts.calls.length;
        final stops = h.tts.calls.where((call) => call == 'stop').length;
        h.now = const Duration(milliseconds: 5000);
        h.timer.fire();
        await h.flush();
        h.tts.languageGate?.complete();
        await h.flush();
        expect(h.tts.calls.where((call) => call == 'stop').length, stops + 1);
        expect(
          h.tts.calls.skip(speechStart).join(),
          isNot(contains('test object')),
        );
        expect(h.tts.calls.last, contains(h.controller.copy.safetyUncertain));
      },
    );
  }

  test('unresolved TTS stop cannot block native camera cleanup', () async {
    final h = _SafetyHarness();
    final gate = Completer<void>();
    addTearDown(() async {
      h.tts.stopGate = null;
      await h.close();
    });
    await h.start();
    h.tts.stopGate = gate;
    final stopping = h.controller.stop();
    await h.flush();
    final closedBeforeSpeech = h.cameras.single.disposals == 1;
    // Unblock cleanup only on the red implementation so a failure cannot hang.
    if (!closedBeforeSpeech) gate.complete();
    expect(closedBeforeSpeech, isTrue);
    expect(h.cameras.single.value.isStreamingImages, isFalse);
    await stopping.timeout(const Duration(seconds: 2));
    expect(gate.isCompleted, isFalse);
  });

  for (final pendingStage in ['initialize', 'stream']) {
    test(
      'background during deferred $pendingStage cancels startup and resumes safely',
      () async {
        final h = _SafetyHarness();
        addTearDown(h.close);
        final pending = Completer<void>();
        if (pendingStage == 'initialize') {
          h.nextInitialization = pending;
        } else {
          h.nextStreaming = pending;
        }
        final starting = h.start();
        await h.flush();
        await h.start();
        expect(h.cameras, hasLength(1));
        h.controller.didChangeAppLifecycleState(AppLifecycleState.inactive);
        await h.flush();
        pending.complete();
        await starting;
        await h.flush();
        expect(h.controller.state, CameraGuideState.stopped);
        expect(h.cameras.first.value.isStreamingImages, isFalse);
        expect(h.tts.calls.where((call) => call.startsWith('speak:')), isEmpty);
        h.controller.didChangeAppLifecycleState(AppLifecycleState.resumed);
        await h.flush();
        expect(h.cameras, hasLength(2));
        expect(h.controller.state, CameraGuideState.active);
        expect(h.controller.safetyDecision.navigationAllowed, isFalse);
      },
    );
  }

  test('manual stop supersedes a restart waiting for cleanup', () async {
    final h = _SafetyHarness();
    addTearDown(h.close);
    await h.start();
    h.tts.stopGate = Completer<void>();
    final restarting = h.controller.restart();
    await h.flush();
    final stopping = h.controller.stop();
    h.tts.stopGate!.complete();
    await restarting;
    await stopping;
    expect(h.controller.state, CameraGuideState.stopped);
    expect(h.cameras, hasLength(1));
    expect(h.cameras.single.disposals, 1);
  });

  test(
    'safety copy distinguishes movement STOP from camera stopped in four locales',
    () {
      final base = CameraGuideCopy.indonesian();
      for (final tag in ['id-ID', 'en-US', 'zh-CN', 'ar-SA']) {
        final copy = CameraGuideCopy(
          languageTag: tag,
          loading: base.loading,
          active: base.active,
          unavailable: base.unavailable,
          offline: base.offline,
          stopped: base.stopped,
          noClearObject: base.noClearObject,
          objectCount: base.objectCount,
          labelsDetected: base.labelsDetected,
        );
        expect(copy.safetyStop, isNot(copy.stopped));
        expect(copy.safetyUncertain, isNot(copy.stopped));
        expect(copy.safetyStop, isNotEmpty);
        expect(copy.safetyUncertain, isNotEmpty);
      }
    },
  );

  test(
    'fresh remote danger interrupts cooldown; local labels cannot erase STOP',
    () async {
      final h = _SafetyHarness();
      addTearDown(h.close);
      await h.start();
      await h.controller.announceGuideActive('Walk forward');
      await h.flush();
      expect(h.tts.calls, isNot(contains('speak:Walk forward')));
      await h.frame();
      await h.vision.requested.future;
      h.vision.requests.single.complete(
        const VisionGuideResult(
          spokenText: 'Walk left for two meters',
          hazardLevel: 'danger',
        ),
      );
      await h.flush();
      expect(h.controller.safetyDecision.action, HazardAction.stop);
      expect(h.tts.calls.sublist(h.tts.calls.length - 2), [
        'stop',
        'speak:${h.controller.copy.safetyStop}',
      ]);
      expect(h.controller.message, h.controller.copy.safetyStop);
      expect(h.tts.calls.join(), isNot(contains('Walk left')));
      await h.frame();
      expect(h.controller.safetyDecision.action, HazardAction.stop);
      expect(h.controller.message, h.controller.copy.safetyStop);
      expect(h.controller.safetyDecision.navigationAllowed, isFalse);
      expect(h.controller.safetyDecision.distanceMeters, isNull);
    },
  );

  for (final level in ['clear', 'danger']) {
    test('remote $level from a 500ms old frame is not live guidance', () async {
      final h = _SafetyHarness();
      addTearDown(h.close);
      await h.start();
      await h.frame();
      await h.vision.requested.future;
      h.now = const Duration(milliseconds: 500);
      h.timer.fire();
      h.vision.requests.single.complete(
        VisionGuideResult(spokenText: 'Walk forward now', hazardLevel: level),
      );
      await h.flush();
      expect(h.controller.safetyDecision.action, HazardAction.uncertain);
      expect(h.controller.safetyDecision.reason, HazardReason.staleObservation);
      expect(h.controller.message, contains(h.controller.copy.safetyUncertain));
      expect(h.tts.calls.join(), isNot(contains('Walk forward')));
    });
  }

  test(
    'watchdog expires evidence even while no frame callbacks arrive',
    () async {
      final h = _SafetyHarness();
      addTearDown(h.close);
      await h.start();
      await h.frame();
      expect(h.controller.message, contains('test object'));
      h.now = const Duration(milliseconds: 500);
      h.timer.fire();
      await h.flush();
      expect(h.controller.safetyDecision.reason, HazardReason.staleObservation);
      expect(h.controller.message, isNot(contains('test object')));
      expect(h.controller.message, contains(h.controller.copy.safetyUncertain));
    },
  );

  test(
    'old stream, detector and remote completion cannot cross stop/restart',
    () async {
      final h = _SafetyHarness();
      addTearDown(h.close);
      await h.start();
      final oldFrameCallback = h.cameras.single.onFrame!;
      final oldDetector = h.detectors.single;
      oldDetector.pending = Completer<List<DetectedObject>>();
      await h.frame();
      await h.vision.requested.future;
      await h.controller.restart();
      oldFrameCallback(_frame());
      oldDetector.pending!.complete([]);
      h.vision.requests.single.complete(
        const VisionGuideResult(
          spokenText: 'Old direction',
          hazardLevel: 'danger',
        ),
      );
      await h.flush();
      expect(h.controller.safetyDecision.action, HazardAction.uncertain);
      expect(h.controller.safetyDecision.reason, HazardReason.noObservation);
      expect(h.controller.message, isNot(contains('Old direction')));
      expect(h.cameras.first.disposals, 1);
      expect(oldDetector.closes, 1);
      expect(h.cameras.last.value.isStreamingImages, isTrue);
    },
  );

  test(
    'fresh clear is observation only; rejected tactile cannot be enabled',
    () async {
      final h = _SafetyHarness();
      addTearDown(h.close);
      await h.start();
      await h.frame();
      await h.vision.requested.future;
      h.vision.requests.single.complete(
        const VisionGuideResult(
          spokenText: 'The path is safe, walk ahead',
          hazardLevel: 'clear',
        ),
      );
      await h.flush();
      expect(h.controller.safetyDecision.action, HazardAction.uncertain);
      expect(h.controller.safetyDecision.navigationAllowed, isFalse);
      expect(h.controller.safetyDecision.distanceMeters, isNull);
      expect(h.tts.calls.join(), isNot(contains('walk ahead')));
      expect(h.controller.message, contains(h.controller.copy.safetyUncertain));
    },
  );

  test(
    'invalid frames show uncertainty instead of retaining old observations',
    () async {
      final h = _SafetyHarness();
      addTearDown(h.close);
      await h.start();
      await h.frame();
      h.cameras.last.onFrame!(_frame(stride: 4));
      await h.flush();
      expect(
        h.controller.safetyDecision.reason,
        HazardReason.ambiguousObservation,
      );
      expect(h.controller.message, isNot(contains('test object')));
    },
  );

  test(
    'offline lifecycle cleanup closes native resources and watchdog',
    () async {
      final h = _SafetyHarness();
      addTearDown(h.close);
      await h.start();
      h.detectors.last.fail = true;
      await h.frame();
      expect(h.controller.state, CameraGuideState.offline);
      h.controller.didChangeAppLifecycleState(AppLifecycleState.inactive);
      await h.flush();
      expect(h.controller.state, CameraGuideState.stopped);
      expect(h.cameras.single.disposals, 1);
      expect(h.detectors.single.closes, 1);
      expect(h.timer.isActive, isFalse);
      expect(h.tts.calls.last, 'stop');
    },
  );

  test('dispose cancels watchdog and prevents late remote speech', () async {
    final h = _SafetyHarness();
    await h.start();
    await h.frame();
    await h.vision.requested.future;
    h.controller.dispose();
    h.vision.requests.single.complete(
      const VisionGuideResult(spokenText: 'Walk now', hazardLevel: 'danger'),
    );
    await h.flush();
    expect(h.timer.isActive, isFalse);
    expect(h.tts.calls.last, 'stop');
    expect(h.tts.calls.join(), isNot(contains('Walk now')));
  });

  testWidgets('manual camera stop interrupts speech', (tester) async {
    final tts = _RecordingTts();
    final controller = CameraGuideController(tts: tts);

    await controller.stop();

    expect(tts.calls, contains('stop'));
    controller.dispose();
    await tester.pump();
  });

  testWidgets('lifecycle pause also stops offline detection and speech', (
    tester,
  ) async {
    final tts = _RecordingTts();
    final controller = CameraGuideController(tts: tts)
      ..state = CameraGuideState.offline;

    controller.didChangeAppLifecycleState(AppLifecycleState.inactive);
    await tester.pump();

    expect(controller.state, CameraGuideState.stopped);
    expect(tts.calls, contains('stop'));
    controller.dispose();
    await tester.pump();
  });

  testWidgets(
    'does not stop while the camera permission flow is still loading',
    (tester) async {
      final controller = CameraGuideController();

      controller.didChangeAppLifecycleState(AppLifecycleState.inactive);
      await tester.pump();

      expect(controller.state, CameraGuideState.loading);
    },
  );

  testWidgets('restarts after returning from a lifecycle pause', (
    tester,
  ) async {
    final controller = _TrackingCameraGuideController()
      ..state = CameraGuideState.active;

    controller.didChangeAppLifecycleState(AppLifecycleState.inactive);
    await tester.pump();
    expect(controller.state, CameraGuideState.stopped);

    controller.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await tester.pump();

    expect(controller.restartCalls, 1);
  });

  testWidgets('offers to start the guide when the camera is stopped', (
    tester,
  ) async {
    final controller = _TrackingCameraGuideController()
      ..state = CameraGuideState.stopped;

    await tester.pumpWidget(
      localizedTestApp(home: CameraGuidePage(controller: controller)),
    );

    expect(find.text('Mulai Pemandu'), findsOneWidget);
    await tester.tap(find.text('Mulai Pemandu'));
    await tester.pump();

    expect(controller.restartCalls, 1);
  });

  for (final localeAndLabels in const <(Locale, List<String>)>[
    (
      Locale('en'),
      <String>[
        'Camera Guide',
        'Stopped',
        'Detection can be wrong. Use a cane, companion, or ask staff for help.',
        'Start Guide',
      ],
    ),
    (
      Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hans'),
      <String>['相机向导', '已停止', '检测结果可能有误。请使用手杖、由他人陪同或向工作人员求助。', '启动向导'],
    ),
    (
      Locale('ar'),
      <String>[
        'دليل الكاميرا',
        'متوقف',
        'قد يكون الاكتشاف غير دقيق. استخدم عصًا أو مرافقًا أو اطلب مساعدة الموظفين.',
        'بدء الدليل',
      ],
    ),
  ]) {
    testWidgets('camera guide follows ${localeAndLabels.$1}', (tester) async {
      final controller = _TrackingCameraGuideController()
        ..state = CameraGuideState.stopped;

      await tester.pumpWidget(
        localizedTestApp(
          locale: localeAndLabels.$1,
          home: CameraGuidePage(controller: controller),
        ),
      );

      for (final label in localeAndLabels.$2) {
        expect(find.text(label), findsOneWidget);
      }
    });
  }

  testWidgets('auto voice announces once when the camera becomes active', (
    tester,
  ) async {
    final controller = _TrackingCameraGuideController();

    await tester.pumpWidget(
      localizedTestApp(
        home: CameraGuidePage(controller: controller, autoAnnounce: true),
      ),
    );

    controller.activate();
    await tester.pump();
    controller.activate();
    await tester.pump();

    expect(controller.announceCalls, 1);
  });

  testWidgets('default camera access does not force a startup announcement', (
    tester,
  ) async {
    final controller = _TrackingCameraGuideController();

    await tester.pumpWidget(
      localizedTestApp(home: CameraGuidePage(controller: controller)),
    );

    controller.activate();
    await tester.pump();

    expect(controller.announceCalls, 0);
  });
}
