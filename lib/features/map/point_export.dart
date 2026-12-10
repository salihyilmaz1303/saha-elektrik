import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'point_models.dart';

/// Nokta dışa aktarma biçimleri.
enum ExportFormat { csv, kml, dxf }

extension ExportFormatX on ExportFormat {
  String get label => switch (this) {
    ExportFormat.csv => 'CSV (Excel / NetCAD)',
    ExportFormat.kml => 'KML (Google Earth)',
    ExportFormat.dxf => 'DXF (AutoCAD / NetCAD, ITRF96 Y-X)',
  };
  String get ext => name;
  String get mime => switch (this) {
    ExportFormat.csv => 'text/csv',
    ExportFormat.kml => 'application/vnd.google-earth.kml+xml',
    ExportFormat.dxf => 'application/dxf',
  };
}

String _f(double? v, int d) => v == null ? '' : v.toStringAsFixed(d);

/// Noktalar → CSV (noktalı virgül ayraçlı, Türkçe Excel'de doğrudan açılır).
/// Ondalık ayraç nokta: CAD/NetCAD içe aktarmada sorun çıkarmaz.
String pointsToCsv(List<GeoPoint> pts) {
  String q(String s) => s.contains(RegExp('[;"\n]')) ? '"${s.replaceAll('"', '""')}"' : s;
  final b = StringBuffer('﻿Ad;Tür;Y (Sağa);X (Yukarı);Z;DOM;Enlem;Boylam;Doğruluk (m);Tarih;Açıklama\r\n');
  for (final pt in pts) {
    final t = pt.tm;
    b.write(
      [
        q(pt.name),
        pt.kind.label,
        _f(t.easting, 3),
        _f(t.northing, 3),
        _f(pt.alt, 2),
        t.zone,
        _f(pt.lat, 8),
        _f(pt.lon, 8),
        _f(pt.accuracy, 1),
        pt.createdAt.toIso8601String().substring(0, 19).replaceFirst('T', ' '),
        q(pt.note),
      ].join(';'),
    );
    b.write('\r\n');
  }
  return b.toString();
}

String _x(String s) =>
    s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;');

/// Noktalar → KML.
String pointsToKml(List<GeoPoint> pts, {String name = 'Saha noktaları'}) {
  final b = StringBuffer()
    ..writeln('<?xml version="1.0" encoding="UTF-8"?>')
    ..writeln('<kml xmlns="http://www.opengis.net/kml/2.2"><Document>')
    ..writeln('<name>${_x(name)}</name>');
  for (final pt in pts) {
    final t = pt.tm;
    final desc = [
      'Tür: ${pt.kind.label}',
      'Y: ${_f(t.easting, 3)}  X: ${_f(t.northing, 3)}  DOM: ${t.zone}',
      if (pt.alt != null) 'Z: ${_f(pt.alt, 2)} m',
      if (pt.accuracy != null) 'Doğruluk: ±${_f(pt.accuracy, 1)} m',
      if (pt.note.isNotEmpty) pt.note,
    ].join('\n');
    b
      ..writeln('<Placemark><name>${_x(pt.name)}</name>')
      ..writeln('<description>${_x(desc)}</description>')
      ..writeln('<Point><coordinates>${_f(pt.lon, 8)},${_f(pt.lat, 8)},${_f(pt.alt ?? 0, 2)}</coordinates></Point>')
      ..writeln('</Placemark>');
  }
  b.writeln('</Document></kml>');
  return b.toString();
}

