import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_map/flutter_map.dart';

import 'cad_geo.dart';

/// Çizimi haritanın üzerine çizen hızlı katman.
///
/// Binlerce parsel/hat için: çizgiler renge göre birkaç Path'te toplanır ve
/// bir yakınlık düzeyinde bir kez kurulur. Kaydırırken yalnızca taşınır,
/// yakınlaştırırken ölçeklenir; görüntü önbellek alanının dışına çıkınca ya
/// da ölçek 1,6 katı aşınca yeniden kurulur. Ekranda 1 pikselden küçük
/// kalan şekiller atlanır.
class CadDrawingLayer extends StatelessWidget {
  const CadDrawingLayer({
    super.key,
    required this.drawing,
    required this.hidden,
    required this.cache,
    this.selected,
    this.emphasis = 1,
  });
  final GeoDrawing drawing;

  /// Gizli katman sıraları.
  final Set<int> hidden;
  final CadPathCache cache;
  final int? selected;

  /// Çizgi kalınlığı çarpanı.
  final double emphasis;

  @override
  Widget build(BuildContext context) {
    final camera = MapCamera.of(context);
    return MobileLayerTransformer(
      child: CustomPaint(size: camera.size, painter: _CadPainter(drawing, hidden, cache, camera, selected, emphasis)),
    );
  }
}

/// Bir çizimin kurulmuş Path'leri (katman nesnesinde yaşar).
class CadPathCache {
  double _scale = 0; // kurulduğu ölçek (dünya → piksel)
  Rect _region = Rect.zero; // dünya koordinatında kapsadığı alan
  int _hiddenHash = -1;
  // Path'ler bu piksel kökene göre kurulur (float32 hassasiyeti için).
  double _ox = 0, _oy = 0;
  final List<(Color, Path, bool)> _paths = [];

  void invalidate() => _scale = 0;
}

class _CadPainter extends CustomPainter {
  _CadPainter(this.d, this.hidden, this.cache, this.camera, this.selected, this.emphasis);
  final GeoDrawing d;
  final Set<int> hidden;
  final CadPathCache cache;
  final MapCamera camera;
  final int? selected;
  final double emphasis;

  static final _textCache = <String, TextPainter>{};

  @override
  void paint(Canvas canvas, Size size) {
    final scale = camera.crs.scale(camera.zoom);
    final origin = camera.pixelOrigin;
    // Görünen alan (dünya koordinatı). Döndürmede köşeler taşar: köşegen kadar.
    final diag = math.sqrt(size.width * size.width + size.height * size.height);
    final cx = (origin.dx + size.width / 2) / scale, cy = (origin.dy + size.height / 2) / scale;
    final half = diag / 2 / scale;
    final view = Rect.fromLTRB(cx - half, cy - half, cx + half, cy + half);

    final hHash = Object.hashAllUnordered(hidden);
    final rel = cache._scale == 0 ? 0 : scale / cache._scale;
    if (cache._scale == 0 || rel < 0.62 || rel > 1.6 || cache._hiddenHash != hHash || !_contains(cache._region, view)) {
      _rebuild(scale, view.inflate(view.width), hHash);
    }

    final r = scale / cache._scale;
    canvas.save();
    canvas.translate(cache._ox * r - origin.dx, cache._oy * r - origin.dy);
    canvas.scale(r);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;
    for (final (color, path, bold) in cache._paths) {
      paint
        ..color = color
        ..strokeWidth = (bold ? 2.4 : 1.2) * emphasis / r;
      canvas.drawPath(path, paint);
    }
    canvas.restore();

    // Seçili şekil: parlak vurgu.
    final sel = selected;
    if (sel != null && sel >= 0 && sel < d.shapes.length) {
      final s = d.shapes[sel];
      final path = Path();
      for (var i = 0; i < s.length; i++) {
        final x = s.world[2 * i] * scale - origin.dx, y = s.world[2 * i + 1] * scale - origin.dy;
        i == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
      }
      if (s.closed) path.close();
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 9
          ..color = const Color(0x5529E6FF)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
      );
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..color = const Color(0xFF29E6FF),
      );
    }

    _paintTexts(canvas, size, scale, origin, view);
  }

  bool _contains(Rect outer, Rect inner) =>
      outer.left <= inner.left && outer.top <= inner.top && outer.right >= inner.right && outer.bottom >= inner.bottom;

  void _rebuild(double scale, Rect region, int hHash) {
    cache
      .._scale = scale
      .._region = region
      .._hiddenHash = hHash
      .._ox = region.left * scale
      .._oy = region.top * scale
      .._paths.clear();
    final ox = cache._ox, oy = cache._oy;
    final byColor = <(int, bool), Path>{};
    final minPx = 1.0 / scale; // 1 piksel (dünya birimi)
    final step2 = (0.8 / scale) * (0.8 / scale);
    for (final s in d.shapes) {
      if (hidden.contains(s.layer)) continue;
      if (s.maxX < region.left || s.minX > region.right || s.maxY < region.top || s.minY > region.bottom) continue;
      if (s.maxX - s.minX < minPx && s.maxY - s.minY < minPx) continue;
      final bold = equipmentLayer.hasMatch(d.layers[s.layer].name);
      final path = byColor.putIfAbsent((s.color, bold), Path.new);
      final w = s.world;
      final n = s.length;
      var lx = w[0], ly = w[1];
      path.moveTo(lx * scale - ox, ly * scale - oy);
      for (var i = 1; i < n; i++) {
        final x = w[2 * i], y = w[2 * i + 1];
        final dx = x - lx, dy = y - ly;
        if (i < n - 1 && dx * dx + dy * dy < step2) continue; // piksel altı köşe
        path.lineTo(x * scale - ox, y * scale - oy);
        lx = x;
        ly = y;
      }
      if (s.closed) path.close();
    }
    for (final e in byColor.entries) {
      cache._paths.add((visibleColor(e.key.$1), e.value, e.key.$2));
    }
  }

  void _paintTexts(Canvas canvas, Size size, double scale, Offset origin, Rect view) {
    if (d.texts.isEmpty) return;
    var drawn = 0;
    for (final t in d.texts) {
      if (hidden.contains(t.layer)) continue;
      final hPx = t.height * scale;
      if (hPx < 5 || hPx > 400) continue;
      if (!view.contains(Offset(t.x, t.y))) continue;
      if (++drawn > 600) break;
      final tp = _textCache.putIfAbsent('${t.color}|${t.text}', () {
        final p = TextPainter(
          text: TextSpan(
            text: t.text,
            style: TextStyle(
              color: visibleColor(t.color),
              fontSize: 40,
              height: 1.15,
              fontWeight: FontWeight.w500,
              shadows: const [Shadow(color: Color(0xCC000000), blurRadius: 6)],
            ),
          ),
          textDirection: ui.TextDirection.ltr,
        )..layout();
        return p;
      });
      if (_textCache.length > 3000) _textCache.clear();
      // CAD yazı yüksekliği ≈ büyük harf yüksekliği ≈ 0,7 × font boyu.
      final k = hPx / (40 * 0.7);
      final col = (t.align - 1) % 3, row = (t.align - 1) ~/ 3;
      final baseline = tp.computeDistanceToActualBaseline(TextBaseline.alphabetic);
      final dx = -tp.width * col / 2;
      final dy = switch (row) {
        0 => -(baseline - 40 * 0.7), // üst
        1 => -(baseline - 40 * 0.35), // orta
        _ => -baseline, // alt (taban çizgisi)
      };
      canvas.save();
      canvas.translate(t.x * scale - origin.dx, t.y * scale - origin.dy);
      canvas.rotate(-t.rotation * math.pi / 180);
      canvas.scale(k);
      tp.paint(canvas, Offset(dx, dy));
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant _CadPainter old) => true;
}

