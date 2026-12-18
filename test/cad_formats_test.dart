import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:saha_elektrik/features/cad/drawing_repository.dart';
import 'package:saha_elektrik/features/cad/dxf_parser.dart';
import 'package:saha_elektrik/features/cad/ncn_parser.dart';
import 'package:saha_elektrik/features/cad/ncz_parser.dart';

import 'cad_test.dart' show sample, e0, n0;

// ------------------------------------------------------------- sahadwg akışı

/// tool/dwg/sahadwg.c'nin yazdığı akışın aynısı.
Uint8List sahaStream(List<Object> pairs) {
  final b = BytesBuilder();
  b.add(ascii.encode('SAHADWG1'));
  void u16(int v) => b.add((ByteData(2)..setUint16(0, v, Endian.little)).buffer.asUint8List());
  for (var i = 0; i < pairs.length; i += 2) {
    final code = pairs[i] as int;
    final v = pairs[i + 1];
    u16(code);
    if (v is double) {
      b.addByte(1);
      b.add((ByteData(8)..setFloat64(0, v, Endian.little)).buffer.asUint8List());
    } else if (v is int) {
      b.addByte(2);
      b.add((ByteData(4)..setInt32(0, v, Endian.little)).buffer.asUint8List());
    } else {
      final s = utf8.encode('$v');
      b.addByte(0);
      b.add((ByteData(4)..setUint32(0, s.length, Endian.little)).buffer.asUint8List());
      b.add(s);
    }
  }
  u16(0xFFFF);
  return b.toBytes();
}

/// cad_test.dart'taki örnek DXF'in çiftleri (metinden geri okunur).
List<Object> samplePairs() {
  final lines = const LineSplitter().convert(sample);
  final out = <Object>[];
  for (var i = 0; i + 1 < lines.length; i += 2) {
    final code = int.parse(lines[i].trim());
    final v = lines[i + 1];
    out.add(code);
    // Sayısal kodlar ikili akışta sayı olarak gelir.
    if ((code >= 10 && code <= 59) || (code >= 210 && code <= 239)) {
      out.add(double.parse(v));
    } else if ((code >= 60 && code <= 99) || (code >= 420 && code <= 429)) {
      out.add(int.parse(v.trim()));
    } else {
      out.add(v);
    }
  }
  return out;
}

// ------------------------------------------------------------- NCZ kurucu

/// NetCAD bloğu: tür baytı + u32 gövde uzunluğu + gövde (mutlak 5'ten).
Uint8List nczBlock(int kind, Uint8List body) {
  final b = BytesBuilder()
    ..addByte(kind)
    ..add((ByteData(4)..setUint32(0, body.length, Endian.little)).buffer.asUint8List())
    ..add(body);
  return b.toBytes();
}

class Body {
  Body(int size) : b = ByteData(size);
  final ByteData b;
  void u8(int abs, int v) => b.setUint8(abs - 5, v);
  void u16(int abs, int v) => b.setUint16(abs - 5, v, Endian.little);
  void f32(int abs, double v) => b.setFloat32(abs - 5, v, Endian.little);
  void f64(int abs, double v) => b.setFloat64(abs - 5, v, Endian.little);
  void text(int lenAt, List<int> s) {
    u8(lenAt, s.length);
    for (var i = 0; i < s.length; i++) {
      u8(lenAt + 1 + i, s[i]);
    }
  }

  Uint8List get bytes => b.buffer.asUint8List();
}

const ny = 4193700.0, ex = 455410.0; // kuzey, doğu

