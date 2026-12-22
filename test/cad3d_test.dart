import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:saha_elektrik/features/cad/dxf_parser.dart';
import 'package:saha_elektrik/features/cad3d/acis.dart';
import 'package:saha_elektrik/features/cad3d/mesh_files.dart';
import 'package:saha_elektrik/features/cad3d/scene3d.dart';
import 'package:saha_elektrik/features/cad3d/scene_payload.dart';
import 'package:saha_elektrik/features/cad3d/scene_reader.dart';
import 'package:saha_elektrik/features/cad3d/triangulate.dart';
import 'package:saha_elektrik/features/cad3d/vec.dart';

import 'cad_test.dart' show dxf;

Scene3D scene(List<Object> entities, {List<Object> blocks = const []}) => readScene(
  utf8.encode(
    dxf([
      0, 'SECTION', 2, 'BLOCKS', ...blocks, 0, 'ENDSEC', //
      0, 'SECTION', 2, 'ENTITIES', ...entities, 0, 'ENDSEC', 0, 'EOF',
    ]),
  ),
);

double triArea(List<V3> t) {
  var a = 0.0;
  for (var i = 0; i < t.length; i += 3) {
    a += (t[i + 1] - t[i]).cross(t[i + 2] - t[i]).length / 2;
  }
  return a;
}

List<V3> tris(Scene3D s) => [
  for (final l in s.layers.values)
    for (var i = 0; i < l.tris.count; i++)
      V3(l.tris.positions[3 * i], l.tris.positions[3 * i + 1], l.tris.positions[3 * i + 2]) + s.origin!,
];

(V3, V3) box(List<V3> p) => (
  V3(p.map((e) => e.x).reduce(math.min), p.map((e) => e.y).reduce(math.min), p.map((e) => e.z).reduce(math.min)),
  V3(p.map((e) => e.x).reduce(math.max), p.map((e) => e.y).reduce(math.max), p.map((e) => e.z).reduce(math.max)),
);

void expectV(V3 a, double x, double y, double z, [double tol = 1e-4]) {
  expect(a.x, closeTo(x, tol));
  expect(a.y, closeTo(y, tol));
  expect(a.z, closeTo(z, tol));
}

/// Yarıçap 2, yükseklik 5 silindirin yan yüzü (iki tam çember, dikişsiz).
const cylinderSat = r'''400 0 1 0
16 Autodesk AutoCAD 11 ACIS 4.0 NT 24 Mon Dec  7 20:14:21 2020
1 9.9999999999999995e-07 1e-10
body $-1 $1 $-1 $2 #
lump $-1 $-1 $3 $0 #
transform $-1 1 0 0 0 1 0 0 0 1 10 0 0 1 no_rotate no_reflect no_shear #
shell $-1 $-1 $-1 $4 $-1 $1 #
face $-1 $-1 $5 $3 $-1 $6 forward single #
loop $-1 $7 $8 $4 #
cone-surface $-1 0 0 0 0 0 1 2 0 0 1 I I 0 1 2 forward I I I I #
loop $-1 $-1 $9 $4 #
coedge $-1 $8 $8 $-1 $10 forward $5 $-1 #
coedge $-1 $9 $9 $-1 $11 reversed $7 $-1 #
edge $-1 $12 $12 $8 $14 forward #
edge $-1 $13 $13 $9 $15 forward #
vertex $-1 $10 $16 #
vertex $-1 $11 $17 #
ellipse-curve $-1 0 0 0 0 0 1 2 0 0 1 I I #
ellipse-curve $-1 0 0 5 0 0 1 2 0 0 1 I I #
point $-1 2 0 0 #
point $-1 2 0 5 #
End-of-ACIS-data
''';

