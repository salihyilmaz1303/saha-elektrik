import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:saha_elektrik/core/geo/crs.dart';
import 'package:saha_elektrik/features/cad/cad_geo.dart';
import 'package:saha_elektrik/features/cad/dxf_parser.dart';
import 'package:saha_elektrik/features/cad/ncz_parser.dart';

/// (doğu, kuzey) çiftlerinden çizim; [texts] çizimdeki yazılar.
CadDrawing drawing(List<(double, double)> pts, {List<String> texts = const [], String? hint}) {
  final d = CadDrawing(
    version: 'test',
    layers: {'0': CadLayer('0')},
    shapes: [
      CadShape(
        '0',
        0xFFFFFFFF,
        Float64List.fromList([
          for (final p in pts) ...[p.$1, p.$2],
        ]),
      ),
    ],
    texts: [for (final t in texts) CadText('0', 0xFFFFFFFF, pts.first.$1, pts.first.$2, 2, 0, t)],
    marks: [],
    crsHint: hint,
  );
  d.computeBounds();
  return d;
}

List<(double, double)> around(double e, double n, {double scale = 1}) => [
  for (var i = 0; i < 20; i++) ((e + i * 5) * scale, (n + (i % 3) * 7) * scale),
];

void main() {
  // Başvuru değerleri PROJ 9 (pyproj) ile: EPSG 2321 ED50/TM33, 23036
  // ED50/UTM 36N (ikisi de EPSG 1784 dönüşümüyle), 32636 WGS84/UTM 36N.
  group('Dönüşümler', () {
    LatLon conv(CrsChoice c, double e, double n) => CrsFit(choice: c, reason: '').toWgs84(e, n);

    test('ED50 3° TM (DOM 33)', () {
      final ll = conv(const CrsChoice(CrsSystem.ed50Tm3, 33), 450000, 4200000);
      expect(ll.lon, closeTo(32.43096454, 2e-7));
      expect(ll.lat, closeTo(37.92942275, 2e-7));
    });

    test('ED50 UTM 36', () {
      final ll = conv(const CrsChoice(CrsSystem.utmEd50, 36), 520000, 4100000);
      expect(ll.lon, closeTo(33.22459392, 2e-7));
      expect(ll.lat, closeTo(37.04436672, 2e-7));
    });

    test('WGS84 UTM 36', () {
      final ll = conv(const CrsChoice(CrsSystem.utmWgs84, 36), 450000, 4200000);
      expect(ll.lon, closeTo(32.43092428, 2e-7));
      expect(ll.lat, closeTo(37.94621337, 2e-7));
    });

    test('kodla/çöz', () {
      const c = CrsChoice(CrsSystem.utmEd50, 37);
      expect(CrsChoice.decode(c.encode()), c);
      expect(CrsChoice.decode('auto'), isNull);
      expect(CrsChoice.decode(null), isNull);
    });
  });

  group('Kendiliğinden tanıma', () {
    test('varsayılan: ITRF96, işin dilimi', () {
      final f = detectCrs(drawing(around(455000, 4193000)), zoneHint: 30);
      expect(f.choice, const CrsChoice(CrsSystem.itrf96Tm3, 30));
      expect(f.scale, 1);
    });

    test('uçtaki tek nesne çizimi koordinatsız yapmaz', () {
      final pts = [...around(455000, 4193000), (0.0, 0.0), (10.0, 10.0)];
      final g = georeference(drawing(pts), zoneHint: 33);
      final ll = Crs.fromTm(455000, 4193000, 33);
      // Sınırlar 0,0'a yayılmaz.
      expect(g.south, closeTo(ll.lat, 1e-3));
      expect(g.west, closeTo(ll.lon, 1e-3));
    });

    test('milimetre çizim', () {
      final f = detectCrs(drawing(around(455000, 4193000, scale: 1000)), zoneHint: 33);
      expect(f.scale, 0.001);
      final ll = f.toWgs84(455000000, 4193000000);
      final ref = Crs.fromTm(455000, 4193000, 33);
      expect(ll.lat, closeTo(ref.lat, 1e-9));
    });

    test('Y önünde dilim (33 455 000)', () {
      final f = detectCrs(drawing(around(33455000, 4193000)), zoneHint: 30);
      expect(f.choice, const CrsChoice(CrsSystem.itrf96Tm3, 33));
      expect(f.eastOffset, 33e6);
    });

    test('yazıdaki DOM ve ED50 kullanılır', () {
      final f = detectCrs(
        drawing(around(455000, 4193000), texts: ['KOORDİNAT SİSTEMİ: ED-50  D.O.M.: 30°']),
        zoneHint: 33,
      );
      expect(f.choice, const CrsChoice(CrsSystem.ed50Tm3, 30));
      expect(f.reason, contains('yazı'));
    });

    test('ED50 ve ITRF birlikte geçiyorsa ITRF96', () {
      final f = detectCrs(
        drawing(around(455000, 4193000), texts: ['ED50 den ITRF96 ya dönüştürülmüştür', 'DOM=33']),
        zoneHint: 30,
      );
      expect(f.choice, const CrsChoice(CrsSystem.itrf96Tm3, 33));
    });

    test('UTM yazısı', () {
      final f = detectCrs(drawing(around(455000, 4193000), texts: ['WGS84 UTM ZONE 36N']), zoneHint: 33);
      expect(f.choice, const CrsChoice(CrsSystem.utmWgs84, 36));
    });

    test('enlem/boylam çizim', () {
      final pts = [for (var i = 0; i < 10; i++) (32.48 + i * 1e-4, 37.87 + i * 1e-4)];
      final g = georeference(drawing(pts));
      expect(g.crs.choice.system, CrsSystem.geographic);
      expect(g.south, closeTo(37.87, 1e-9));
      expect(g.west, closeTo(32.48, 1e-9));
      expect(g.zone, 33);
      // tm dizisi ITRF96 metre.
      final t = Crs.toTm(37.87, 32.48, zone: 33);
      expect(g.shapes.first.tm[0], closeTo(t.easting, 1e-6));
    });

    test('ters eksen enlem/boylam', () {
      final pts = [for (var i = 0; i < 10; i++) (37.87 + i * 1e-4, 32.48 + i * 1e-4)];
      final f = detectCrs(drawing(pts));
      expect(f.choice.system, CrsSystem.geographic);
      expect(f.swap, isTrue);
    });

    test('GPS\'e en yakın dilim', () {
      // DOM 30'da Y=455 000 → ~29,5°E; telefon Afyon'da (30,5°E).
      final f = detectCrs(drawing(around(455000, 4290000)), gpsLat: 38.75, gpsLon: 30.5);
      expect(f.choice.zone, 30);
      expect(f.reason, contains('konum'));
    });

    test('elle seçim tanımanın önüne geçer', () {
      final f = detectCrs(
        drawing(around(455000, 4193000), texts: ['DOM 30']),
        forced: const CrsChoice(CrsSystem.ed50Tm3, 33),
      );
      expect(f.choice, const CrsChoice(CrsSystem.ed50Tm3, 33));
      expect(f.manual, isTrue);
    });

    test('ED50 çizimi tm dizisinde ITRF96 değerine çevrilir', () {
      final g = georeference(drawing(around(450000, 4200000)), forced: const CrsChoice(CrsSystem.ed50Tm3, 33));
      final t = Crs.toTm(37.92942275, 32.43096454, zone: 33);
      expect(g.shapes.first.tm[0], closeTo(t.easting, 0.05));
      expect(g.shapes.first.tm[1], closeTo(t.northing, 0.05));
    });

    test('NetCAD projeksiyon kaydı', () {
      expect(nczProjection(3, 4, 33), 'ed50Tm3:33');
      expect(nczProjection(3, 1, 30), 'itrf96Tm3:30');
      expect(nczProjection(2, 0, 36), 'utmWgs84:36');
      expect(nczProjection(2, 4, 33), 'utmEd50:36');
      final f = detectCrs(drawing(around(455000, 4193000), hint: 'ed50Tm3:39'), zoneHint: 33);
      expect(f.choice, const CrsChoice(CrsSystem.ed50Tm3, 39));
      expect(f.reason, contains('dosya'));
    });

    test('yerel çizim hata verir', () {
      expect(() => georeference(drawing(around(10, 20))), throwsA(isA<GeoReferenceException>()));
    });
  });
}
