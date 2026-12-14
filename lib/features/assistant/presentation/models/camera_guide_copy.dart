import 'package:flutter/widgets.dart';

import '../../../../l10n/app_localizations.dart';
import '../../../../l10n/app_localizations_id.dart';

class CameraGuideCopy {
  const CameraGuideCopy({
    required this.languageTag,
    required this.loading,
    required this.active,
    required this.unavailable,
    required this.offline,
    required this.stopped,
    required this.noClearObject,
    required this.objectCount,
    required this.labelsDetected,
  });

  factory CameraGuideCopy.fromL10n(AppLocalizations l10n, Locale locale) {
    final languageTag = switch (locale.languageCode) {
      'id' => 'id-ID',
      'zh' => 'zh-CN',
      'ar' => 'ar-SA',
      _ => 'en-US',
    };
    final separator = switch (locale.languageCode) {
      'id' => ' dan ',
      'zh' => '、',
      'ar' => ' و',
      _ => ' and ',
    };

    return CameraGuideCopy(
      languageTag: languageTag,
      loading: l10n.cameraGuideLoadingMessage,
      active: l10n.cameraGuideActiveMessage,
      unavailable: l10n.cameraGuideUnavailableMessage,
      offline: l10n.cameraGuideOfflineMessage,
      stopped: l10n.cameraGuideStoppedMessage,
      noClearObject: l10n.cameraGuideNoClearObject,
      objectCount: l10n.cameraGuideObjectCount,
      labelsDetected: (labels) =>
          l10n.cameraGuideLabelsDetected(labels.join(separator)),
    );
  }

  factory CameraGuideCopy.indonesian() =>
      CameraGuideCopy.fromL10n(AppLocalizationsId(), const Locale('id'));

  final String languageTag;
  final String loading;
  final String active;
  final String unavailable;
  final String offline;
  final String stopped;
  final String noClearObject;
  final String Function(int count) objectCount;
  final String Function(List<String> labels) labelsDetected;

  String get safetyStop => switch (languageTag.split('-').first) {
    'id' => 'Berhenti. Ada laporan potensi bahaya. Minta bantuan.',
    'zh' => '请停下。收到潜在危险提示。请寻求帮助。',
    'ar' => 'توقف. يوجد بلاغ عن خطر محتمل. اطلب المساعدة.',
    _ => 'Stop. A potential hazard was reported. Ask for help.',
  };

  String get safetyUncertain => switch (languageTag.split('-').first) {
    'id' =>
      'Situasi belum dapat dipastikan. Jangan lanjut berjalan; minta bantuan.',
    'zh' => '无法确认周围情况。请勿继续行走，请寻求帮助。',
    'ar' => 'لا يمكن التأكد من الوضع. لا تواصل السير؛ اطلب المساعدة.',
    _ => 'The situation is uncertain. Do not proceed; ask for help.',
  };
}
