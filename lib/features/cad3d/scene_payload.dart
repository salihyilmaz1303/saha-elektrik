/// Sahneyi görüntüleyici sayfasına (assets/viewer3d.html) aktarır.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'scene3d.dart';

/// Sayfadaki yer tutucu.
const viewerDataSlot = '/*SAHA_DATA*/null';

/// Görüntüleyici sayfasını sahne verisiyle doldurur. Köşeler ikili (base64)
/// gömülür; sayfa internet ve başka dosya istemez.
///
/// İkili yerleşim: üçgen konumları (f32×3), üçgen renkleri (RGBA), çizgi
/// konumları, çizgi renkleri; hepsi katman sırasıyla.
String buildViewerHtml(String template, Scene3D s, {required String title, Set<String> hidden = const {}}) {
  final layers = s.layers.values.toList()..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  final bin = BytesBuilder(copy: false);
  for (final l in layers) {
    bin.add(Uint8List.sublistView(l.tris.positions));
  }
  for (final l in layers) {
    bin.add(Uint8List.sublistView(l.tris.colors));
  }
  for (final l in layers) {
    bin.add(Uint8List.sublistView(l.lines.positions));
  }
  for (final l in layers) {
    bin.add(Uint8List.sublistView(l.lines.colors));
  }
  final o = s.origin!;
  List<double> v(double x, double y, double z) => [x, y, z];
  final data = {
    'title': title,
    'origin': v(o.x, o.y, o.z),
    'is3d': s.is3d,
    'truncated': s.truncated,
    'skipped': s.skipped,
    'openFaces': s.openFaces,
    'layers': [
      for (final l in layers)
        {
          'name': l.name,
          'color': l.color & 0xFFFFFF,
          'on': !l.off && !hidden.contains(l.name),
          'tris': l.tris.count,
          'lines': l.lines.count,
          'texts': [
            for (final t in l.texts.take(20000))
              [
                t.text,
                t.color & 0xFFFFFF,
                ...v(t.pos.x - o.x, t.pos.y - o.y, t.pos.z - o.z),
                ...v(t.right.x, t.right.y, t.right.z),
                ...v(t.up.x, t.up.y, t.up.z),
                t.align,
              ],
          ],
        },
    ],
    'bin': base64Encode(bin.takeBytes()),
  };
  // "</script>" gibi yazılar sayfayı bozmasın.
  final json = jsonEncode(data).replaceAll('<', r'\u003c');
  final at = template.indexOf(viewerDataSlot);
  return template.replaceRange(at, at + viewerDataSlot.length, json);
}