/// Noktalar → DXF (AutoCAD R12 ASCII; tüm CAD yazılımları açar).
/// Koordinatlar ITRF96 3° TM: X ekseni = Y (sağa), Y ekseni = X (yukarı).
/// Her nokta için POINT + ad yazısı; türüne göre ayrı katman.
String pointsToDxf(List<GeoPoint> pts, {double textHeight = 1.0}) {
  final b = StringBuffer();
  void g(int code, Object v) => b
    ..write(code)
    ..write('\r\n')
    ..write(v)
    ..write('\r\n');
  String layer(GeoPoint pt) => 'NOKTA_${pt.kind.name.toUpperCase()}';
  String txt(String s) => s.replaceAll(RegExp('[\r\n]'), ' ');

  g(0, 'SECTION');
  g(2, 'HEADER');
  g(9, r'$ACADVER');
  g(1, 'AC1009');
  g(9, r'$DWGCODEPAGE');
  g(3, 'ANSI_1254');
  g(9, r'$INSUNITS');
  g(70, 6);
  g(0, 'ENDSEC');

  final layers = {for (final pt in pts) layer(pt)};
  g(0, 'SECTION');
  g(2, 'TABLES');
  g(0, 'TABLE');
  g(2, 'LAYER');
  g(70, layers.length + 1);
  var color = 1;
  for (final l in [...layers, 'NOKTA_ADI']) {
    g(0, 'LAYER');
    g(2, l);
    g(70, 0);
    g(62, l == 'NOKTA_ADI' ? 7 : (color++ % 6) + 1);
    g(6, 'CONTINUOUS');
  }
  g(0, 'ENDTAB');
  g(0, 'ENDSEC');

  g(0, 'SECTION');
  g(2, 'ENTITIES');
  for (final pt in pts) {
    final t = pt.tm;
    final z = pt.alt ?? 0;
    g(0, 'POINT');
    g(8, layer(pt));
    g(10, _f(t.easting, 3));
    g(20, _f(t.northing, 3));
    g(30, _f(z, 3));
    g(0, 'TEXT');
    g(8, 'NOKTA_ADI');
    g(10, _f(t.easting + textHeight * 0.6, 3));
    g(20, _f(t.northing + textHeight * 0.6, 3));
    g(30, _f(z, 3));
    g(40, textHeight);
    g(1, txt(pt.name));
  }
  g(0, 'ENDSEC');
  g(0, 'EOF');
  return b.toString();
}

/// Dosyayı oluşturup Android paylaş menüsünü açar (Drive, WhatsApp, e-posta…).
Future<void> sharePoints(List<GeoPoint> pts, ExportFormat format, {String baseName = 'noktalar'}) async {
  final content = switch (format) {
    ExportFormat.csv => pointsToCsv(pts),
    ExportFormat.kml => pointsToKml(pts, name: baseName),
    ExportFormat.dxf => pointsToDxf(pts),
  };
  final dir = await getTemporaryDirectory();
  final stamp = DateTime.now().toIso8601String().substring(0, 16).replaceAll(RegExp('[:T-]'), '');
  final safe = baseName.replaceAll(RegExp(r'[^\w\-ğüşöçıİĞÜŞÖÇ]+'), '_');
  final file = File(p.join(dir.path, '${safe}_$stamp.${format.ext}'));
  if (format == ExportFormat.dxf) {
    await file.writeAsBytes(encodeCp1254(content));
  } else {
    await file.writeAsString(content);
  }
  await SharePlus.instance.share(
    ShareParams(
      files: [XFile(file.path, mimeType: format.mime)],
      subject: '$baseName (${pts.length} nokta)',
    ),
  );
}

/// DXF R12 metni Windows-1254 (Türkçe) kod sayfasına çevirir.
List<int> encodeCp1254(String s) {
  const map = {'ğ': 0xF0, 'Ğ': 0xD0, 'ı': 0xFD, 'İ': 0xDD, 'ş': 0xFE, 'Ş': 0xDE};
  final out = <int>[];
  for (final r in s.runes) {
    final ch = String.fromCharCode(r);
    final m = map[ch];
    if (m != null) {
      out.add(m);
    } else if (r < 256) {
      out.add(r); // ü, ö, ç, Ü, Ö, Ç Latin-1 ile aynı
    } else {
      out.add(0x3F);
    }
  }
  return out;
}
