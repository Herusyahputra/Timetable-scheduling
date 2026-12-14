const roomExitDemoEnabled = bool.fromEnvironment('ROOM_EXIT_DEMO');

enum RoomExitDemoStep {
  straight('Lurus', 'Maju ke depan'),
  left('Kiri', 'Belok ke kiri'),
  right('Kanan', 'Belok ke kanan'),
  arrived('Sampai', 'Sampai di pintu keluar');

  const RoomExitDemoStep(this.label, this.instruction);
  final String label;
  final String instruction;

  String get announcement => instruction;
}