/// Koyu renkleri (ör. gri, lacivert) uydu ve koyu altlık üstünde
/// seçilebilsin diye açar; tonu korur.
Color visibleColor(int argb) {
  final c = Color(argb);
  final l = c.computeLuminance();
  if (l >= 0.18) return c;
  final t = (0.18 - l) / 0.18 * 0.7; // en fazla %70 beyaza karıştır
  return Color.lerp(c, const Color(0xFFFFFFFF), t)!;
}

/// Haritaya dokunulan yerdeki şekli bulur: önce çizgiye yakın olan
/// (12 piksel), yoksa içinde kalınan en küçük kapalı şekil (parsel).
int? hitTestShape(GeoDrawing d, Set<int> hidden, double wx, double wy, double scale) {
  final tol = 12 / scale;
  int? best;
  var bestD = tol;
  int? inside;
  var insideArea = double.infinity;
  for (var k = 0; k < d.shapes.length; k++) {
    final s = d.shapes[k];
    if (hidden.contains(s.layer)) continue;
    if (wx < s.minX - tol || wx > s.maxX + tol || wy < s.minY - tol || wy > s.maxY + tol) continue;
    final w = s.world;
    final n = s.length;
    for (var i = 1; i < n + (s.closed ? 1 : 0); i++) {
      final j = i % n;
      final dd = _segDist(wx, wy, w[2 * i - 2], w[2 * i - 1], w[2 * j], w[2 * j + 1]);
      if (dd < bestD) {
        bestD = dd;
        best = k;
      }
    }
    if (s.closed && n >= 3) {
      final area = (s.maxX - s.minX) * (s.maxY - s.minY);
      if (area < insideArea && _inPoly(wx, wy, w)) {
        insideArea = area;
        inside = k;
      }
    }
  }
  return best ?? inside;
}

double _segDist(double px, double py, double x1, double y1, double x2, double y2) {
  final dx = x2 - x1, dy = y2 - y1;
  final l2 = dx * dx + dy * dy;
  var t = l2 == 0 ? 0.0 : ((px - x1) * dx + (py - y1) * dy) / l2;
  t = t.clamp(0.0, 1.0);
  final qx = x1 + t * dx - px, qy = y1 + t * dy - py;
  return math.sqrt(qx * qx + qy * qy);
}

bool _inPoly(double x, double y, List<double> w) {
  var c = false;
  final n = w.length ~/ 2;
  for (var i = 0, j = n - 1; i < n; j = i++) {
    final xi = w[2 * i], yi = w[2 * i + 1], xj = w[2 * j], yj = w[2 * j + 1];
    if ((yi > y) != (yj > y) && x < (xj - xi) * (y - yi) / (yj - yi) + xi) c = !c;
  }
  return c;
}
