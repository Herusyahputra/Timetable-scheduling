import 'package:flutter_test/flutter_test.dart';
import 'package:timetable/features/assistant/presentation/models/room_exit_demo.dart';

void main() {
  test('manual buttons use concise spoken directions', () {
    expect(RoomExitDemoStep.straight.announcement, 'Maju ke depan');
    expect(RoomExitDemoStep.left.announcement, 'Belok ke kiri');
    expect(RoomExitDemoStep.right.announcement, 'Belok ke kanan');
    expect(RoomExitDemoStep.arrived.announcement, 'Sampai di pintu keluar');
  });
  test('demo build is disabled by default', () {
    expect(roomExitDemoEnabled, isFalse);
  });
}
