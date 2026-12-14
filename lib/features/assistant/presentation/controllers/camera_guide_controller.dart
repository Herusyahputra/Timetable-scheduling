import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:camera/camera.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:google_mlkit_object_detection/google_mlkit_object_detection.dart';

import '../../data/datasources/vision_guide_remote_data_source.dart';
import '../../domain/services/hazard_decision_engine.dart';
import '../models/camera_guide_copy.dart';
import '../models/room_exit_demo.dart';
import '../utils/nv21_jpeg_encoder.dart';

enum CameraGuideState {
  loading,
  active,
  permissionDenied,
  offline,
  error,
  stopped,
}

class CameraGuideController extends ChangeNotifier with WidgetsBindingObserver {
  CameraGuideController({
    CameraController? camera,
    FlutterTts? tts,
    VisionGuideRemoteDataSource? vision,
    CameraGuideCopy? copy,
    Future<CameraController> Function()? cameraFactory,
    ObjectDetector Function()? detectorFactory,
    Duration Function()? monotonicNow,
    Timer Function(Duration interval, void Function() tick)? scheduleWatchdog,
    this.demoEnabled = roomExitDemoEnabled,
  }) : _camera = camera,
       _tts = tts ?? FlutterTts(),
       _vision = vision ?? VisionGuideRemoteDataSource(),
       _copy = copy ?? CameraGuideCopy.indonesian(),
       _cameraFactory = cameraFactory ?? _createCamera,
       _detectorFactory = detectorFactory ?? _createDetector,
       _now = monotonicNow ?? _monotonicClock(),
       _scheduleWatchdog = scheduleWatchdog ?? _periodicTimer;

  static const _engine = HazardDecisionEngine();
  final bool demoEnabled;
  static const _speechStopTimeout = Duration(milliseconds: 500);
  final Future<CameraController> Function() _cameraFactory;
  final ObjectDetector Function() _detectorFactory;
  final Duration Function() _now;
  final Timer Function(Duration, void Function()) _scheduleWatchdog;
  CameraController? _camera;
  final FlutterTts _tts;
  final VisionGuideRemoteDataSource _vision;
  ObjectDetector? _detector;
  Timer? _watchdog;
  Duration? _lastVisionRequest;
  Duration? _lastSpeechAt;
  Duration? _speechEvidenceAt;
  String? _speechText;
  HazardObservation? _localObservation;
  HazardObservation? _remoteObservation;
  HazardObservation? _lastDanger;
  String? _localDescription;
  bool _detectionFailed = false;
  bool _visionBusy = false;
  bool _busy = false;
  bool _starting = false;
  bool _stopped = false;
  int _sessionId = 0;
  int _speechGeneration = 0;
  bool _observingLifecycle = false;
  bool _pausedByLifecycle = false;
  bool _disposed = false;
  Future<void>? _lifecyclePause;
  Future<void>? _cleanup;

  CameraGuideState state = CameraGuideState.loading;
  CameraGuideCopy _copy;
  String message = '';
  HazardDecision _safetyDecision = _engine.evaluate(
    now: Duration.zero,
    observations: const [],
  );
  HazardDecision get safetyDecision => _safetyDecision;
  CameraController? get camera => _camera;
  CameraGuideCopy get copy => _copy;

  static Duration Function() _monotonicClock() {
    final clock = Stopwatch()..start();
    return () => clock.elapsed;
  }

  static Timer _periodicTimer(Duration interval, void Function() tick) =>
      Timer.periodic(interval, (_) => tick());

  static ObjectDetector _createDetector() => ObjectDetector(
    options: ObjectDetectorOptions(
      mode: DetectionMode.stream,
      classifyObjects: true,
      multipleObjects: true,
    ),
  );

  static const cameraResolutionPreset = ResolutionPreset.high;

  static Future<CameraController> _createCamera() async {
    final cameras = await availableCameras();
    if (cameras.isEmpty) throw CameraException('NoCamera', '');
    return CameraController(
      cameras.firstWhere(
        (camera) => camera.lensDirection == CameraLensDirection.back,
        orElse: () => cameras.first,
      ),
      cameraResolutionPreset,
      enableAudio: false,
      imageFormatGroup: Platform.isAndroid
          ? ImageFormatGroup.nv21
          : ImageFormatGroup.bgra8888,
    );
  }

