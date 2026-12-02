String durationClock(int seconds) {
  final value = seconds < 0 ? 0 : seconds;
  return '${(value ~/ 3600).toString().padLeft(2, '0')}:${(value % 3600 ~/ 60).toString().padLeft(2, '0')}:${(value % 60).toString().padLeft(2, '0')}';
}
