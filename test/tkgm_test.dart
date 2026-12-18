import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:saha_elektrik/features/tkgm/tkgm_parcels.dart';

/// 20 m × 20 m kare parsellerden bir ızgara; ortada 10 m'lik doğu-batı
/// yönlü bir yol (parsel yok).
const _origin = LatLng(37.8460, 32.4380);
const _cell = 20.0;
const _road = 10.0;

TkgmParcel? _fakeParcelAt(LatLng q) {
  final dx = (q.longitude - _origin.longitude) * 111320.0 * 0.7899; // cos(37.846°)
  var dy = (q.latitude - _origin.latitude) * 111320.0;
  if (dy.abs() < _road / 2) return null; // yol
  final i = (dx / _cell).floor();
  final shifted = dy > 0 ? dy - _road / 2 : dy + _road / 2;
  final j = (shifted / _cell).floor();
  final y0 = (dy > 0 ? _road / 2 : -_road / 2) + j * _cell;
  final x0 = i * _cell;
  final ring = [
    offsetMeters(_origin, x0, y0),
    offsetMeters(_origin, x0 + _cell, y0),
    offsetMeters(_origin, x0 + _cell, y0 + _cell),
    offsetMeters(_origin, x0, y0 + _cell),
  ];
  return TkgmParcel.fromFeature({
    'type': 'Feature',
    'geometry': {
      'type': 'Polygon',
      'coordinates': [
        [
          for (final p in [...ring, ring.first]) [p.longitude, p.latitude],
        ],
      ],
    },
    'properties': {'mahalleId': 1, 'adaNo': '$j', 'parselNo': '$i'},
  });
}

void main() {
  test('GeoJSON Feature okunur ve geri yazılır', () {
    final f = {
      'type': 'Feature',
      'geometry': {
        'type': 'Polygon',
        'coordinates': [
          [
            [32.43828, 37.8459],
            [32.43812, 37.84601],
            [32.43826, 37.8464],
            [32.43777, 37.84603],
            [32.43828, 37.8459],
          ],
        ],
      },
      'properties': {'mahalleId': 128060, 'adaNo': '27055', 'parselNo': '11', 'ilAd': 'Konya'},
    };
    final p = TkgmParcel.fromFeature(f)!;
    expect(p.key, '128060-27055-11');
    expect(p.label, '27055/11');
    expect(p.rings.single.length, 5);
    final back = TkgmParcel.fromFeature(p.toFeature())!;
    expect(back.key, p.key);
    expect(back.rings.single.first, p.rings.single.first);
    expect(TkgmParcel.fromFeature({'type': 'Feature', 'geometry': null}), isNull);
  });

  test('kenar komşu örnekleri parselin dışında', () {
    final p = _fakeParcelAt(offsetMeters(_origin, 5, 15))!;
    final s = neighborSamples(p);
    expect(s, isNotEmpty);
    for (final q in s) {
      expect(p.contains(q), isFalse);
    }
  });

  test('çevre taraması yolun iki yanındaki parselleri bulur, her parsele ~1 istek', () async {
    final known = <String, TkgmParcel>{};
    var empties = 0;
    final res = await scanParcels(
      center: offsetMeters(_origin, 3, 12),
      radius: 60,
      known: known,
      maxRequests: 200,
      onParcel: (_) {},
      query: (q) async {
        final p = _fakeParcelAt(q);
        if (p == null) {
          empties++;
          return const TkgmEmpty();
        }
        return TkgmFound(p);
      },
    );
    expect(res.error, isNull);
    // Merkezin hem kuzeyindeki hem güneyindeki (yolun öbür yanı) parseller.
    expect(known.values.any((p) => p.ada == '0' && p.parsel == '0'), isTrue);
    expect(known.values.any((p) => p.ada == '-1'), isTrue);
    expect(known.length, greaterThan(20));
    expect(res.requests - empties, known.length);

    // Aynı yerde ikinci tarama: hepsi biliniyor, yeni parsel yok.
    final again = await scanParcels(
      center: offsetMeters(_origin, 3, 12),
      radius: 30,
      known: known,
      onParcel: (_) => fail('yeni parsel beklenmiyordu'),
      query: (q) async => _fakeParcelAt(q) == null ? const TkgmEmpty() : fail('bilinen parsel sorgulandı'),
    );
    expect(again.added, 0);
  });

  test('servis hatasında tarama durur', () async {
    var n = 0;
    final res = await scanParcels(
      center: _origin,
      radius: 100,
      known: {},
      onParcel: (_) {},
      query: (q) async => ++n < 3 ? const TkgmEmpty() : const TkgmFailed('HTTP 429'),
    );
    expect(res.error, 'HTTP 429');
    expect(res.requests, 3);
  });
}