  void configure(CameraGuideCopy value) {
    _copy = value;
    _localDescription = null;
    if (state == CameraGuideState.active || state == CameraGuideState.offline) {
      _refreshSafety(speak: false);
    } else {
      message = switch (state) {
        CameraGuideState.stopped => copy.stopped,
        CameraGuideState.permissionDenied ||
        CameraGuideState.error => '${copy.safetyUncertain} ${copy.unavailable}',
        _ => '${copy.safetyUncertain} ${copy.loading}',
      };
      _notifyIfMounted();
    }
  }

  bool _isCurrent(int sessionId) =>
      !_disposed && !_stopped && sessionId == _sessionId;

  Future<void> start() async {
    if (_disposed || _starting || (_camera?.value.isStreamingImages ?? false)) {
      return;
    }
    final sessionId = ++_sessionId;
    _starting = true;
    _stopped = false;
    _busy = false;
    _visionBusy = false;
    _lastVisionRequest = null;
    _resetObservations();
    state = CameraGuideState.loading;
    message = '${copy.safetyUncertain} ${copy.loading}';
    _notifyIfMounted();
    if (!_observingLifecycle) {
      WidgetsBinding.instance.addObserver(this);
      _observingLifecycle = true;
    }
    await _cleanup;
    if (!_isCurrent(sessionId)) return;
    try {
      final camera = _camera ?? await _cameraFactory();
      if (!_isCurrent(sessionId)) {
        await _ignoreFailure(camera.dispose);
        return;
      }
      _camera = camera;
      if (!camera.value.isInitialized) await camera.initialize();
      if (!_isCurrent(sessionId)) return;
      final detector = _detectorFactory();
      _detector = detector;
      await camera.startImageStream(
        (image) =>
            _processImage(image, sessionId: sessionId, detector: detector),
      );
      if (!_isCurrent(sessionId)) {
        if (camera.value.isStreamingImages) {
          await _ignoreFailure(camera.stopImageStream);
        }
        return;
      }
      state = CameraGuideState.active;
      _watchdog?.cancel();
      _watchdog = _scheduleWatchdog(const Duration(milliseconds: 100), () {
        if (_isCurrent(sessionId)) _refreshSafety();
      });
      _refreshSafety(speak: false);
    } catch (error) {
      if (!_isCurrent(sessionId)) return;
      await _stopCamera(removeLifecycleObserver: false);
      if (_disposed || _sessionId != sessionId + 1) return;
      state =
          error is CameraException &&
              (error.code == 'CameraAccessDenied' ||
                  error.code == 'CameraAccessRestricted')
          ? CameraGuideState.permissionDenied
          : CameraGuideState.error;
      message = '${copy.safetyUncertain} ${copy.unavailable}';
      _notifyIfMounted();
    } finally {
      if (sessionId == _sessionId) _starting = false;
    }
  }

  Future<void> restart() async {
    final stopping = stop();
    final sessionId = _sessionId;
    await stopping;
    if (!_disposed && sessionId == _sessionId) await start();
  }

  Future<void> _processImage(
    CameraImage image, {
    required int sessionId,
    required ObjectDetector detector,
  }) async {
    if (_busy || !_isCurrent(sessionId)) return;
    final capturedAt = _now();
    _busy = true;
    try {
      final input = _inputImageFromCameraImage(image);
      if (input == null) {
        _localDescription = null;
        _localObservation = HazardObservation(
          capturedAt: capturedAt,
          signal: HazardSignal.ambiguous,
        );
        _refreshSafety();
        return;
      }
      _sendRemoteVisionIfDue(
        image,
        sessionId: sessionId,
        capturedAt: capturedAt,
      );
      final objects = await detector.processImage(input);
      if (!_isCurrent(sessionId)) return;
      _detectionFailed = false;
      state = CameraGuideState.active;
      final labels = objects.expand((object) => object.labels).toList();
      final validScores = labels.every(
        (label) =>
            label.confidence.isFinite &&
            label.confidence >= 0 &&
            label.confidence <= 1,
      );
      _localObservation = HazardObservation(
        capturedAt: capturedAt,
        signal: objects.isEmpty || !validScores
            ? HazardSignal.ambiguous
            : HazardSignal.observation,
      );
      final names = labels
          .map((label) => label.text)
          .where((label) => label.isNotEmpty)
          .take(2)
          .toList(growable: false);
      _localDescription = objects.isEmpty || !validScores
          ? null
          : names.isEmpty
          ? copy.objectCount(objects.length)
          : copy.labelsDetected(names);
      _refreshSafety();
    } catch (_) {
      if (!_isCurrent(sessionId)) return;
      _detectionFailed = true;
      _localDescription = null;
      _localObservation = HazardObservation(
        capturedAt: capturedAt,
        signal: HazardSignal.ambiguous,
      );
      state = CameraGuideState.offline;
      _refreshSafety();
    } finally {
      if (sessionId == _sessionId) _busy = false;
    }
  }