void main() {
  test('üçgenleme: delikli ve girintili çokgen alanı korunur', () {
    final rings = [
      [0.0, 0.0, 10.0, 0.0, 10.0, 10.0, 5.0, 4.0, 0.0, 10.0],
      [1.0, 1.0, 1.0, 2.0, 2.0, 2.0, 2.0, 1.0],
      [7.0, 1.0, 8.0, 1.0, 8.0, 3.0, 7.0, 3.0],
    ];
    final f = [for (final r in rings) ...r];
    final t = triangulate(rings);
    var a = 0.0;
    for (var i = 0; i < t.length; i += 3) {
      double x(int k) => f[2 * t[i + k]];
      double y(int k) => f[2 * t[i + k] + 1];
      a += ((x(1) - x(0)) * (y(2) - y(0)) - (x(2) - x(0)) * (y(1) - y(0))) / 2;
    }
    expect(a, closeTo(100 - 30 - 1 - 2, 1e-9));
  });

  group('DXF → sahne', () {
    test('kalınlıklı kapalı çizgi duvar olur', () {
      final s = scene([
        0, 'LWPOLYLINE', 8, 'DUVAR', 90, 4, 70, 1, 38, 3.0, 39, 2.5, //
        10, 0, 20, 0, 10, 6, 20, 0, 10, 6, 20, 4, 10, 0, 20, 4,
      ]);
      expect(s.triangleCount, 8);
      expect(triArea(tris(s)), closeTo(2 * (6 + 4) * 2.5, 1e-4));
      final (lo, hi) = box(tris(s));
      expectV(lo, 0, 0, 3);
      expectV(hi, 6, 4, 5.5);
      expect(s.is3d, isTrue);
    });

    test('blok: z ölçeği, taban noktası, dönüş ve yan duran OCS', () {
      const blk = [
        0, 'BLOCK', 8, '0', 2, 'B', 10, 1.0, 20, 0.0, 30, 0.0, //
        0, '3DFACE', 8, '0', 10, 1, 20, 0, 30, 0, 11, 2, 21, 0, 31, 0, 12, 2, 22, 0, 32, 1, 13, 1, 23, 0, 33, 1,
        0, 'ENDBLK',
      ];
      var s = scene([0, 'INSERT', 8, 'P', 2, 'B', 10, 5, 20, 6, 30, 7, 41, 2, 42, 2, 43, 3, 50, 90], blocks: blk);
      var (lo, hi) = box(tris(s));
      expectV(lo, 5, 6, 7);
      expectV(hi, 5, 8, 10);
      expect(s.layers.keys, ['P']);
      // Normal -y: OCS x = +x, y = +z.
      s = scene([0, 'CIRCLE', 8, 'P', 10, 1, 20, 2, 30, 3, 40, 1, 39, 1, 210, 0, 220, -1, 230, 0]);
      (lo, hi) = box(tris(s));
      expectV(lo, 0, -4, 1);
      expectV(hi, 2, -3, 3);
    });

    test('çokyüzlü (polyface) ve ağ (mesh)', () {
      List<Object> v(num x, num y, num z, int f) => [0, 'VERTEX', 8, 'A', 10, x, 20, y, 30, z, 70, f];
      final pf = scene([
        0, 'POLYLINE', 8, 'A', 70, 64, //
        ...v(0, 0, 0, 192), ...v(1, 0, 0, 192), ...v(1, 1, 0, 192), ...v(0, 1, 2, 192),
        0, 'VERTEX', 8, 'A', 10, 0, 20, 0, 30, 0, 70, 128, 71, 1, 72, 2, 73, 3, 74, -4,
        0, 'SEQEND',
      ]);
      expect(pf.triangleCount, 2);
      expect(pf.lineCount, 3); // eksi sıralı kenar gizli
      final mesh = scene([
        0, 'POLYLINE', 8, 'A', 70, 16, 71, 2, 72, 2, //
        ...v(0, 0, 0, 64), ...v(1, 0, 0, 64), ...v(0, 1, 1, 64), ...v(1, 1, 1, 64),
        0, 'SEQEND',
      ]);
      expect(triArea(tris(mesh)), closeTo(math.sqrt2, 1e-5));
    });

    test('okunamayan mimari nesne sayılır; düz çizim 3B sayılmaz', () {
      final s = scene([0, 'AEC_WALL', 8, '0', 0, 'LINE', 8, '0', 10, 0, 20, 0, 11, 1, 21, 1]);
      expect(s.skipped, {'AEC_WALL': 1});
      expect(s.is3d, isFalse);
    });

    test('2B okuyucu 3B öğeyi işaretler', () {
      CadDrawing d(List<Object> e) => parseDxf(dxf([0, 'SECTION', 2, 'ENTITIES', ...e, 0, 'ENDSEC', 0, 'EOF']));
      expect(d([0, 'LINE', 8, '0', 10, 0, 20, 0, 11, 1, 21, 1]).has3d, isFalse);
      expect(d([0, 'LINE', 8, '0', 39, 3, 10, 0, 20, 0, 11, 1, 21, 1]).has3d, isTrue);
    });
  });

  group('ACIS katıları', () {
    // ezdxf ile üretilmiş 4 × 3 × 2 kutu, köşesi (10, 20, 5).
    for (final v in ['R2000', 'R2018']) {
      test('$v kutu (${v == 'R2000' ? 'şifreli SAT' : 'ayrı bölümde SAB'})', () {
        final s = readScene(File('test/data/kutu_$v.dxf').readAsBytesSync());
        expect(s.triangleCount, 12);
        expect(s.lineCount, 12);
        expect(s.openFaces, 0);
        expect(triArea(tris(s)), closeTo(2 * (12 + 8 + 6), 1e-4));
        final (lo, hi) = box(tris(s));
        expectV(lo, 10, 20, 5);
        expectV(hi, 14, 23, 7);
      });
    }

    test('silindir yüzeyi', () {
      final m = parseAcis(latin1.encode(cylinderSat));
      expect(m.openFaces, 0);
      expect(m.edges.length, 2);
      expect(triArea(m.triangles), closeTo(2 * math.pi * 2 * 5, 0.3));
      for (final p in m.triangles) {
        final d = p - const V3(10, 0, 0);
        expect(math.sqrt(d.x * d.x + d.y * d.y), closeTo(2, 1e-6));
      }
    });

    test('tam küre', () {
      const sat =
          '400 0 1 0\n1 a 1 b 1 c\n1 1e-06 1e-10\n'
          'body \$-1 \$1 \$-1 \$-1 #\nlump \$-1 \$-1 \$2 \$0 #\nshell \$-1 \$-1 \$-1 \$3 \$-1 \$1 #\n'
          'face \$-1 \$-1 \$-1 \$2 \$-1 \$4 forward single #\n'
          'sphere-surface \$-1 1 2 3 5 1 0 0 0 0 1 forward_v I I I I #\nEnd-of-ACIS-data\n';
      expect(triArea(parseAcis(latin1.encode(sat)).triangles), closeTo(4 * math.pi * 25, 4));
    });

    test('bozuk veri çizimi düşürmez', () {
      final s = scene([0, '3DSOLID', 8, '0', 1, 'xyz', 0, 'LINE', 8, '0', 10, 0, 20, 0, 11, 1, 21, 1]);
      expect(s.skipped, {'3DSOLID': 1});
    });
  });

  test('sahadwg akışında bayt dizisi (ACIS) okunur', () {
    final b = BytesBuilder()..add(ascii.encode('SAHADWG1'));
    void rec(int code, int kind, List<int> body, {bool len = true}) {
      b.add((ByteData(2)..setUint16(0, code, Endian.little)).buffer.asUint8List());
      b.addByte(kind);
      if (len) b.add((ByteData(4)..setUint32(0, body.length, Endian.little)).buffer.asUint8List());
      b.add(body);
    }

    for (final (c, v) in [(0, 'SECTION'), (2, 'ENTITIES'), (0, '3DSOLID'), (8, 'K')]) {
      rec(c, 0, utf8.encode(v));
    }
    rec(310, 3, latin1.encode(cylinderSat));
    rec(0, 0, utf8.encode('EOF'));
    b.add([0xFF, 0xFF]);
    final s = readScene(b.toBytes());
    expect(s.layers['K']!.tris.count, greaterThan(100));
  });

  test('STL (ikili, metin) ve OBJ', () {
    final stl = ByteData(84 + 50)..setUint32(80, 1, Endian.little);
    [0, 0, 0, 3, 0, 0, 0, 4, 0].asMap().forEach((i, v) => stl.setFloat32(96 + 4 * i, v.toDouble(), Endian.little));
    expect(triArea(tris(readStl(stl.buffer.asUint8List()))), closeTo(6, 1e-6));
    const text =
        'solid a\nfacet normal 0 0 1\nouter loop\nvertex 0 0 0\nvertex 3 0 0\nvertex 0 4 0\nendloop\nendfacet\n';
    expect(triArea(tris(readStl(ascii.encode(text)))), closeTo(6, 1e-6));
    final o = readObj(ascii.encode('o Bina\nv 0 0 0\nv 2 0 0\nv 2 0 2\nv 0 0 2\nf 1/1 2/2 3/3 -1\n'));
    expect(o.layers.keys, ['Bina']);
    expect(triArea(tris(o)), closeTo(4, 1e-6));
    expect(o.lineCount, 4);
    expect(() => readObj(ascii.encode('bos')), throwsA(isA<DxfException>()));
  });

  test('görüntüleyici sayfası: veri gömülür, yazı sayfayı bozamaz', () {
    final s = scene([
      0, 'TEXT', 8, 'K', 10, 0, 20, 0, 30, 1, 40, 1, 1, '</script><b>', //
      0, 'LINE', 8, 'G', 10, 0, 20, 0, 11, 1, 21, 1,
    ]);
    final t = File('assets/viewer3d.html').readAsStringSync();
    expect(viewerDataSlot.allMatches(t).length, 1);
    final html = buildViewerHtml(t, s, title: 'x', hidden: {'G'});
    expect('</script>'.allMatches(html).length, 1);
    final json = RegExp(r'const D=(.*);\n').firstMatch(html)![1]!;
    final d = jsonDecode(json) as Map;
    expect([for (final l in d['layers'] as List) (l['name'], l['on'])], [('G', false), ('K', true)]);
    expect(base64Decode(d['bin'] as String).length, 2 * 16);
  });
}