Uint8List nczSample() {
  final parts = <Uint8List>[];

  // Katman tablosu (tür 6): sayı +16, öğeler +18'den 29 bayt.
  final layers = ['DIREK', 'PARSEL', 'YAZI'];
  final lt = Body(18 - 5 + layers.length * 29);
  lt.u16(16, layers.length);
  for (var i = 0; i < layers.length; i++) {
    final item = 18 + i * 29;
    lt.text(item + 4, ascii.encode(layers[i]));
  }
  parts.add(nczBlock(6, lt.bytes));

  // Renk tablosu (tür 28, "LEX.ST2").
  final ct = Body(23 - 5 + 3 * 256 + 60);
  ct.text(5, ascii.encode('LEX.ST2'));
  ct.u8(20, 3);
  final colors = [(255, 0, 0), (0, 255, 0), (0, 0, 0)];
  for (var i = 0; i < 3; i++) {
    final item = 23 + i * 256 + 56;
    ct.u8(item, colors[i].$1);
    ct.u8(item + 1, colors[i].$2);
    ct.u8(item + 2, colors[i].$3);
  }
  parts.add(nczBlock(28, ct.bytes));

  // Nokta (tip 1), katman 0, adı D-12 (Türkçe karakter: 0xDE = Ş).
  final pt = Body(128);
  pt
    ..u8(6, 1)
    ..u8(7, 0)
    ..f64(8, ny)
    ..f64(16, ex)
    ..text(86, [...ascii.encode('D-12'), 0xDE]);
  parts.add(nczBlock(21, pt.bytes));

  // Çizgi (tip 2), katman 1: ikinci uç kaydın sonunda.
  final ln = Body(64);
  ln
    ..u8(6, 2)
    ..u8(7, 1)
    ..f64(8, ny)
    ..f64(16, ex);
  final tail = 64 + 5 - 1; // base + size (size = toplam - 1)
  ln
    ..f64(tail - 19, ny + 10)
    ..f64(tail - 11, ex + 20);
  parts.add(nczBlock(21, ln.bytes));

  // Kapalı çoklu çizgi (tip 7), katman 1: köşeler +113'ten 24 bayt.
  final corners = [(ny, ex), (ny, ex + 20), (ny + 10, ex + 20), (ny + 10, ex), (ny, ex)];
  final pl = Body(113 - 5 + corners.length * 24);
  pl
    ..u8(6, 7)
    ..u8(7, 1)
    ..text(86, ascii.encode('101/5'));
  for (var i = 0; i < corners.length; i++) {
    pl
      ..f64(113 + i * 24, corners[i].$1)
      ..f64(113 + i * 24 + 8, corners[i].$2);
  }
  parts.add(nczBlock(21, pl.bytes));

  // Yazı (tip 5), katman 2: yükseklik +86 f32, açı +90 f32 radyan, metin +97.
  final tx = Body(140);
  tx
    ..u8(6, 5)
    ..u8(7, 2)
    ..f64(8, ny + 5)
    ..f64(16, ex + 5)
    ..f32(86, 2.5)
    ..f32(90, 0)
    ..text(97, ascii.encode('ADA 12'));
  parts.add(nczBlock(21, tx.bytes));

  // Çember (tip 3): yarıçap = |f64(+50) - f64(+66)| / 2.
  final ci = Body(96);
  ci
    ..u8(6, 3)
    ..u8(7, 0)
    ..f64(8, ny + 50)
    ..f64(16, ex + 50)
    ..f64(50, 0)
    ..f64(66, 4);
  parts.add(nczBlock(21, ci.bytes));

  final b = BytesBuilder();
  for (final p in parts) {
    b.add(p);
  }
  return b.toBytes();
}

