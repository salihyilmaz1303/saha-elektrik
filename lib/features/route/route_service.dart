import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import '../map/location_service.dart';

enum TravelMode { car, foot }

/// Kullanıcıya olduğu gibi gösterilebilen yol tarifi hatası.
class RouteException implements Exception {
  const RouteException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Yol üzerinden hesaplanmış rota.
class RoutePath {
  RoutePath({required this.points, required this.distance, required this.duration});

  final List<LatLng> points;

  /// Yol uzunluğu (m) ve tahmini süre (sn).
  final double distance, duration;

  /// Konumdan sonra kalan yol ve rotadan sapma (m).
  ({double remaining, double offset}) progress(LatLng at) {
    // Konum çevresinde düzlem yaklaşımı (rota parçaları kısa).
    const mPerDeg = 111320.0;
    final kx = mPerDeg * math.cos(at.latitude * math.pi / 180);
    double px(int i) => (points[i].longitude - at.longitude) * kx;
    double py(int i) => (points[i].latitude - at.latitude) * mPerDeg;

    var best = double.infinity, bestAlong = 0.0, along = 0.0;
    for (var i = 0; i + 1 < points.length; i++) {
      final x = px(i), y = py(i), dx = px(i + 1) - x, dy = py(i + 1) - y;
      final len2 = dx * dx + dy * dy;
      final len = math.sqrt(len2);
      final t = len2 == 0 ? 0.0 : (-(x * dx + y * dy) / len2).clamp(0.0, 1.0);
      final cx = x + t * dx, cy = y + t * dy;
      final d = math.sqrt(cx * cx + cy * cy);
      if (d < best) {
        best = d;
        bestAlong = along + t * len;
      }
      along += len;
    }
    final ratio = along == 0 ? 0.0 : 1 - bestAlong / along;
    return (remaining: distance * ratio, offset: best);
  }
}

/// FOSSGIS'in herkese açık OSRM sunucusu (OpenStreetMap yolları, anahtarsız).
/// Kullanım kuralı: saniyede en çok 1 istek, geçerli User-Agent, OSM atfı.
/// Bu yüzden rota yalnızca kullanıcı isteyince sorulur.
class RouteService {
  RouteService({http.Client? client}) : _client = client ?? http.Client();
  final http.Client _client;
  DateTime? _last;

  static Uri uri(LatLng from, LatLng to, TravelMode mode) {
    String c(LatLng p) => '${p.longitude.toStringAsFixed(6)},${p.latitude.toStringAsFixed(6)}';
    final (server, profile) = switch (mode) {
      TravelMode.car => ('routed-car', 'driving'),
      TravelMode.foot => ('routed-foot', 'foot'),
    };
    return Uri.parse(
      'https://routing.openstreetmap.de/$server/route/v1/$profile/${c(from)};${c(to)}'
      '?overview=full&geometries=geojson',
    );
  }

  Future<RoutePath> fetch(LatLng from, LatLng to, TravelMode mode) async {
    final now = DateTime.now();
    final last = _last;
    final wait = last == null ? Duration.zero : const Duration(seconds: 1) - now.difference(last);
    _last = wait > Duration.zero ? now.add(wait) : now;
    if (wait > Duration.zero) await Future<void>.delayed(wait);
    final http.Response res;
    try {
      res = await _client
          .get(uri(from, to, mode), headers: const {'User-Agent': 'com.salihyilmaz.saha_elektrik'})
          .timeout(const Duration(seconds: 15));
    } on TimeoutException {
      throw const RouteException('Yol tarifi sunucusu yanıt vermedi');
    } catch (_) {
      throw const RouteException('Yol tarifi için internet bağlantısı gerekli');
    }
    return parse(res.statusCode, utf8.decode(res.bodyBytes, allowMalformed: true));
  }

