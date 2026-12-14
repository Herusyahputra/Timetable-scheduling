import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timetable/features/assistant/presentation/controllers/camera_guide_controller.dart';
import 'package:timetable/features/assistant/presentation/pages/camera_guide_page.dart';
import 'package:timetable/features/assistant/presentation/widgets/camera_preview_frame.dart';

import 'helpers/localized_test_app.dart';

Widget _subject({
  required Size bounds,
  required Size previewSize,
  bool isLandscape = false,
}) => MaterialApp(
  home: Scaffold(
    body: Center(
      child: SizedBox(
        width: bounds.width,
        height: bounds.height,
        child: CameraPreviewFrame(
          previewSize: previewSize,
          isLandscape: isLandscape,
          child: const ColoredBox(color: Colors.green),
        ),
      ),
    ),
  ),
);

class _StubCameraGuideController extends CameraGuideController {
  @override
  Future<void> start() async {}
}

void main() {
  test('camera guide requests high (720p 16:9) resolution preset', () {
    expect(
      CameraGuideController.cameraResolutionPreset,
      ResolutionPreset.high,
    );
  });

  testWidgets('portrait frame enforces exact 9:16 ratio without stretching 16:9 stream', (
    tester,
  ) async {
    await tester.pumpWidget(
      _subject(
        bounds: const Size(380, 560),
        previewSize: const Size(1280, 720),
      ),
    );

    final frameSize = tester.getSize(find.byKey(CameraPreviewFrame.frameKey));
    expect(frameSize.width / frameSize.height, closeTo(9 / 16, 0.001));
    expect(frameSize.height, closeTo(560, 0.01));
    expect(frameSize.width, closeTo(315, 0.01));

    final fitted = tester.widget<FittedBox>(
      find.byKey(CameraPreviewFrame.fittedPreviewKey),
    );
    expect(fitted.fit, BoxFit.cover);
    expect(fitted.clipBehavior, Clip.hardEdge);

    final nativeBox = tester.widget<SizedBox>(
      find.byKey(CameraPreviewFrame.nativePreviewKey),
    );
    expect(nativeBox.width, 720);
    expect(nativeBox.height, 1280);
  });

  testWidgets('4:3 sensor fallback keeps native 3:4 preview geometry inside 9:16 cover frame', (
    tester,
  ) async {
    await tester.pumpWidget(
      _subject(
        bounds: const Size(380, 560),
        previewSize: const Size(960, 720),
      ),
    );

    final frameSize = tester.getSize(find.byKey(CameraPreviewFrame.frameKey));
    expect(frameSize.width / frameSize.height, closeTo(9 / 16, 0.001));

    final nativeBox = tester.widget<SizedBox>(
      find.byKey(CameraPreviewFrame.nativePreviewKey),
    );
    expect(nativeBox.width, 720);
    expect(nativeBox.height, 960);
    expect(nativeBox.width! / nativeBox.height!, closeTo(3 / 4, 0.001));
  });

  testWidgets('landscape preview preserves landscape sensor geometry inside cover frame', (
    tester,
  ) async {
    await tester.pumpWidget(
      _subject(
        bounds: const Size(380, 560),
        previewSize: const Size(1280, 720),
        isLandscape: true,
      ),
    );

    final nativeBox = tester.widget<SizedBox>(
      find.byKey(CameraPreviewFrame.nativePreviewKey),
    );
    expect(nativeBox.width, 1280);
    expect(nativeBox.height, 720);
  });

  testWidgets('CameraGuidePage keeps header, 9:16 frame, and status panel non-overlapping', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final controller = _StubCameraGuideController()
      ..state = CameraGuideState.stopped;
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      localizedTestApp(home: CameraGuidePage(controller: controller)),
    );

    final headerRect = tester.getRect(find.text('Pemandu Kamera'));
    final frameRect = tester.getRect(find.byKey(CameraPreviewFrame.frameKey));
    final buttonRect = tester.getRect(find.text('Mulai Pemandu'));

    expect(frameRect.width / frameRect.height, closeTo(9 / 16, 0.001));
    expect(headerRect.bottom, lessThanOrEqualTo(frameRect.top));
    expect(frameRect.bottom, lessThanOrEqualTo(buttonRect.top));
  });
}
