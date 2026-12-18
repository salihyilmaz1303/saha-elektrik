import 'dart:async';
import 'dart:math' as math;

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

  /// Hassas ölçüm oturumu başlatır: [PrecisionSession.stop] çağrılana kadar
  /// gelen her konumu biriktirir, hassasiyet tahmini canlı güncellenir.
  PrecisionSession startPrecision() => PrecisionSession._(position);
}

/// Süresiz hassas ölçüm. Telefon sabit tutuldukça örnekler doğrulukla
/// ağırlıklı (1/σ²) ortalanır; bekledikçe tahmini hassasiyet iyileşir.
class PrecisionSession {
  PrecisionSession._(this._source) {
    final first = _source.value;
    if (first != null) _add(first);
    _source.addListener(_onPos);
    _timer = Timer.periodic(const Duration(milliseconds: 250), (_) => _publish());
    _publish();
  }

  final ValueNotifier<Position?> _source;
  final _sw = Stopwatch()..start();
  late final Timer _timer;
  final List<Position> _samples = [];
  final List<({int ms, double lat, double lon})> _meanHistory = [];

  /// Canlı istatistik (her konumda ve saniyede 4 kez güncellenir).
  final ValueNotifier<PrecisionStats?> stats = ValueNotifier(null);

  bool _stopped = false;

  void _onPos() {
    final p = _source.value;
    if (p == null || (_samples.isNotEmpty && identical(_samples.last, p))) return;
    _add(p);
    _publish();
  }

  void _add(Position p) {
    _samples.add(p);
    final m = GpsFix.average(_samples)!;
    _meanHistory.add((ms: _sw.elapsedMilliseconds, lat: m.lat, lon: m.lon));
  }

  void _publish() {
    if (_stopped) return;
    stats.value = PrecisionStats.compute(_samples, _sw.elapsed, _meanHistory);
  }

  /// Ölçümü bitirir; ortalama konumu (tahmini hassasiyetle) döndürür.
  GpsFix? stop() {
    if (!_stopped) {
      _publish();
      _stopped = true;
      _timer.cancel();
      _source.removeListener(_onPos);
      _sw.stop();
    }
    final s = stats.value;
    final m = GpsFix.average(_samples);
    if (m == null || s == null) return m;
    return GpsFix(lat: m.lat, lon: m.lon, alt: m.alt, accuracy: s.estimate, samples: m.samples);
  }

  void dispose() {
    stop();
    stats.dispose();
  }
}

/// Hassas ölçümün anlık durumu.
class PrecisionStats {
  const PrecisionStats({
    required this.samples,
    required this.elapsed,
    required this.mean,
    required this.current,
    required this.best,
    required this.spread,
    required this.estimate,
    required this.drift,
    required this.offsets,
  });

  final int samples;
  final Duration elapsed;
  final GpsFix mean;

  /// Telefonun bildirdiği son ve en iyi tek okuma doğruluğu (m).
  final double current, best;

  /// Örneklerin ortalama etrafındaki RMS dağılımı (m).
  final double spread;

  /// Ortalama konumun tahmini hassasiyeti (m, ~%68).
  final double estimate;

  /// Ortalamanın son 5 sn'de kayma miktarı (m); küçükse değer oturmuştur.
  final double? drift;

  /// Örneklerin ortalamaya göre doğu/kuzey ofsetleri (m), grafik için.
  final List<({double e, double n})> offsets;

  /// GPS hataları ardışık okumalarda ilişkili olduğundan yaklaşık her
  /// [corrSeconds] saniye bir "bağımsız" ölçüm sayılır.
  static const corrSeconds = 10.0;

  /// Telefon GNSS'inde ortalamayla inilebilecek makul alt sınır (m).
  static const floor = 0.3;

  bool get settled => drift != null && drift! < 0.05 && elapsed.inSeconds >= 15;

  static PrecisionStats? compute(
    List<Position> ps,
    Duration elapsed,
    List<({int ms, double lat, double lon})> history,
  ) {
    final mean = GpsFix.average(ps);
    if (mean == null) return null;
    final kLat = 110574.0;
    final kLon = 111320.0 * math.cos(mean.lat * math.pi / 180);
    final offsets = [for (final p in ps) (e: (p.longitude - mean.lon) * kLon, n: (p.latitude - mean.lat) * kLat)];
    var sq = 0.0, wSum = 0.0, best = double.infinity;
    for (final o in offsets) {
      sq += o.e * o.e + o.n * o.n;
    }
    for (final p in ps) {
      final acc = p.accuracy > 0.5 ? p.accuracy : 0.5;
      wSum += 1 / (acc * acc);
      if (p.accuracy < best) best = p.accuracy;
    }
    final spread = math.sqrt(sq / ps.length);
    // Tek okuma için tipik σ: ağırlıklı (harmonik) doğruluk; dağılım bundan
    // büyükse (telefon oynadıysa) o esas alınır.
    final sigma = math.max(math.sqrt(ps.length / wSum), spread);
    final nEff = math.min(ps.length.toDouble(), 1 + elapsed.inMilliseconds / 1000 / corrSeconds);
    final estimate = math.max(floor, sigma / math.sqrt(nEff));

    double? drift;
    final nowMs = history.isEmpty ? 0 : history.last.ms;
    if (history.isNotEmpty && elapsed.inMilliseconds >= 5000) {
      final old = history.lastWhere((h) => h.ms <= nowMs - 5000, orElse: () => history.first);
      final de = (history.last.lon - old.lon) * kLon, dn = (history.last.lat - old.lat) * kLat;
      drift = math.sqrt(de * de + dn * dn);
    }
    return PrecisionStats(
      samples: ps.length,
      elapsed: elapsed,
      mean: mean,
      current: ps.last.accuracy,
      best: best,
      spread: spread,
      estimate: estimate,
      drift: drift,
      offsets: offsets,
    );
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
