import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:saha_elektrik/core/geo/crs.dart';
import 'package:saha_elektrik/features/cad/cad_geo.dart';
import 'package:saha_elektrik/features/cad/dxf_parser.dart';
import 'package:saha_elektrik/features/map/point_export.dart';
import 'package:saha_elektrik/features/map/point_models.dart';
import 'package:saha_elektrik/features/export/map_export.dart';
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
    'properties': {'mahalleId': 1, 'adaNo': '${j + 100}', 'parselNo': '$i'},
  });
}

void main() {
  exportTests();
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
    expect(known.values.any((p) => p.ada == '100' && p.parsel == '0'), isTrue);
    expect(known.values.any((p) => p.ada == '99'), isTrue);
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

void exportTests() {
  test('parseller ve noktalar TM koordinatlı DXF olarak yazılır ve okunur', () {
    final parcels = [
      for (final at in [offsetMeters(_origin, 5, 15), offsetMeters(_origin, 25, 15), offsetMeters(_origin, 5, -15)])
        _fakeParcelAt(at)!,
    ];
    final pts = [GeoPoint(name: 'Direk Ğ1', lat: _origin.latitude, lon: _origin.longitude, alt: 1020)];
    final res = buildMapDxf(parcels: parcels, points: pts);
    expect(res.zone, 33);
    expect(res.summary.parcels, 3);
    final dxf = res.dxf;
    final bytes = Uint8List.fromList(encodeCp1254(dxf));
    final out = Platform.environment['TKGM_DXF_OUT'];
    if (out != null) File(out).writeAsBytesSync(bytes);
    final dwgOut = Platform.environment['TKGM_DWGIN_OUT'];
    if (dwgOut != null) File(dwgOut).writeAsStringSync(res.dwgInput);
    expect(res.dwgInput, contains('L\tTKGM_PARSEL\t2'));
    expect(RegExp(r'^P\t1\t256\t1\t4\t', multiLine: true).allMatches(res.dwgInput).length, 3);
    expect(res.dwgInput, contains('Direk Ğ1'));

    final d = parseDxfBytes(bytes);
    final polys = d.shapes.where((s) => s.layer == 'TKGM_PARSEL').toList();
    expect(polys.length, 3);
    expect(polys.every((s) => s.closed && s.length == 4), isTrue);
    // İlk köşe, aynı noktanın ITRF96 3° TM (DOM 33) karşılığı.
    final c0 = Crs.toTm(parcels.first.rings.first.first.latitude, parcels.first.rings.first.first.longitude, zone: 33);
    expect(polys.first.pts[0], closeTo(c0.easting, 0.001));
    expect(polys.first.pts[1], closeTo(c0.northing, 0.001));
    // 20 m × 20 m parsel.
    expect((polys.first.pts[2] - polys.first.pts[0]).abs(), closeTo(20, 0.05));
    final labels = d.texts.where((t) => t.layer == 'TKGM_ADA_PARSEL').map((t) => t.text).toSet();
    expect(labels, containsAll(['100/0', '100/1', '99/0']));
    expect(d.texts.any((t) => t.text == 'Direk Ğ1'), isTrue);
    expect(d.marks.length, 1);

    // Alan süzgeci: yalnızca kuzeydeki iki parsel.
    final north = buildMapDxf(
      parcels: parcels,
      area: areaOf(offsetMeters(_origin, -1, 6), offsetMeters(_origin, 60, 30)),
    );
    expect(north.summary.parcels, 2);
  });

  test('proje çizimi özgün koordinatıyla ve gizli katman hariç yazılır', () {
    final src = parseDxf(_sampleDrawing);
    final geo = georeference(src, zoneHint: 33);
    final hidden = {geo.layers.indexWhere((l) => l.name == 'GIZLI')};
    final res = buildMapDxf(drawings: [ExportDrawing('örnek', geo, hidden)]);
    final dwgOut = Platform.environment['TKGM_DWGIN2_OUT'];
    if (dwgOut != null) File(dwgOut).writeAsStringSync(res.dwgInput);
    final d = parseDxfBytes(Uint8List.fromList(encodeCp1254(res.dxf)));
    expect(d.layers.keys, contains('DIREK HATTI'));
    expect(d.layers.keys, isNot(contains('GIZLI')));
    final line = d.shapes.singleWhere((s) => s.layer == 'DIREK HATTI');
    expect(line.pts[0], closeTo(455410.123, 1e-3));
    expect(line.pts[1], closeTo(4193700.456, 1e-3));
    expect(line.pts[2], closeTo(455450.0, 1e-3));
    final t = d.texts.singleWhere((t) => t.text == 'D-12');
    expect(t.x, closeTo(455412, 0.01));
    expect(t.y, closeTo(4193702, 0.01));
    expect(t.height, closeTo(2.5, 0.01));
  });
}

const _sampleDrawing = '''0
SECTION
2
TABLES
0
TABLE
2
LAYER
0
LAYER
2
DIREK HATTI
70
0
62
1
0
LAYER
2
GIZLI
70
0
62
3
0
ENDTAB
0
ENDSEC
0
SECTION
2
ENTITIES
0
LINE
8
DIREK HATTI
10
455410.123
20
4193700.456
11
455450.0
21
4193720.0
0
LINE
8
GIZLI
10
455400
20
4193700
11
455401
21
4193701
0
TEXT
8
DIREK HATTI
10
455412
20
4193702
40
2.5
1
D-12
0
ENDSEC
0
EOF
''';
