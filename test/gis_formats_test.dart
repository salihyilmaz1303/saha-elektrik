import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saha_elektrik/features/cad/cad_geo.dart';
import 'package:saha_elektrik/features/cad/drawing_repository.dart';

Uint8List u8(String s) => Uint8List.fromList(utf8.encode(s));

const kml = '''<?xml version="1.0" encoding="UTF-8"?>
<kml xmlns="http://www.opengis.net/kml/2.2">
<Document><name>Hat</name>
<Style id="kirmizi"><LineStyle><color>ff0000ff</color></LineStyle></Style>
<Folder><name>Direkler</name>
  <Placemark><name>D-1</name><Point><coordinates>32.4800,37.8700,0</coordinates></Point></Placemark>
  <Placemark><name>D-2</name><Point><coordinates>32.4810,37.8705</coordinates></Point></Placemark>
</Folder>
<Placemark><name>OG hat</name><styleUrl>#kirmizi</styleUrl>
  <LineString><coordinates>32.4800,37.8700,0 32.4810,37.8705,0</coordinates></LineString></Placemark>
<Placemark><name>Parsel</name><Polygon><outerBoundaryIs><LinearRing><coordinates>
  32.48,37.87 32.481,37.87 32.481,37.871 32.48,37.87</coordinates></LinearRing></outerBoundaryIs></Polygon></Placemark>
</Document></kml>''';

void main() {
  test('KML: noktalar, çizgi, alan, klasör katmanı ve renk', () {
    final d = readCadBytes(u8(kml), '.kml');
    expect(d.marks.map((m) => m.name), containsAll(['D-1', 'D-2']));
    expect(d.layers.keys, containsAll(['Direkler', 'Hat']));
    final line = d.shapes.firstWhere((s) => s.type == 'POLYLINE');
    expect(line.color, 0xFFFF0000);
    expect(d.shapes.where((s) => s.closed).length, 1);
    final g = georeference(d);
    expect(g.crs.choice.system, CrsSystem.geographic);
    expect(g.south, closeTo(37.87, 1e-5));
    // Nokta işareti metre boyutunda kalır.
    final cross = g.shapes.firstWhere((s) => s.type == 'POINT');
    expect(cross.lengthM, lessThan(5));
  });

  test('KMZ (sıkıştırılmış KML)', () {
    final zip = Archive()..addFile(ArchiveFile.bytes('doc.kml', u8(kml)));
    final bytes = Uint8List.fromList(ZipEncoder().encode(zip));
    final d = readCadBytes(bytes, '.kmz');
    expect(d.marks.length, 2);
  });

  test('GPX: nokta, iz, rota', () {
    const gpx = '''<gpx version="1.1"><wpt lat="37.87" lon="32.48"><name>Trafo</name></wpt>
<trk><name>Yürüyüş</name><trkseg><trkpt lat="37.87" lon="32.48"/><trkpt lat="37.871" lon="32.481"/></trkseg></trk>
<rte><rtept lat="37.87" lon="32.48"/><rtept lat="37.872" lon="32.482"/></rte></gpx>''';
    final d = readCadBytes(u8(gpx), '.gpx');
    expect(d.marks.single.name, 'Trafo');
    expect(d.layers.keys, containsAll(['Yürüyüş', 'GPX_ROTA']));
  });

  test('GeoJSON: TM koordinatlı parsel ve özellikten ad', () {
    final gj = jsonEncode({
      'type': 'FeatureCollection',
      'features': [
        {
          'type': 'Feature',
          'properties': {'ParselNo': '125', 'katman': 'PARSEL'},
          'geometry': {
            'type': 'Polygon',
            'coordinates': [
              [
                [455000, 4193000],
                [455020, 4193000],
                [455020, 4193010],
                [455000, 4193000],
              ],
            ],
          },
        },
        {
          'type': 'Feature',
          'properties': {'name': 'D1'},
          'geometry': {
            'type': 'Point',
            'coordinates': [455000, 4193000],
          },
        },
      ],
    });
    final d = readCadBytes(u8(gj), '.geojson');
    expect(d.layers.keys, contains('PARSEL'));
    expect(d.marks.single.name, 'D1');
    final g = georeference(d, zoneHint: 33);
    expect(g.crs.choice.system, CrsSystem.itrf96Tm3);
    final cross = g.shapes.firstWhere((s) => s.type == 'POINT');
    expect(cross.lengthM, closeTo(2.4, 1e-6)); // artı işareti, metre
  });

  test('Shapefile: çizgi ve nokta', () {
    final b = BytesBuilder();
    ByteData be(int n) => ByteData(n);
    final header = be(100)
      ..setInt32(0, 9994, Endian.big)
      ..setInt32(28, 1000, Endian.little);
    b.add(header.buffer.asUint8List());
    // Kayıt 1: çizgi (tip 3), 1 parça, 2 nokta.
    final line = be(44 + 4 + 32)
      ..setInt32(0, 3, Endian.little)
      ..setInt32(36, 1, Endian.little)
      ..setInt32(40, 2, Endian.little)
      ..setInt32(44, 0, Endian.little)
      ..setFloat64(48, 455000, Endian.little)
      ..setFloat64(56, 4193000, Endian.little)
      ..setFloat64(64, 455050, Endian.little)
      ..setFloat64(72, 4193050, Endian.little);
    b.add(
      (be(8)
            ..setInt32(0, 1, Endian.big)
            ..setInt32(4, line.lengthInBytes ~/ 2, Endian.big))
          .buffer
          .asUint8List(),
    );
    b.add(line.buffer.asUint8List());
    // Kayıt 2: nokta.
    final pt = be(20)
      ..setInt32(0, 1, Endian.little)
      ..setFloat64(4, 455010, Endian.little)
      ..setFloat64(12, 4193010, Endian.little);
    b.add(
      (be(8)
            ..setInt32(0, 2, Endian.big)
            ..setInt32(4, 10, Endian.big))
          .buffer
          .asUint8List(),
    );
    b.add(pt.buffer.asUint8List());
    final d = readCadBytes(b.toBytes(), '.shp');
    expect(d.shapes.where((s) => s.type == 'POLYLINE').single.pts, [455000, 4193000, 455050, 4193050]);
    expect(d.marks.single.x, 455010);
  });

  test('XYZ: adsız "Y X Z" satırları', () {
    final d = readCadBytes(u8('455000.12 4193000.50 1020.3\n455010 4193010 1021\n'), '.xyz');
    expect(d.marks.length, 2);
    expect(d.marks.first.x, closeTo(455000.12, 1e-9));
    expect(d.marks.first.y, closeTo(4193000.50, 1e-9));
  });

  test('CSV: başlık satırı atlanır, enlem/boylam', () {
    final d = readCadBytes(u8('ad;boylam;enlem\nP1;32.48;37.87\nP2;32.481;37.871\n'), '.csv');
    expect(d.marks.map((m) => m.name), ['P1', 'P2']);
    final g = georeference(d);
    expect(g.crs.choice.system, CrsSystem.geographic);
  });

  test('desteklenmeyen biçim nedeni', () {
    expect(unsupportedFormats['.dgn'], contains('DXF'));
    expect(drawingExtensions, containsAll(['.kml', '.kmz', '.gpx', '.geojson', '.shp', '.csv', '.xyz']));
  });
}