  bool _isFresh(Duration capturedAt) {
    final now = _now();
    return !capturedAt.isNegative &&
        capturedAt <= now &&
        now - capturedAt < HazardDecisionEngine.maximumAge;
  }

  void _sendRemoteVisionIfDue(
    CameraImage image, {
    required int sessionId,
    required Duration capturedAt,
  }) {
    if (_visionBusy || image.format.group != ImageFormatGroup.nv21) return;
    if (_lastVisionRequest != null &&
        capturedAt - _lastVisionRequest! < const Duration(seconds: 8)) {
      return;
    }
    _lastVisionRequest = capturedAt;
    _visionBusy = true;
    unawaited(
      _requestRemoteVision(
        Uint8List.fromList(image.planes.first.bytes),
        width: image.width,
        height: image.height,
        rotationDegrees: _rotationDegrees(),
        sessionId: sessionId,
        capturedAt: capturedAt,
      ),
    );
  }

  Future<void> _requestRemoteVision(
    Uint8List nv21Bytes, {
    required int width,
    required int height,
    required int rotationDegrees,
    required int sessionId,
    required Duration capturedAt,
  }) async {
    try {
      final jpegBytes = await Isolate.run(
        () => encodeNv21ToJpeg(
          nv21Bytes,
          width: width,
          height: height,
          rotationDegrees: rotationDegrees,
        ),
      );
      if (!_isCurrent(sessionId) || !_isFresh(capturedAt)) return;
      if (jpegBytes.length > 1_048_576) return;
      final result = await _vision.analyzeJpeg(
        jpegBytes,
        languageTag: copy.languageTag,
      );
      if (!_isCurrent(sessionId) || !_isFresh(capturedAt)) return;
      final observation = HazardObservation(
        capturedAt: capturedAt,
        signal: switch (result?.hazardLevel) {
          'danger' => HazardSignal.danger,
          'clear' => HazardSignal.clear,
          _ => HazardSignal.ambiguous,
        },
      );
      _remoteObservation = observation;
      if (observation.signal == HazardSignal.danger) _lastDanger = observation;
      // Provider prose is never navigation authority, even in a fresh response.
      _refreshSafety();
    } catch (_) {
      if (!_isCurrent(sessionId) || !_isFresh(capturedAt)) return;
      _remoteObservation = HazardObservation(
        capturedAt: capturedAt,
        signal: HazardSignal.ambiguous,
      );
      _refreshSafety();
    } finally {
      if (sessionId == _sessionId) _visionBusy = false;
    }
  }

  int _rotationDegrees() {
    final camera = _camera!;
    final sensor = camera.description.sensorOrientation;
    if (!Platform.isAndroid) return sensor;
    final device = switch (camera.value.deviceOrientation) {
      DeviceOrientation.portraitUp => 0,
      DeviceOrientation.landscapeLeft => 90,
      DeviceOrientation.portraitDown => 180,
      DeviceOrientation.landscapeRight => 270,
    };
    return (sensor +
            (camera.description.lensDirection == CameraLensDirection.front
                ? device
                : -device) +
            360) %
        360;
  }