void main() {
  group('Doğrudan DWG okuyucu akışı', () {
    test('metin DXF ile aynı çizimi verir', () {
      final a = parseDxfBytes(Uint8List.fromList(utf8.encode(sample)));
      final b = parseDxfBytes(sahaStream(samplePairs()));
      expect(b.shapes.length, a.shapes.length);
      expect(b.texts.map((t) => t.text), a.texts.map((t) => t.text));
      expect(b.marks.map((m) => m.name), a.marks.map((m) => m.name));
      for (var i = 0; i < a.shapes.length; i++) {
        expect(b.shapes[i].pts, a.shapes[i].pts);
        expect(b.shapes[i].color, a.shapes[i].color);
      }
      expect(b.layers.keys.toSet(), a.layers.keys.toSet());
      expect(b.layers['GIZLI']!.off, isTrue);
    });

    test('yarım kalmış akış anlaşılır hata verir', () {
      final s = sahaStream(samplePairs());
      expect(() => parseDxfBytes(Uint8List.sublistView(s, 0, s.length ~/ 2)), throwsA(isA<DxfException>()));
    });
  });

  group('NetCAD NCZ', () {
    late CadDrawing d;
    setUpAll(() => d = readCadBytes(nczSample(), '.ncz'));

    test('katmanlar ve renkler', () {
      expect(d.layers.keys, containsAll(['DIREK', 'PARSEL', 'YAZI']));
      expect(d.layers['DIREK']!.color, 0xFFFF0000);
      expect(d.layers['PARSEL']!.color, 0xFF00FF00);
      // Saf siyah koyu altlıkta görünsün diye beyaz.
      expect(d.layers['YAZI']!.color, 0xFFFFFFFF);
    });

    test('koordinatlar doğu/kuzey düzenine çevrilir', () {
      final m = d.marks.single;
      expect(m.x, ex);
      expect(m.y, ny);
      expect(m.name, 'D-12Ş');
      final line = d.shapes.firstWhere((s) => s.type == 'LINE');
      expect(line.pts, [ex, ny, ex + 20, ny + 10]);
    });

    test('kapalı parsel, yazı ve çember', () {
      final poly = d.shapes.firstWhere((s) => s.type == 'POLYGON');
      expect(poly.closed, isTrue);
      expect(poly.length, 5);
      final t = d.texts.single;
      expect(t.text, 'ADA 12');
      expect(t.height, 2.5);
      expect(t.x, ex + 5);
      final c = d.shapes.firstWhere((s) => s.type == 'CIRCLE');
      expect(c.closed, isTrue);
      expect(c.pts[0], closeTo(ex + 50 + 2, 1e-9));
    });

    test('NetCAD olmayan dosya tanınmaz', () {
      expect(looksLikeNcz(Uint8List.fromList(utf8.encode(sample))), isFalse);
      expect(looksLikeNcz(nczSample()), isTrue);
    });
  });

  group('NetCAD NCN nokta dosyası', () {
    test('Y X sırası, ad ve kod', () {
      final txt = 'D1 $e0 $n0 1020.5 DIREK\nD2,${e0 + 30},${n0 + 5},1021\n\n# yorum\nT1\t${e0 + 60}\t${n0 + 9}\n';
      final d = readCadBytes(Uint8List.fromList(utf8.encode(txt)), '.ncn');
      expect(d.marks.map((m) => m.name), ['D1', 'D2', 'T1']);
      expect(d.marks.first.x, e0);
      expect(d.marks.first.y, n0);
      expect(d.layers.keys, containsAll(['DIREK', 'NOKTA']));
      expect(d.texts.length, 3);
    });

    test('X Y sırası değer aralığından anlaşılır', () {
      final txt = '1 $n0 $e0\n2 ${n0 + 1} ${e0 + 1}\n';
      final d = parseNcn(Uint8List.fromList(utf8.encode(txt)));
      expect(d.marks.first.x, e0);
      expect(d.marks.first.y, n0);
    });

    test('Türkçe karakterli eski kod sayfası', () {
      final d = parseNcn(Uint8List.fromList([...ascii.encode('K'), 0xDD, 0xDE, ...ascii.encode(' $e0 $n0\n')]));
      expect(d.marks.single.name, 'KİŞ');
    });

    test('noktasız dosya anlaşılır hata verir', () {
      expect(() => parseNcn(Uint8List.fromList(utf8.encode('başlık\nbir şey yok\n'))), throwsA(isA<DxfException>()));
    });
  });
}
