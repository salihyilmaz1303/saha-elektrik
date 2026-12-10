import 'dart:math' as math;

/// AutoCAD renk dizini (ACI 1..255) → ARGB. Koyu arka plan (uydu/koyu tema)
/// için 7 beyaz kabul edilir.
int aciColor(int i) => i >= 0 && i < 256 ? _table[i] : 0xFFFFFFFF;

final List<int> _table = List<int>.generate(256, _calc, growable: false);

int _rgb(double r, double g, double b) =>
    0xFF000000 |
    ((r * 255).round().clamp(0, 255) << 16) |
    ((g * 255).round().clamp(0, 255) << 8) |
    (b * 255).round().clamp(0, 255);

int _calc(int i) {
  switch (i) {
    case 0 || 7:
      return 0xFFFFFFFF;
    case 1:
      return 0xFFFF0000;
    case 2:
      return 0xFFFFFF00;
    case 3:
      return 0xFF00FF00;
    case 4:
      return 0xFF00FFFF;
    case 5:
      return 0xFF0000FF;
    case 6:
      return 0xFFFF00FF;
    case 8:
      return 0xFF808080;
    case 9:
      return 0xFFC0C0C0;
  }
  if (i >= 250) {
    const g = [0.20, 0.31, 0.41, 0.51, 0.75, 1.0];
    final v = g[i - 250];
    return _rgb(v, v, v);
  }
  // 10..249: 24 ton × 5 parlaklık × (tam / yarı doygun).
  final hue = ((i ~/ 10) - 1) * 15.0;
  final k = i % 10;
  const vals = [1.0, 0.65, 0.5, 0.3, 0.15];
  final v = vals[k ~/ 2];
  final s = k.isOdd ? 0.5 : 1.0;
  final c = v * s;
  final h = hue / 60;
  final x = c * (1 - ((h % 2) - 1).abs());
  final m = v - c;
  final (r, g, b) = switch (h.floor()) {
    0 => (c, x, 0.0),
    1 => (x, c, 0.0),
    2 => (0.0, c, x),
    3 => (0.0, x, c),
    4 => (x, 0.0, c),
    _ => (c, 0.0, x),
  };
  return _rgb(math.min(1, r + m), math.min(1, g + m), math.min(1, b + m));
}
