/// NetCAD nokta/koordinat dosyası (.ncn) okuyucu.
///
/// NCN düz metindir: her satırda nokta adı ve koordinatlar (NetCAD düzeninde
/// önce Y (doğu), sonra X (kuzey), varsa Z ve kod). Ayırıcı boşluk, sekme,
/// virgül ya da noktalı virgül olabilir. Sıra emin olmak için değer
/// aralığından da denetlenir: ITRF96 3° TM'de doğu 100 000–900 000,
/// kuzey 3 900 000–4 800 000 arasındadır.
///
/// Her nokta haritada küçük bir artı, adıyla bir yazı ve "en yakın" aramada
/// kullanılan bir işaret olur.
library;

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'dxf_parser.dart';

bool _east(double v) => v > 1.0e5 && v < 9.0e5;
bool _north(double v) => v > 3.9e6 && v < 4.8e6;

final _sep = RegExp(r'[\s,;]+');

/// İki değer bir koordinat çiftine benziyor mu (TM ya da enlem/boylam)?
bool _pair(double a, double b) =>
    (_east(a) && _north(b)) ||
    (_north(a) && _east(b)) ||
    (a > 25 && a < 46 && b > 35 && b < 43) ||
    (b > 25 && b < 46 && a > 35 && a < 43);

/// Metin, nokta dosyasına benziyor mu? (İlk satırların çoğu "ad sayı sayı".)
bool looksLikePointText(Uint8List b) {
  if (b.isEmpty) return false;
  final head = b.length > 4096 ? b.sublist(0, 4096) : b;
  if (head.contains(0)) return false; // ikili
  final lines = latin1.decode(head).split(RegExp(r'\r?\n')).where((l) => l.trim().isNotEmpty).take(20).toList();
  if (lines.isEmpty) return false;
  final ok = lines.where((l) => _row(l) != null).length;
  return ok * 2 >= lines.length;
}

CadDrawing parseNcn(Uint8List bytes) {
  if (bytes.take(4096).contains(0)) {
    throw DxfException(
      'Bu NCN dosyası metin değil, okunamadı. NetCAD\'de "Koordinat dosyası (metin)" olarak kaydedin.',
    );
  }
  String text;
  try {
    text = utf8.decode(bytes);
  } on FormatException {
    text = decodeCp1254(bytes);
  }
  final rows = <_Row>[];
  for (final line in const LineSplitter().convert(text)) {
    final r = _row(line);
    if (r != null) rows.add(r);
  }
  if (rows.isEmpty) {
    throw DxfException('Nokta dosyasında koordinatlı nokta bulunamadı (satır biçimi: ad Y X [Z] [kod]).');
  }

  // Sıra: çoğunluk (doğu, kuzey) mu (kuzey, doğu) mu? Belirsizse NetCAD
  // düzeni (Y, X = doğu, kuzey).
  var en = 0, ne = 0;
  for (final r in rows) {
    if (_east(r.a) && _north(r.b)) en++;
    if (_north(r.a) && _east(r.b)) ne++;
  }
  final swap = ne > en;
  // Enlem/boylam dosyasında işaret boyutları dereceye çevrilir.
  final deg = rows.where((r) => r.a.abs() <= 180 && r.b.abs() <= 180).length * 2 > rows.length;
  final u = deg ? 1 / 111320 : 1.0;

  final layers = <String, CadLayer>{};
  final shapes = <CadShape>[];
  final texts = <CadText>[];
  final marks = <CadMark>[];
  const color = 0xFFFFEB3B; // sarı: altlıkta kolay görünür
  for (var i = 0; i < rows.length; i++) {
    final r = rows[i];
    final x = swap ? r.b : r.a, y = swap ? r.a : r.b;
    final layerName = r.code.isEmpty ? 'NOKTA' : r.code;
    final l = layers.putIfAbsent(layerName, () => CadLayer(layerName, color: color));
    l.count++;
    final name = r.name.isEmpty ? '${i + 1}' : r.name;
    marks.add(CadMark(layerName, x, y, name));
    final s = 0.4 * u;
    shapes.add(
      CadShape(layerName, color, Float64List.fromList([x - s, y, x + s, y, x, y, x, y - s, x, y + s]), type: 'POINT'),
    );
    texts.add(CadText(layerName, color, x + 0.5 * u, y + 0.3 * u, 0.8 * u, 0, name, align: 7));
  }
  final d = CadDrawing(version: 'NCN', layers: layers, shapes: shapes, texts: texts, marks: marks);
  d.computeBounds();
  return d;
}

class _Row {
  _Row(this.name, this.a, this.b, this.code);
  final String name, code;
  final double a, b;
}

/// "ad a b [z] [kod]" ya da "a b [z]" satırı.
_Row? _row(String line) {
  final t = line.trim();
  if (t.isEmpty || t.startsWith('#') || t.startsWith('//')) return null;
  final parts = t.split(_sep).where((s) => s.isNotEmpty).toList();
  if (parts.length < 2) return null;
  double? num(String s) => double.tryParse(s);
  var i = 0;
  var name = '';
  // İlk alan sayı değilse ya da ardından iki sayı daha geliyorsa ad kabul et.
  // "Y X Z" (adsız XYZ) satırında ilk iki değer koordinata benzer.
  final n0 = num(parts[0]), n1 = parts.length > 1 ? num(parts[1]) : null, n2 = parts.length > 2 ? num(parts[2]) : null;
  final xyz =
      n0 != null &&
      n1 != null &&
      n2 != null &&
      (parts.length == 3 || num(parts[3]) == null) &&
      _pair(n0, n1) &&
      !_pair(n1, n2);
  if (!xyz && (n0 == null || (parts.length >= 3 && n1 != null && n2 != null))) {
    name = parts[0];
    i = 1;
  }
  if (parts.length < i + 2) return null;
  final a = num(parts[i]), b = num(parts[i + 1]);
  if (a == null || b == null || !a.isFinite || !b.isFinite) return null;
  if (a.abs() > 1e8 || b.abs() > 1e8) return null;
  var code = '';
  for (var k = i + 2; k < parts.length; k++) {
    if (num(parts[k]) == null) {
      code = parts[k];
      break;
    }
  }
  return _Row(name, a, b, code.length > 40 ? code.substring(0, math.min(40, code.length)) : code);
}
