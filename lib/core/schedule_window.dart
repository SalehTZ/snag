/// Whether [time] falls inside the daily download window [startMinutes,
/// stopMinutes), given as minutes after midnight. A window may cross
/// midnight; equal start and stop means always open.
bool isWithinWindow(DateTime time, int startMinutes, int stopMinutes) {
  final start = startMinutes.clamp(0, 1439);
  final stop = stopMinutes.clamp(0, 1439);
  if (start == stop) return true;
  final minute = time.hour * 60 + time.minute;
  if (start < stop) return minute >= start && minute < stop;
  return minute >= start || minute < stop;
}
