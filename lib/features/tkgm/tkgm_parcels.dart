import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// TKGM (parselsorgu.tkgm.gov.tr) kadastro parseli. Yalnızca konum (sınır)
/// ve ada/parsel kimliği için kullanılır.
class TkgmParcel {
  TkgmParcel({required this.key, required this.rings, required this.props})
    : south = rings.expand((r) => r).map((e) => e.latitude).reduce(math.min),
      north = rings.expand((r) => r).map((e) => e.latitude).reduce(math.max),
      west = rings.expand((r) => r).map((e) => e.longitude).reduce(math.min),
      east = rings.expand((r) => r).map((e) => e.longitude).reduce(math.max);

  /// Benzersiz anahtar: mahalleId-ada-parsel.
  final String key;

  /// Dış halkalar (MultiPolygon'da her parça bir halka).
  final List<List<LatLng>> rings;

  /// TKGM'nin döndüğü öznitelikler (ilAd, ilceAd, mahalleAd, adaNo, parselNo,
  /// alan, nitelik…). Diske olduğu gibi yazılır.
  final Map<String, dynamic> props;

  final double south, north, west, east;

  String get ada => '${props['adaNo'] ?? ''}';
  String get parsel => '${props['parselNo'] ?? ''}';
  String get label => ada.isEmpty || ada == '0' ? parsel : '$ada/$parsel';

  LatLng get center => LatLng((south + north) / 2, (west + east) / 2);

  bool contains(LatLng pt) {
    if (pt.latitude < south || pt.latitude > north || pt.longitude < west || pt.longitude > east) return false;
    for (final r in rings) {
      if (pointInRing(pt, r)) return true;
    }
    return false;
  }

  /// GeoJSON Feature'dan parsel. Geometri yoksa veya bozuksa null.
  static TkgmParcel? fromFeature(Map<String, dynamic> f) {
    final g = f['geometry'];
    final props = (f['properties'] as Map?)?.cast<String, dynamic>() ?? const {};
    if (g is! Map) return null;
    final type = g['type'];
    final coords = g['coordinates'];
    if (coords is! List) return null;
    List<LatLng> ring(dynamic r) => [
      for (final c in (r as List))
        if (c is List && c.length >= 2) LatLng((c[1] as num).toDouble(), (c[0] as num).toDouble()),
    ];
    final rings = <List<LatLng>>[];
    if (type == 'Polygon' && coords.isNotEmpty) {
      rings.add(ring(coords.first));
    } else if (type == 'MultiPolygon') {
      for (final poly in coords) {
        if (poly is List && poly.isNotEmpty) rings.add(ring(poly.first));
      }
    }
    rings.removeWhere((r) => r.length < 3);
    if (rings.isEmpty) return null;
    final key = '${props['mahalleId'] ?? props['ozet'] ?? ''}-${props['adaNo'] ?? ''}-${props['parselNo'] ?? ''}';
    return TkgmParcel(key: key, rings: rings, props: Map.of(props));
  }

  Map<String, dynamic> toFeature() => {
    'type': 'Feature',
    'geometry': {
      'type': 'MultiPolygon',
      'coordinates': [
        for (final r in rings)
          [
            [
              for (final c in r) [c.longitude, c.latitude],
            ],
          ],
      ],
    },
    'properties': props,
  };
}

bool pointInRing(LatLng pt, List<LatLng> ring) {
  var inside = false;
  final x = pt.longitude, y = pt.latitude;
  for (var i = 0, j = ring.length - 1; i < ring.length; j = i++) {
    final xi = ring[i].longitude, yi = ring[i].latitude;
    final xj = ring[j].longitude, yj = ring[j].latitude;
    if ((yi > y) != (yj > y) && x < (xj - xi) * (y - yi) / (yj - yi) + xi) inside = !inside;
  }
  return inside;
}

const _mPerDegLat = 111320.0;

