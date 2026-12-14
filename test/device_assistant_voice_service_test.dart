import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart';
import 'package:speech_to_text_platform_interface/speech_to_text_platform_interface.dart';
import 'package:timetable/features/assistant/data/services/device_assistant_voice_service.dart';
import 'package:timetable/features/assistant/domain/services/assistant_voice_service.dart';

class _FakeSpeechToTextPlatform extends SpeechToTextPlatform {
  @override
  Future<bool> initialize({
    debugLogging = false,
    List<SpeechConfigOption>? options,
  }) async => true;

  @override
  Future<bool> listen({
    String? localeId,
    partialResults = true,
    onDevice = false,
    int listenMode = 0,
    sampleRate = 0,
    SpeechListenOptions? options,
  }) async => true;

  void emitResult(String words, ResultType resultType) {
    onTextRecognition!(
      '{"alternates":[{"recognizedWords":"$words","confidence":0.9}],'
      '"resultType":${resultType.value}}',
    );
  }

  void emitStatus(String status) => onStatus!(status);
}

class _FakeRecognizer implements AssistantSpeechRecognizerClient {
  AssistantVoiceResultCallback? onResult;
  AssistantVoiceErrorCallback? onError;
  VoidCallback? onDone;
  bool initialized = false;
  String? localeId;
  int stopCalls = 0;
  int cancelCalls = 0;

  @override
  Future<bool> initialize({
    required AssistantVoiceErrorCallback handleError,
    required VoidCallback handleDone,
  }) async {
    initialized = true;
    onError = handleError;
    onDone = handleDone;
    return true;
  }

  @override
  Future<void> listen({
    required String localeId,
    required AssistantVoiceResultCallback handleResult,
  }) async {
    this.localeId = localeId;
    onResult = handleResult;
  }

  @override
  Future<void> stop() async => stopCalls += 1;

  @override
  Future<void> cancel() async => cancelCalls += 1;
}

class _FakeSynthesizer implements AssistantSpeechSynthesizerClient {
  String? language;
  String? text;
  int stopCalls = 0;

  @override
  Future<void> setLanguage(String localeId) async => language = localeId;

  @override
  Future<void> speak(String value) async => text = value;

  @override
  Future<void> stop() async => stopCalls += 1;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('recognizer completes only after the done status', () async {
    SpeechToTextPlatform.instance = _FakeSpeechToTextPlatform();
    final speech = SpeechToText.withMethodChannel();
    final recognizer = SpeechToTextRecognizerClient(speech: speech);
    var doneCalls = 0;

    expect(
      await recognizer.initialize(
        handleError: (_) {},
        handleDone: () => doneCalls += 1,
      ),
      isTrue,
    );

    speech.statusListener!(SpeechToText.notListeningStatus);
    expect(doneCalls, 0);

    speech.statusListener!(SpeechToText.doneStatus);
    expect(doneCalls, 1);
  });

  test('recognizer waits for fallback final result after partial speech', () async {
    final platform = _FakeSpeechToTextPlatform();
    SpeechToTextPlatform.instance = platform;
    final recognizer = SpeechToTextRecognizerClient(
      speech: SpeechToText.withMethodChannel(),
    );
    final results = <AssistantVoiceResult>[];
    var doneCalls = 0;

    await recognizer.initialize(
      handleError: (_) {},
      handleDone: () => doneCalls += 1,
    );
    await recognizer.listen(localeId: 'id-ID', handleResult: results.add);

    platform.emitStatus(SpeechToText.listeningStatus);
    platform.emitResult('Aku mau ke Manggarai', ResultType.partial);
    platform.emitStatus('doneNoResult');

    expect(results.single.isFinal, isFalse);
    expect(doneCalls, 0);

    platform.emitResult('Aku mau ke Manggarai', ResultType.finalResult);

    expect(results.last.isFinal, isTrue);
    expect(doneCalls, 1);
  });

  test(
    'device voice service forwards recognition and TTS operations',
    () async {
      final recognizer = _FakeRecognizer();
      final synthesizer = _FakeSynthesizer();
      final service = DeviceAssistantVoiceService(
        recognizer: recognizer,
        synthesizer: synthesizer,
      );
      final results = <AssistantVoiceResult>[];
      Object? error;
      var doneCalls = 0;

      expect(
        await service.initialize(
          onError: (value) => error = value,
          onDone: () => doneCalls += 1,
        ),
        isTrue,
      );
      await service.listen(localeId: 'id-ID', onResult: results.add);
      recognizer.onResult!(const AssistantVoiceResult('Halo Asisten', true));
      recognizer.onError!(StateError('microphone'));
      recognizer.onDone!();
      await service.speak(
        'Halo, kamu mau melakukan perjalanan ke mana?',
        'id-ID',
      );
      await service.stopListening();
      await service.cancelListening();
      await service.stopSpeaking();

      expect(results.single.text, 'Halo Asisten');
      expect(error, isA<StateError>());
      expect(doneCalls, 1);
      expect(recognizer.localeId, 'id-ID');
      expect(recognizer.stopCalls, 1);
      expect(recognizer.cancelCalls, 1);
      expect(synthesizer.language, 'id-ID');
      expect(synthesizer.text, 'Halo, kamu mau melakukan perjalanan ke mana?');
      expect(synthesizer.stopCalls, 1);
    },
  );
}
