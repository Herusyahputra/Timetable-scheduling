import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Displays a live camera preview inside a fixed aspect-ratio frame without
/// stretching or squishing the underlying camera texture.
class CameraPreviewFrame extends StatelessWidget {
  const CameraPreviewFrame({
    required this.previewSize,
    required this.isLandscape,
    required this.child,
    this.targetAspectRatio = portrait16x9,
    super.key,
  });

  /// Vertical 16:9 (9:16) aspect ratio for portrait camera guidance.
  static const double portrait16x9 = 9 / 16;

  static const frameKey = Key('camera-preview-frame');
  static const fittedPreviewKey = Key('camera-preview-fitted');
  static const nativePreviewKey = Key('camera-preview-native');

  final Size previewSize;
  final bool isLandscape;
  final double targetAspectRatio;
  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final safeTargetRatio = targetAspectRatio > 0
          ? targetAspectRatio
          : portrait16x9;
      var frameWidth = constraints.maxWidth;
      var frameHeight = frameWidth / safeTargetRatio;
      if (frameHeight > constraints.maxHeight) {
        frameHeight = constraints.maxHeight;
        frameWidth = frameHeight * safeTargetRatio;
      }

      final longSide = math.max(previewSize.width, previewSize.height);
      final shortSide = math.min(previewSize.width, previewSize.height);
      final naturalWidth = isLandscape ? longSide : shortSide;
      final naturalHeight = isLandscape ? shortSide : longSide;

      return Center(
        child: SizedBox(
          key: frameKey,
          width: frameWidth,
          height: frameHeight,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(20),
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (naturalWidth > 0 && naturalHeight > 0)
                  FittedBox(
                    key: fittedPreviewKey,
                    fit: BoxFit.cover,
                    clipBehavior: Clip.hardEdge,
                    child: SizedBox(
                      key: nativePreviewKey,
                      width: naturalWidth,
                      height: naturalHeight,
                      child: child,
                    ),
                  )
                else
                  const ColoredBox(color: Colors.black),
                IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.25),
                        width: 1.5,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}