/// [from] noktasını doğuya [dx], kuzeye [dy] metre kaydırır.
LatLng offsetMeters(LatLng from, double dx, double dy) => LatLng(
  from.latitude + dy / _mPerDegLat,
  from.longitude + dx / (_mPerDegLat * math.cos(from.latitude * math.pi / 180)),
);

/// Yaklaşık düzlem uzaklık (m); birkaç yüz metrede yeterince doğru.
double approxMeters(LatLng a, LatLng b) {
  final dy = (a.latitude - b.latitude) * _mPerDegLat;
  final dx = (a.longitude - b.longitude) * _mPerDegLat * math.cos(a.latitude * math.pi / 180);
  return math.sqrt(dx * dx + dy * dy);
}

/// Bulunan bir parselin sınırının hemen dışındaki örnek noktalar: komşu
/// parseller bu noktalar sorgulanarak bulunur. Uzun kenarlarda her ~20 m'de
/// bir nokta alınır.
List<LatLng> neighborSamples(TkgmParcel parcel, {double step = 20, double offset = 2.5}) {
  final out = <LatLng>[];
  for (final r in parcel.rings) {
    for (var i = 0; i < r.length; i++) {
      final a = r[i], b = r[(i + 1) % r.length];
      final len = approxMeters(a, b);
      if (len < 0.5) continue;
      // Kenar doğrultusu (m cinsinden) ve normali.
      final ex = (b.longitude - a.longitude) * _mPerDegLat * math.cos(a.latitude * math.pi / 180) / len;
      final ey = (b.latitude - a.latitude) * _mPerDegLat / len;
      final n = math.max(1, (len / step).ceil());
      for (var k = 0; k < n; k++) {
        final t = (k + 0.5) / n;
        final m = LatLng(a.latitude + (b.latitude - a.latitude) * t, a.longitude + (b.longitude - a.longitude) * t);
        for (final s in const [1.0, -1.0]) {
          final q = offsetMeters(m, -ey * offset * s, ex * offset * s);
          if (!parcel.contains(q)) {
            out.add(q);
            break;
          }
        }
      }
    }
  }
  return out;
}

/// Merkez çevresinde halkalar halinde tohum noktalar (yol gibi parsel
/// olmayan boşlukların ötesindeki parselleri de bulmak için).
List<LatLng> ringSeeds(LatLng c, double radius, {double spacing = 35}) {
  final out = <LatLng>[];
  for (var r = spacing; r <= radius; r += spacing) {
    final n = math.max(6, (2 * math.pi * r / spacing).round());
    for (var i = 0; i < n; i++) {
      final a = 2 * math.pi * i / n;
      out.add(offsetMeters(c, r * math.cos(a), r * math.sin(a)));
    }
  }
  return out;
}

sealed class TkgmResult {
  const TkgmResult();
}

class TkgmFound extends TkgmResult {
  const TkgmFound(this.parcel);
  final TkgmParcel parcel;
}

/// O noktada parsel yok (yol, dere, kadastro dışı…).
class TkgmEmpty extends TkgmResult {
  const TkgmEmpty();
}

/// Servis hatası / bağlantı yok / sınır aşıldı: tarama durur.
class TkgmFailed extends TkgmResult {
  const TkgmFailed(this.message);
  final String message;
}

typedef TkgmQuery = Future<TkgmResult> Function(LatLng at);

