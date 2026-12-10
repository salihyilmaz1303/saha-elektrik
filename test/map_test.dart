import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:saha_elektrik/core/geo/crs.dart';
import 'package:saha_elektrik/features/map/map_layers.dart';
import 'package:saha_elektrik/features/map/point_export.dart';
import 'package:saha_elektrik/features/map/point_models.dart';

void main() {
  group('ITRF96 3° TM', () {
    test('otomatik DOM', () {
      expect(Crs.autoZone(32.49), 33); // Konya
      expect(Crs.autoZone(29.0), 30); // İstanbul
      expect(Crs.autoZone(34.6), 36);
      expect(Crs.autoZone(44.0), 45);
    });

    test('orta meridyende sağa değer 500 000', () {
      final t = Crs.toTm(38.0, 33.0);
      expect(t.zone, 33);
      expect(t.easting, closeTo(500000, 1e-6));
      expect(t.northing, closeTo(4207498.019, 0.001)); // GRS80 meridyen yayı (sayısal integral)
    });

    test('PROJ ile aynı sonuç (Konya, DOM 33)', () {
      final t = Crs.toTm(37.8746, 32.4932);
      expect(t.easting, closeTo(455410.6723, 0.001));
      expect(t.northing, closeTo(4193700.2817, 0.001));
    });

    test('gidiş-dönüş mm hassasiyetinde', () {
      for (final (lat, lon) in [(37.8746, 32.4932), (41.0082, 28.9784), (39.9334, 32.8597), (36.5, 36.1)]) {
        final t = Crs.toTm(lat, lon);
        final back = Crs.fromTm(t.easting, t.northing, t.zone);
        expect(back.lat, closeTo(lat, 1e-8));
        expect(back.lon, closeTo(lon, 1e-8));
      }
    });

    test('Y/X yer değiştirmiş çizim koordinatı düzeltilir', () {
      expect(Crs.normalize(4194000, 455000), (455000.0, 4194000.0));
      expect(Crs.normalize(455000, 4194000), (455000.0, 4194000.0));
    });
  });

  group('dışa aktarma', () {
    final pts = [
      GeoPoint(
        id: 1,
        name: 'D1',
        lat: 37.8746,
        lon: 32.4932,
        alt: 1020.5,
        accuracy: 2.4,
        kind: PointKind.direk,
        note: 'Gergi; köşe',
      ),
      GeoPoint(id: 2, name: 'Şİ-2', lat: 37.8750, lon: 32.4940),
    ];

    test('CSV', () {
      final csv = pointsToCsv(pts);
      final lines = csv.trim().split('\r\n');
      expect(lines, hasLength(3));
      expect(lines[1], startsWith('D1;Direk;'));
      expect(lines[1], contains('"Gergi; köşe"'));
      expect(lines[1], contains(';33;'));
    });

    test('KML', () {
      final kml = pointsToKml(pts);
      expect(kml, contains('<name>D1</name>'));
      expect(kml, contains('32.49320000,37.87460000,1020.50'));
    });

    test('DXF', () {
      final dxf = pointsToDxf(pts);
      expect(dxf, startsWith('0\r\nSECTION'));
      expect(dxf.trim(), endsWith('EOF'));
      expect('POINT'.allMatches(dxf).length, 2);
      final t = pts.first.tm;
      expect(dxf, contains(t.easting.toStringAsFixed(3)));
      expect(dxf, contains(t.northing.toStringAsFixed(3)));
      expect(encodeCp1254('Şİğ'), [0xDE, 0xDD, 0xF0]);
    });
  });

  test('en yakın öğe', () {
    const here = LatLng(37.8746, 32.4932);
    final n = nearestFeature(here, const [
      MapFeature('uzak', LatLng(37.88, 32.50)),
      MapFeature('yakın', LatLng(37.8747, 32.4932)),
    ]);
    expect(n!.$1.name, 'yakın');
    expect(n.$2, closeTo(11.1, 0.3));
  });
}
