import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:saha_elektrik/core/geo/crs.dart';
import 'package:saha_elektrik/features/cad/cad_geo.dart';
import 'package:saha_elektrik/features/cad/cad_layer.dart';
import 'package:saha_elektrik/features/cad/dxf_parser.dart';

/// Grup kodu / değer çiftlerinden DXF metni.
String dxf(List<Object> pairs) {
  final b = StringBuffer();
  for (var i = 0; i < pairs.length; i += 2) {
    b
      ..write('${pairs[i]}'.padLeft(3))
      ..write('\r\n')
      ..write(pairs[i + 1])
      ..write('\r\n');
  }
  return b.toString();
}

// Konya çevresinde (DOM 33) gerçekçi koordinatlar.
const e0 = 455410.0, n0 = 4193700.0;

final sample = dxf([
  0, 'SECTION', 2, 'HEADER', 9, r'$ACADVER', 1, 'AC1015', 9, r'$DWGCODEPAGE', 3, 'ANSI_1254', 0, 'ENDSEC', //
  0, 'SECTION', 2, 'TABLES', 0, 'TABLE', 2, 'LAYER', 70, 3,
  0, 'LAYER', 2, 'DIREK', 70, 0, 62, 1, 6, 'CONTINUOUS',
  0, 'LAYER', 2, 'PARSEL', 70, 0, 62, 3, 6, 'CONTINUOUS',
  0, 'LAYER', 2, 'GIZLI', 70, 0, 62, -5, 6, 'CONTINUOUS',
  0, 'ENDTAB', 0, 'ENDSEC',
  0, 'SECTION', 2, 'BLOCKS',
  0, 'BLOCK', 8, '0', 2, 'DIREK_SEMBOL', 70, 0, 10, 0.0, 20, 0.0,
  0, 'CIRCLE', 8, '0', 10, 0.0, 20, 0.0, 40, 0.5,
  0, 'LINE', 8, '0', 10, -0.5, 20, 0.0, 11, 0.5, 21, 0.0,
  0, 'ENDBLK', 8, '0',
  0, 'ENDSEC',
  0, 'SECTION', 2, 'ENTITIES',
  // 20 x 10 m kapalı parsel
  0, 'LWPOLYLINE', 8, 'PARSEL', 90, 4, 70, 1,
  10, e0, 20, n0, 10, e0 + 20, 20, n0, 10, e0 + 20, 20, n0 + 10, 10, e0, 20, n0 + 10,
  // yarım daire (bulge = 1): 2 köşe
  0, 'LWPOLYLINE', 8, 'PARSEL', 90, 2, 70, 0, 10, e0, 20, n0 + 50, 42, 1.0, 10, e0 + 10, 20, n0 + 50,
  0, 'TEXT', 8, 'PARSEL', 10, e0 + 5, 20, n0 + 5, 40, 2.0, 1, '101/5',
  0, 'INSERT', 8, 'DIREK', 66, 1, 2, 'DIREK_SEMBOL', 10, e0 + 100, 20, n0, 41, 2.0, 42, 2.0, 50, 90.0,
  0, 'ATTRIB', 8, 'DIREK', 10, e0 + 101, 20, n0 + 1, 40, 1.5, 1, 'D-12', 2, 'NO', 70, 0,
  0, 'SEQEND', 8, 'DIREK',
  0, 'LINE', 8, 'GIZLI', 10, e0, 20, n0, 11, e0 + 1, 21, n0 + 1,
  0, 'MTEXT', 8, 'PARSEL', 10, e0, 20, n0 - 5, 40, 1.0, 71, 1, 1, r'{\fArial|b1;ŞİŞLİ\Pİkinci} %%c50',
  0, 'ENDSEC', 0, 'EOF',
]);

Uint8List cp1254(String s) => Uint8List.fromList([
  for (final r in s.runes) {'Ş': 0xDE, 'İ': 0xDD, 'ğ': 0xF0, 'ı': 0xFD}[String.fromCharCode(r)] ?? (r < 256 ? r : 0x3F),
]);