/// [center] çevresindeki ([radius] m) parselleri bulur. Bilinen parsellerin
/// içine düşen noktalar sorgulanmaz, böylece her parsel için ~1 istek gider.
/// Döner: bu taramada eklenen parsel sayısı ve varsa hata.
Future<({int added, int requests, String? error})> scanParcels({
  required LatLng center,
  required double radius,
  required Map<String, TkgmParcel> known,
  required TkgmQuery query,
  required void Function(TkgmParcel) onParcel,
  int maxRequests = 60,
  Duration gap = Duration.zero,
  bool Function()? cancelled,
}) async {
  final queue = <LatLng>[center, ...ringSeeds(center, radius)];
  final tried = <LatLng>[];
  var added = 0, requests = 0;

  bool insideKnown(LatLng q) => known.values.any((k) => k.contains(q));

  while (queue.isNotEmpty && requests < maxRequests) {
    if (cancelled?.call() ?? false) break;
    // En yakın nokta önce: önce çevremdeki parseller dolar.
    var bi = 0;
    var bd = double.infinity;
    for (var i = 0; i < queue.length; i++) {
      final d = approxMeters(center, queue[i]);
      if (d < bd) {
        bd = d;
        bi = i;
      }
    }
    final q = queue.removeAt(bi);
    if (bd > radius) break; // kalanlar daha uzak
    if (insideKnown(q)) continue;
    if (tried.any((t) => approxMeters(t, q) < 4)) continue;
    tried.add(q);

    requests++;
    final r = await query(q);
    switch (r) {
      case TkgmFound(:final parcel):
        if (!known.containsKey(parcel.key)) {
          known[parcel.key] = parcel;
          added++;
          onParcel(parcel);
        }
        queue.addAll(neighborSamples(known[parcel.key]!));
      case TkgmEmpty():
        break;
      case TkgmFailed(:final message):
        return (added: added, requests: requests, error: message);
    }
    if (gap > Duration.zero) await Future<void>.delayed(gap);
  }
  return (added: added, requests: requests, error: null);
}

/// Haritadaki "TKGM parselleri" katmanının durumu ve arka plan sorgusu.
///
/// Açıkken konumun çevresindeki (~[radius] m) parselleri TKGM parsel sorgu
/// servisinden nokta nokta çeker. Bulunanlar diske yazılır; aynı yere
/// tekrar gelindiğinde internetsiz de görünür ve yeniden sorgulanmaz.
class TkgmController {
  TkgmController._();
  static final TkgmController instance = TkgmController._();

  static const radius = 150.0;
  static const _api = 'https://cbsapi.tkgm.gov.tr/megsiswebapi.v3.1/api/parsel';
  static const _maxStored = 4000;

  final ValueNotifier<bool> enabled = ValueNotifier(false);

  /// Bilinen parseller (anahtar → parsel). Her değişiklikte yeni harita.
  final ValueNotifier<Map<String, TkgmParcel>> parcels = ValueNotifier(const {});

  /// Durum yazısı (null: boşta).
  final ValueNotifier<String?> status = ValueNotifier(null);

  /// Son hata (kullanıcıya bir kez gösterilir).
  final ValueNotifier<String?> error = ValueNotifier(null);

  final _client = http.Client();
  bool _loaded = false;
  bool _running = false;
  LatLng? _lastScan;
  LatLng? _pending;
  int _gen = 0;
  DateTime? _pausedUntil;

  Future<File> _file() async {
    final docs = await getApplicationDocumentsDirectory();
    return File(p.join(docs.path, 'tkgm_parseller.json'));
  }

