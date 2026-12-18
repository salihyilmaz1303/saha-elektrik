import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:sensors_plus/sensors_plus.dart';

/// Eğim düzeltmeli pusula (ivmeölçer + manyetometre). Coğrafi kuzeye göre
/// derece verir; manyetik sapma Türkiye için yaklaşık sabit alınır.
class Compass {
  Compass._();
  static final Compass instance = Compass._();

  /// Türkiye'de manyetik sapma 2026'da yaklaşık +5..+7° (doğu).
  static const declination = 6.0;

  final ValueNotifier<double?> heading = ValueNotifier(null);
  StreamSubscription<AccelerometerEvent>? _aSub;
  StreamSubscription<MagnetometerEvent>? _mSub;
  List<double>? _a, _m;
  double _sx = 0, _sy = 0;
  int _users = 0;

  void start() {
    if (_users++ > 0) return;
    const period = Duration(milliseconds: 40);
    try {
      _aSub = accelerometerEventStream(samplingPeriod: period).listen((e) {
        _a = [e.x, e.y, e.z];
      }, onError: (_) {});
      _mSub = magnetometerEventStream(samplingPeriod: period).listen((e) {
        _m = [e.x, e.y, e.z];
        _update();
      }, onError: (_) {});
    } catch (e) {
      debugPrint('Pusula yok: $e');
    }
  }

  void stop() {
    if (_users == 0 || --_users > 0) return;
    _aSub?.cancel();
    _mSub?.cancel();
    _aSub = _mSub = null;
    heading.value = null;
    _sx = _sy = 0;
  }

  void _update() {
    final a = _a, m = _m;
    if (a == null || m == null) return;
    final az = azimuth(a, m);
    if (az == null) return;
    // Açısal yumuşatma (sin/cos alçak geçiren).
    final r = (az + declination) * math.pi / 180;
    const k = 0.15;
    if (_sx == 0 && _sy == 0) {
      _sx = math.cos(r);
      _sy = math.sin(r);
    } else {
      _sx += k * (math.cos(r) - _sx);
      _sy += k * (math.sin(r) - _sy);
    }
    heading.value = (math.atan2(_sy, _sx) * 180 / math.pi + 360) % 360;
  }

  /// Android SensorManager.getRotationMatrix + getOrientation ile aynı:
  /// telefonun üst kenarının manyetik kuzeye göre açısı (derece).
  static double? azimuth(List<double> a, List<double> e) {
    var hx = e[1] * a[2] - e[2] * a[1];
    var hy = e[2] * a[0] - e[0] * a[2];
    var hz = e[0] * a[1] - e[1] * a[0];
    final normH = math.sqrt(hx * hx + hy * hy + hz * hz);
    if (normH < 0.1) return null;
    hx /= normH;
    hy /= normH;
    hz /= normH;
    final normA = math.sqrt(a[0] * a[0] + a[1] * a[1] + a[2] * a[2]);
    if (normA < 0.1) return null;
    final ax = a[0] / normA, az = a[2] / normA;
    final my = az * hx - ax * hz;
    return (math.atan2(hy, my) * 180 / math.pi + 360) % 360;
  }
}