  InputImage? _inputImageFromCameraImage(CameraImage image) {
    if (_camera == null ||
        image.planes.length != 1 ||
        image.width <= 0 ||
        image.height <= 0) {
      return null;
    }
    final rotation = InputImageRotationValue.fromRawValue(_rotationDegrees());
    final format = InputImageFormatValue.fromRawValue(image.format.raw);
    final plane = image.planes.first;
    if (rotation == null ||
        (format != InputImageFormat.nv21 &&
            format != InputImageFormat.bgra8888)) {
      return null;
    }
    if (format == InputImageFormat.nv21 &&
        (image.width.isOdd ||
            image.height.isOdd ||
            plane.bytesPerRow != image.width ||
            plane.bytes.length != image.width * image.height * 3 ~/ 2)) {
      return null;
    }
    if (format == InputImageFormat.bgra8888 &&
        (plane.bytesPerRow < image.width * 4 ||
            plane.bytes.length < plane.bytesPerRow * image.height)) {
      return null;
    }
    return InputImage.fromBytes(
      bytes: plane.bytes,
      metadata: InputImageMetadata(
        size: Size(image.width.toDouble(), image.height.toDouble()),
        rotation: rotation,
        format: format!,
        bytesPerRow: plane.bytesPerRow,
      ),
    );
  }

  void _refreshSafety({bool speak = true}) {
    if (_disposed || _stopped) return;
    final previous = _safetyDecision;
    _safetyDecision = _engine.evaluate(
      now: _now(),
      observations: [?_localObservation, ?_remoteObservation, ?_lastDanger],
      // No tactile/COCO/depth navigation stack has passed the required gates.
      modelStatus: HazardModelStatus.absent,
    );
    final isStop = _safetyDecision.action == HazardAction.stop;
    final detail = _detectionFailed
        ? copy.offline
        : _localObservation != null && _isFresh(_localObservation!.capturedAt)
        ? _localDescription ?? copy.noClearObject
        : copy.noClearObject;
    final nextMessage = isStop
        ? copy.safetyStop
        : '${copy.safetyUncertain} $detail';
    final changed =
        message != nextMessage || previous.reason != _safetyDecision.reason;
    // Renew evidence for the same utterance without restarting its audio.
    final supportingTime = isStop
        ? _lastDanger?.capturedAt
        : !_detectionFailed && _localDescription != null
        ? _localObservation?.capturedAt
        : null;
    if (_speechEvidenceAt != null &&
        _speechText == nextMessage &&
        supportingTime != null &&
        _isFresh(supportingTime)) {
      _speechEvidenceAt = supportingTime;
    }
    final speechExpired =
        _speechEvidenceAt != null && !_isFresh(_speechEvidenceAt!);
    message = nextMessage;
    if (changed) _notifyIfMounted();
    final urgent = isStop && previous.action != HazardAction.stop;
    final expired =
        _safetyDecision.reason == HazardReason.staleObservation &&
        previous.reason != HazardReason.staleObservation;
    if (speak && (changed || urgent || speechExpired)) {
      _announceSafety(interrupt: urgent || expired || speechExpired);
    }
  }

  void _announceSafety({bool interrupt = false}) {
    final now = _now();
    if (!interrupt &&
        _lastSpeechAt != null &&
        now - _lastSpeechAt! < const Duration(seconds: 4)) {
      return;
    }
    _lastSpeechAt = now;
    _speechEvidenceAt = _safetyDecision.action == HazardAction.stop
        ? _lastDanger?.capturedAt
        : !_detectionFailed &&
              _localDescription != null &&
              _localObservation != null &&
              _isFresh(_localObservation!.capturedAt)
        ? _localObservation!.capturedAt
        : null;
    final generation = ++_speechGeneration;
    final sessionId = _sessionId;
    final text = message;
    _speechText = text;
    unawaited(() async {
      try {
        if (interrupt) {
          await _ignoreFailure(() => _tts.stop().timeout(_speechStopTimeout));
        }
        if (!_isCurrent(sessionId) || generation != _speechGeneration) return;
        await _tts.setLanguage(copy.languageTag);
        if (!_isCurrent(sessionId) || generation != _speechGeneration) return;
        await _tts.speak(text);
      } catch (_) {
        // The visible fail-closed decision remains available if TTS fails.
      }
    }());
  }

