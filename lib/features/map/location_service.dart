import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';

enum GpsStatus { idle, searching, ok, serviceOff, denied, deniedForever, error }

/// Canlı GPS akışı. Yalnızca Harita sekmesi açıkken ve uygulama ön plandayken
/// çalışır (pil). Son konum bellekte kalır, sekmeye dönüşte anında görünür.
class LocationService {
  LocationService._();
  static final LocationService instance = LocationService._();

  final ValueNotifier<Position?> position = ValueNotifier(null);
  final ValueNotifier<GpsStatus> status = ValueNotifier(GpsStatus.idle);

  StreamSubscription<Position>? _sub;
  StreamSubscription<ServiceStatus>? _svcSub;
  bool _wanted = false;

  bool get running => _sub != null;

  Future<void> start() async {
    _wanted = true;
    if (_sub != null) return;
    status.value = GpsStatus.searching;
    try {
      _svcSub ??= Geolocator.getServiceStatusStream().listen((s) {
        if (s == ServiceStatus.enabled && _wanted && _sub == null) start();
        if (s == ServiceStatus.disabled) {
          status.value = GpsStatus.serviceOff;
          _stopStream();
        }
      });
      if (!await Geolocator.isLocationServiceEnabled()) {
        status.value = GpsStatus.serviceOff;
        return;
      }
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) perm = await Geolocator.requestPermission();
      if (perm == LocationPermission.denied) {
        status.value = GpsStatus.denied;
        return;
      }
      if (perm == LocationPermission.deniedForever) {
        status.value = GpsStatus.deniedForever;
        return;
      }
      if (!_wanted || _sub != null) return;
      // Hızlı ilk görüntü için bilinen son konum.
      final last = await Geolocator.getLastKnownPosition();
      if (last != null && position.value == null) position.value = last;
      _sub =
          Geolocator.getPositionStream(
            locationSettings: AndroidSettings(
              accuracy: LocationAccuracy.best,
              distanceFilter: 0,
              intervalDuration: const Duration(milliseconds: 500),
              useMSLAltitude: true,
            ),
          ).listen(
            (p) {
              position.value = p;
              status.value = GpsStatus.ok;
            },
            onError: (Object e) {
              debugPrint('GPS hatası: $e');
              status.value = GpsStatus.error;
              _stopStream();
            },
          );
    } catch (e) {
      debugPrint('GPS başlatılamadı: $e');
      status.value = GpsStatus.error;
    }
  }

  void _stopStream() {
    _sub?.cancel();
    _sub = null;
  }

  void stop() {
    _wanted = false;
    _stopStream();
    if (status.value == GpsStatus.ok || status.value == GpsStatus.searching) status.value = GpsStatus.idle;
  }

  Future<void> openSettings() async {
    if (status.value == GpsStatus.serviceOff) {
      await Geolocator.openLocationSettings();
    } else {
      await Geolocator.openAppSettings();
    }
  }

  /// Hassas ölçüm: [window] boyunca gelen konumları doğrulukla ağırlıklı
  /// (1/σ²) ortalar. Telefon sabit tutulursa tek okumadan daha kararlı sonuç
  /// verir. [onProgress] 0..1 ilerleme ve o ana kadarki örnek sayısını bildirir.
  Future<GpsFix?> averageFix({
    Duration window = const Duration(seconds: 5),
    void Function(double progress, int samples)? onProgress,
  }) async {
    final samples = <Position>[];
    final first = position.value;
    if (first != null) samples.add(first);
    void l() {
      final p = position.value;
      if (p != null && (samples.isEmpty || !identical(samples.last, p))) samples.add(p);
    }

    position.addListener(l);
    final sw = Stopwatch()..start();
    while (sw.elapsed < window) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      onProgress?.call(sw.elapsedMilliseconds / window.inMilliseconds, samples.length);
    }
    position.removeListener(l);
    return GpsFix.average(samples);
  }
}

/// Nokta için kullanılan konum değeri.
class GpsFix {
  const GpsFix({required this.lat, required this.lon, this.alt, this.accuracy, this.samples = 1});
  final double lat, lon;
  final double? alt, accuracy;
  final int samples;

  factory GpsFix.of(Position p) => GpsFix(lat: p.latitude, lon: p.longitude, alt: p.altitude, accuracy: p.accuracy);

  static GpsFix? average(List<Position> ps) {
    if (ps.isEmpty) return null;
    if (ps.length == 1) return GpsFix.of(ps.first);
    var sw = 0.0, la = 0.0, lo = 0.0, al = 0.0;
    var best = double.infinity;
    for (final p in ps) {
      final acc = p.accuracy > 0.5 ? p.accuracy : 0.5;
      final w = 1 / (acc * acc);
      sw += w;
      la += w * p.latitude;
      lo += w * p.longitude;
      al += w * p.altitude;
      if (p.accuracy < best) best = p.accuracy;
    }
    // GPS hataları birbirinden bağımsız değil; doğruluk olarak en iyi tek
    // okumayı bildirmek (iyimser küçültme yapmamak) daha dürüst.
    return GpsFix(lat: la / sw, lon: lo / sw, alt: al / sw, accuracy: best, samples: ps.length);
  }
}