  static RoutePath parse(int status, String body) {
    try {
      final j = jsonDecode(body) as Map<String, dynamic>;
      final code = j['code'];
      if (code == 'NoRoute' || code == 'NoSegment') throw const RouteException('Bu noktaya yol bulunamadı');
      if (status == 200 && code == 'Ok') {
        final r = (j['routes'] as List).first as Map<String, dynamic>;
        final coords = (r['geometry'] as Map<String, dynamic>)['coordinates'] as List;
        return RoutePath(
          points: [for (final c in coords) LatLng(((c as List)[1] as num).toDouble(), (c[0] as num).toDouble())],
          distance: (r['distance'] as num).toDouble(),
          duration: (r['duration'] as num).toDouble(),
        );
      }
    } on RouteException {
      rethrow;
    } catch (_) {
      // Beklenmeyen yanıt: aşağıdaki genel hata.
    }
    throw RouteException('Yol tarifi alınamadı (sunucu: $status)');
  }
}

/// Haritada seçili hedef ve (istendiyse) rotası.
class RouteTarget {
  const RouteTarget(this.point, this.label, {this.path, this.loading = false, this.error});
  final LatLng point;
  final String label;
  final RoutePath? path;
  final bool loading;
  final String? error;
}

class RouteController {
  RouteController({RouteService? service, LatLng? Function()? here})
    : _service = service ?? RouteService(),
      _here = here ?? _gps;
  static final RouteController instance = RouteController();

  final RouteService _service;
  final LatLng? Function() _here;
  final ValueNotifier<RouteTarget?> target = ValueNotifier(null);
  final ValueNotifier<TravelMode> mode = ValueNotifier(TravelMode.car);
  int _gen = 0;

  static LatLng? _gps() {
    final p = LocationService.instance.position.value;
    return p == null ? null : LatLng(p.latitude, p.longitude);
  }

  /// Hedefi işaretler; rota istenene kadar internete çıkmaz.
  void select(LatLng point, String label) {
    _gen++;
    target.value = RouteTarget(point, label);
  }

  void clear() {
    _gen++;
    target.value = null;
  }

  Future<void> route() async {
    final t = target.value;
    if (t == null) return;
    final gen = ++_gen;
    final from = _here();
    if (from == null) {
      target.value = RouteTarget(t.point, t.label, error: 'Konumunuz henüz alınamadı (GPS bekleniyor)');
      return;
    }
    target.value = RouteTarget(t.point, t.label, loading: true);
    RouteTarget next;
    try {
      next = RouteTarget(t.point, t.label, path: await _service.fetch(from, t.point, mode.value));
    } on RouteException catch (e) {
      next = RouteTarget(t.point, t.label, error: e.message);
    }
    // Beklerken başka hedef seçildiyse eski yanıtı at.
    if (gen == _gen) target.value = next;
  }

  void setMode(TravelMode m) {
    if (mode.value == m) return;
    mode.value = m;
    final t = target.value;
    if (t != null && (t.path != null || t.loading || t.error != null)) route();
  }
}

/// Sesli, adım adım navigasyon için denenecek adresler (sırayla).
List<Uri> navigationUris(LatLng to, TravelMode mode) {
  final q = '${to.latitude.toStringAsFixed(7)},${to.longitude.toStringAsFixed(7)}';
  final car = mode == TravelMode.car;
  return [
    Uri.parse('google.navigation:q=$q&mode=${car ? 'd' : 'w'}'),
    Uri.parse('geo:0,0?q=$q'),
    Uri.parse(
      'https://www.google.com/maps/dir/?api=1&destination=$q'
      '&travelmode=${car ? 'driving' : 'walking'}&dir_action=navigate',
    ),
  ];
}

String fmtDuration(double seconds) {
  final min = math.max(1, (seconds / 60).round());
  if (min < 60) return '$min dk';
  return min % 60 == 0 ? '${min ~/ 60} sa' : '${min ~/ 60} sa ${min % 60} dk';
}
