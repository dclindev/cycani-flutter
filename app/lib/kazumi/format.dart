String durationToString(Duration duration) {
  String pad(int n) => n.toString().padLeft(2, '0');
  // 不要对小时取模：24 小时以上的视频（直播回放等）会被显示成 00:xx:xx。
  final hours = pad(duration.inHours);
  final minutes = pad(duration.inMinutes % 60);
  final seconds = pad(duration.inSeconds % 60);
  if (hours == '00') {
    return '$minutes:$seconds';
  }
  return '$hours:$minutes:$seconds';
}