  /// Ayarı ve kayıtlı parselleri yükler.
  Future<void> init() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final f = await _file();
      if (!await f.exists()) return;
      final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
      final map = <String, TkgmParcel>{};
      for (final feat in (j['features'] as List? ?? const [])) {
        final pc = TkgmParcel.fromFeature((feat as Map).cast<String, dynamic>());
        if (pc != null) map[pc.key] = pc;
      }
      parcels.value = map;
      enabled.value = j['enabled'] == true;
    } catch (e) {
      debugPrint('TKGM önbellek okunamadı: $e');
    }
  }

  Future<void> _save() async {
    try {
      var list = parcels.value.values.toList();
      if (list.length > _maxStored) list = list.sublist(list.length - _maxStored);
      final f = await _file();
      await f.writeAsString(
        jsonEncode({
          'enabled': enabled.value,
          'features': [for (final pc in list) pc.toFeature()],
        }),
      );
    } catch (e) {
      debugPrint('TKGM önbellek yazılamadı: $e');
    }
  }

  void setEnabled(bool v, {LatLng? at}) {
    if (enabled.value == v) return;
    enabled.value = v;
    _gen++;
    _lastScan = null;
    _pausedUntil = null;
    if (!v) status.value = null;
    _save();
    if (v && at != null) update(at);
  }

  /// Konum değişti: 40 m'den fazla uzaklaşıldıysa çevreyi yeniden tara.
  void update(LatLng at, {bool force = false}) {
    if (!enabled.value) return;
    if (!force && _lastScan != null && approxMeters(_lastScan!, at) < 40) return;
    final until = _pausedUntil;
    if (!force && until != null && DateTime.now().isBefore(until)) return;
    if (_running) {
      _pending = at;
      return;
    }
    _run(at);
  }

  /// Bilinen parselleri siler (yeniden indirilir).
  Future<void> clear() async {
    _gen++;
    parcels.value = const {};
    _lastScan = null;
    await _save();
  }

  Future<void> _run(LatLng at) async {
    _running = true;
    _lastScan = at;
    final gen = _gen;
    final known = Map.of(parcels.value);
    final before = known.length;
    status.value = 'TKGM parselleri alınıyor…';
    final res = await scanParcels(
      center: at,
      radius: radius,
      known: known,
      query: _query,
      maxRequests: 80,
      gap: const Duration(milliseconds: 250),
      cancelled: () => gen != _gen || !enabled.value,
      onParcel: (_) {
        if (gen != _gen) return;
        parcels.value = Map.of(known);
        status.value = 'TKGM: ${known.length - before} yeni parsel…';
      },
    );
    _running = false;
    if (gen == _gen) {
      status.value = null;
      if (res.added > 0) await _save();
      if (res.error != null) {
        error.value = res.error;
        // Hata sonrası bir süre otomatik deneme yapma.
        _pausedUntil = DateTime.now().add(const Duration(minutes: 2));
        _lastScan = null;
      }
    }
    final next = _pending;
    _pending = null;
    if (next != null && enabled.value) update(next);
  }

  Future<TkgmResult> _query(LatLng at) async {
    final url = Uri.parse('$_api/${at.latitude.toStringAsFixed(6)}/${at.longitude.toStringAsFixed(6)}/');
    try {
      final r = await _client
          .get(url, headers: const {'Accept': 'application/json'})
          .timeout(const Duration(seconds: 20));
      if (r.statusCode == 429) return const TkgmFailed('TKGM sorgu sınırı doldu, biraz sonra tekrar denenecek.');
      // Parsel olmayan noktalar (yol, dere…) için servis 204/400/404 döner.
      if (r.statusCode == 204 || r.statusCode == 400 || r.statusCode == 404) return const TkgmEmpty();
      if (r.statusCode != 200) return TkgmFailed('TKGM servisi yanıt vermedi (HTTP ${r.statusCode}).');
      final body = utf8.decode(r.bodyBytes).trim();
      if (body.isEmpty || body == 'null') return const TkgmEmpty();
      final j = jsonDecode(body);
      if (j is Map<String, dynamic> && j['type'] == 'Feature') {
        final pc = TkgmParcel.fromFeature(j);
        if (pc != null) return TkgmFound(pc);
      }
      // {"Message": "..."} gibi bilgi iletisi: o noktada parsel yok.
      return const TkgmEmpty();
    } on FormatException {
      return const TkgmEmpty();
    } on TimeoutException {
      return const TkgmFailed('TKGM servisi zaman aşımına uğradı.');
    } on SocketException {
      return const TkgmFailed('İnternet yok: TKGM parselleri alınamadı.');
    } catch (e) {
      return TkgmFailed('TKGM: $e');
    }
  }
}