  Future<void> announceGuideActive(String value) async {
    if (_disposed || _stopped) return;
    _refreshSafety(speak: false);
    _announceSafety();
  }

  Future<void> announceDemoStep(RoomExitDemoStep step) async {
    if (!demoEnabled || _disposed || _stopped) return;
    _refreshSafety(speak: false);
    if (state != CameraGuideState.active ||
        _safetyDecision.action == HazardAction.stop ||
        _localObservation == null ||
        !_isFresh(_localObservation!.capturedAt)) {
      _announceSafety(interrupt: true);
      return;
    }
    final session = _sessionId;
    final generation = ++_speechGeneration;
    _speechEvidenceAt = null;
    _speechText = null;
    try {
      await _tts.stop().timeout(_speechStopTimeout);
      await _tts.setLanguage('id-ID');
      if (!_isCurrent(session) || generation != _speechGeneration) return;
      _refreshSafety(speak: false);
      if (state != CameraGuideState.active ||
          _safetyDecision.action == HazardAction.stop ||
          _localObservation == null ||
          !_isFresh(_localObservation!.capturedAt)) {
        _announceSafety(interrupt: true);
        return;
      }
      await _tts.speak(step.announcement);
    } catch (_) {
      // The visible safety status is unchanged when demo speech fails.
    }
  }

  void _resetObservations() {
    _localObservation = null;
    _remoteObservation = null;
    _lastDanger = null;
    _localDescription = null;
    _detectionFailed = false;
    _safetyDecision = _engine.evaluate(now: _now(), observations: const []);
  }

  Future<void> stop() async {
    _pausedByLifecycle = false;
    await _stopCamera(removeLifecycleObserver: true);
  }

  static Future<void> _ignoreFailure(Future<dynamic> Function() action) async {
    try {
      await action();
    } catch (_) {
      // Continue closing other resources even if one plugin fails.
    }
  }

  Future<void> _stopCamera({required bool removeLifecycleObserver}) async {
    _sessionId++;
    _speechGeneration++;
    _stopped = true;
    _starting = false;
    _busy = false;
    _visionBusy = false;
    _lastSpeechAt = null;
    _speechEvidenceAt = null;
    _speechText = null;
    _watchdog?.cancel();
    _watchdog = null;
    if (removeLifecycleObserver && _observingLifecycle) {
      WidgetsBinding.instance.removeObserver(this);
      _observingLifecycle = false;
    }
    final camera = _camera;
    final detector = _detector;
    _camera = null;
    _detector = null;
    _resetObservations();
    state = CameraGuideState.stopped;
    message = copy.stopped;
    _notifyIfMounted();
    final silence = _ignoreFailure(
      () => _tts.stop().timeout(_speechStopTimeout),
    );
    final previousCleanup = _cleanup;
    final cleanup = () async {
      await previousCleanup;
      if (camera?.value.isStreamingImages ?? false) {
        await _ignoreFailure(camera!.stopImageStream);
      }
      if (detector != null) await _ignoreFailure(detector.close);
      if (camera != null) await _ignoreFailure(camera.dispose);
    }();
    _cleanup = cleanup;
    await Future.wait([cleanup, silence]);
  }

  void _notifyIfMounted() {
    if (!_disposed) notifyListeners();
  }

  Future<void> _resumeAfterLifecyclePause(int sessionId) async {
    await _lifecyclePause;
    if (_disposed || _pausedByLifecycle || sessionId != _sessionId) return;
    await restart();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_disposed) return;
    if ((_starting ||
            this.state == CameraGuideState.active ||
            this.state == CameraGuideState.offline) &&
        (state == AppLifecycleState.paused ||
            state == AppLifecycleState.inactive ||
            state == AppLifecycleState.detached ||
            state == AppLifecycleState.hidden)) {
      _pausedByLifecycle = true;
      _lifecyclePause = _stopCamera(removeLifecycleObserver: false);
      unawaited(_lifecyclePause);
      return;
    }
    if (state == AppLifecycleState.resumed && _pausedByLifecycle) {
      _pausedByLifecycle = false;
      unawaited(_resumeAfterLifecyclePause(_sessionId));
    }
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(stop());
    _vision.close();
    super.dispose();
  }
}