void main() {
  group('DXF okuyucu', () {
    late CadDrawing d;
    setUpAll(() => d = parseDxfBytes(cp1254(sample)));

    test('katmanlar ve renkler', () {
      expect(d.version, 'AC1015');
      expect(d.layers.keys, containsAll(['DIREK', 'PARSEL', 'GIZLI']));
      expect(d.layers['DIREK']!.color, 0xFFFF0000);
      expect(d.layers['GIZLI']!.off, isTrue);
    });

    test('kapalı polyline ve bulge yayı', () {
      final parsel = d.shapes.firstWhere((s) => s.type == 'LWPOLYLINE' && s.closed);
      expect(parsel.length, 4);
      final arc = d.shapes.where((s) => s.type == 'LWPOLYLINE' && !s.closed).single;
      expect(arc.length, greaterThan(6));
      // Yarım dairenin tepe noktası merkezden 5 m uzakta.
      for (var i = 0; i < arc.length; i++) {
        final dx = arc.pts[2 * i] - (e0 + 5), dy = arc.pts[2 * i + 1] - (n0 + 50);
        expect(math.sqrt(dx * dx + dy * dy), closeTo(5, 1e-6));
      }
    });

    test('blok ekleme: ölçek, dönüş, katman mirası, öznitelik adı', () {
      final circle = d.shapes.firstWhere((s) => s.type == 'CIRCLE');
      expect(circle.layer, 'DIREK'); // blok içindeki 0 katmanı → INSERT katmanı
      var maxR = 0.0;
      for (var i = 0; i < circle.length; i++) {
        final dx = circle.pts[2 * i] - (e0 + 100), dy = circle.pts[2 * i + 1] - n0;
        maxR = math.max(maxR, math.sqrt(dx * dx + dy * dy));
      }
      expect(maxR, closeTo(1.0, 1e-6)); // 0.5 × 2
      final line = d.shapes.firstWhere((s) => s.type == 'LINE' && s.layer == 'DIREK');
      // 90° dönmüş: yatay çizgi dikey olur.
      expect(line.pts[0], closeTo(e0 + 100, 1e-6));
      expect((line.pts[3] - line.pts[1]).abs(), closeTo(2.0, 1e-6));
      final m = d.marks.single;
      expect(m.name, 'D-12');
      expect(m.block, 'DIREK_SEMBOL');
    });

    test('Türkçe karakter ve MTEXT biçimleri', () {
      expect(d.texts.map((t) => t.text), contains('101/5'));
      final mt = d.texts.firstWhere((t) => t.text.startsWith('Ş'));
      expect(mt.text, 'ŞİŞLİ\nİkinci Ø50');
    });

    test('UTF-8 (R2007+) çözülür', () {
      final utf = sample.replaceFirst('AC1015', 'AC1032');
      final d2 = parseDxfBytes(Uint8List.fromList(utf8.encode(utf)));
      expect(d2.texts.any((t) => t.text.contains('ŞİŞLİ')), isTrue);
    });

    test('boş çizim hata verir', () {
      expect(() => parseDxf(dxf([0, 'SECTION', 2, 'ENTITIES', 0, 'ENDSEC', 0, 'EOF'])), throwsA(isA<DxfException>()));
    });
  });

  group('Haritaya oturtma', () {
    late GeoDrawing g;
    setUpAll(() => g = georeference(parseDxfBytes(cp1254(sample)), zoneHint: 33));

    test('ITRF96 → WGS84 konumu', () {
      expect(g.crs.choice, const CrsChoice(CrsSystem.itrf96Tm3, 33));
      expect(g.crs.swap, isFalse);
      final ll = Crs.fromTm(e0, n0, 33);
      expect(g.south, closeTo(ll.lat, 1e-4));
      expect(g.west, closeTo(ll.lon, 1e-4));
    });

    test('Y/X yer değiştirmiş çizim tanınır', () {
      final d = parseDxf(
        dxf([
          0,
          'SECTION',
          2,
          'ENTITIES',
          0,
          'LINE',
          8,
          '0',
          10,
          n0,
          20,
          e0,
          11,
          n0 + 5,
          21,
          e0 + 5,
          0,
          'ENDSEC',
          0,
          'EOF',
        ]),
      );
      expect(detectCrs(d, zoneHint: 33).swap, isTrue);
    });

    test('yerel çizim reddedilir', () {
      final d = parseDxf(
        dxf([0, 'SECTION', 2, 'ENTITIES', 0, 'LINE', 8, '0', 10, 0, 20, 0, 11, 10, 21, 10, 0, 'ENDSEC', 0, 'EOF']),
      );
      expect(() => georeference(d, zoneHint: 33), throwsA(isA<GeoReferenceException>()));
    });

    test('parsel alanı ve çevresi', () {
      final p = g.shapes.firstWhere((s) => s.closed && s.type == 'LWPOLYLINE');
      expect(p.areaM2, closeTo(200, 1e-6));
      expect(p.lengthM, closeTo(60, 1e-6));
    });

    test('direk işareti en yakın listesinde', () {
      expect(g.marks.map((m) => m.name), contains('D-12'));
    });

    test('dokunma: parselin içi ve kenarı', () {
      final scale = 256.0 * math.pow(2, 19);
      final p = g.shapes.indexWhere((s) => s.closed && s.type == 'LWPOLYLINE');
      final inside = Crs.fromTm(e0 + 3, n0 + 7, 33);
      final (wx, wy) = toWorld(inside.lat, inside.lon);
      expect(hitTestShape(g, {}, wx, wy, scale), p);
      final far = Crs.fromTm(e0 + 500, n0 + 500, 33);
      final (fx, fy) = toWorld(far.lat, far.lon);
      expect(hitTestShape(g, {}, fx, fy, scale), isNull);
      // Katman gizliyse dokunulmaz.
      expect(hitTestShape(g, {p >= 0 ? g.shapes[p].layer : 0}, wx, wy, scale), isNot(p));
    });
  });
}
