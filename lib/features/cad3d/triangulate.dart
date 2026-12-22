/// Delikli çokgen üçgenleme (kulak kesme, delikler köprüyle dış halkaya
/// bağlanır). Köşeler (x, y) çiftleri halinde verilir.
library;

/// [rings]: ilk halka dış sınır, diğerleri delik. Dönen sıralar, halkaların
/// uç uca eklenmiş köşe listesine aittir (üçer üçer).
List<int> triangulate(List<List<double>> rings) {
  final xs = <double>[], ys = <double>[];
  final loops = <List<int>>[];
  for (final r in rings) {
    final idx = <int>[];
    for (var i = 0; i + 1 < r.length; i += 2) {
      idx.add(xs.length);
      xs.add(r[i]);
      ys.add(r[i + 1]);
    }
    loops.add(idx);
  }
  if (loops.isEmpty || loops.first.length < 3) return const [];

  double area(List<int> p) {
    var a = 0.0;
    for (var i = 0, j = p.length - 1; i < p.length; j = i++) {
      a += (xs[p[j]] - xs[p[i]]) * (ys[p[j]] + ys[p[i]]);
    }
    return a / 2;
  }

  double cross(int a, int b, int c) => (xs[b] - xs[a]) * (ys[c] - ys[a]) - (ys[b] - ys[a]) * (xs[c] - xs[a]);
  bool same(int a, int b) => xs[a] == xs[b] && ys[a] == ys[b];

  var poly = [...loops.first];
  if (area(poly) < 0) poly = poly.reversed.toList();

  // Delikleri sağdan sola köprüle (D. Eberly).
  final holes = [
    for (final h in loops.skip(1))
      if (h.length >= 3) area(h) > 0 ? h.reversed.toList() : [...h],
  ];
  double maxX(List<int> h) => h.fold(double.negativeInfinity, (m, i) => xs[i] > m ? xs[i] : m);
  holes.sort((a, b) => maxX(b).compareTo(maxX(a)));
  for (final h in holes) {
    var m = 0;
    for (var i = 1; i < h.length; i++) {
      if (xs[h[i]] > xs[h[m]]) m = i;
    }
    final hx = xs[h[m]], hy = ys[h[m]];
    // Delik ucundan +x yönünde ilk kesilen kenar.
    var best = double.infinity;
    var at = -1;
    for (var i = 0; i < poly.length; i++) {
      final a = poly[i], b = poly[(i + 1) % poly.length];
      final ya = ys[a], yb = ys[b];
      if ((ya > hy) == (yb > hy) && ya != hy && yb != hy) continue;
      if (ya == yb) continue;
      final t = (hy - ya) / (yb - ya);
      if (t < 0 || t > 1) continue;
      final x = xs[a] + t * (xs[b] - xs[a]);
      if (x >= hx && x < best) {
        best = x;
        at = xs[a] > xs[b] ? i : (i + 1) % poly.length;
      }
    }
    if (at < 0) continue; // dış sınırın dışında: yok say
    // Üçgenin (delik ucu, kesişme, kenar ucu) içindeki girintili köşe daha yakınsa o.
    final p = poly[at];
    final px = xs[p], py = ys[p];
    var bestTan = double.infinity;
    var pick = at;
    for (var i = 0; i < poly.length; i++) {
      final q = poly[i];
      final x = xs[q], y = ys[q];
      if (x < hx || (x == px && y == py)) continue;
      if (!_inTri(hx, hy, best, hy, px, py, x, y)) continue;
      final prev = poly[(i - 1 + poly.length) % poly.length], next = poly[(i + 1) % poly.length];
      if (cross(prev, q, next) > 0) continue; // dışbükey köşe engel olmaz
      final tan = (y - hy).abs() / (x - hx + 1e-300);
      if (tan < bestTan) {
        bestTan = tan;
        pick = i;
      }
    }
    poly = [...poly.sublist(0, pick + 1), ...h.sublist(m), ...h.sublist(0, m + 1), ...poly.sublist(pick)];
  }

  // Kulak kesme (bağlı liste).
  final n = poly.length;
  final next = List<int>.generate(n, (i) => (i + 1) % n);
  final prev = List<int>.generate(n, (i) => (i - 1 + n) % n);
  final out = <int>[];
  var left = n;
  var i = 0;
  var stuck = 0;
  // Girintili köşeler: yalnız bunlar kulağın içinde kalabilir.
  bool reflex(int k) => cross(poly[prev[k]], poly[k], poly[next[k]]) <= 0;
  while (left > 3) {
    final a = poly[prev[i]], b = poly[i], c = poly[next[i]];
    final cr = cross(a, b, c);
    var ear = cr > 0;
    if (ear) {
      for (var k = next[next[i]]; k != prev[i]; k = next[k]) {
        final q = poly[k];
        if (same(q, a) || same(q, b) || same(q, c) || !reflex(k)) continue;
        if (_inTri(xs[a], ys[a], xs[b], ys[b], xs[c], ys[c], xs[q], ys[q])) {
          ear = false;
          break;
        }
      }
    }
    if (ear || cr == 0 || stuck > left) {
      // Sıfır alanlı köşe üçgen üretmeden atılır; takılırsa en iyi çaba.
      if (cr > 0 || (stuck > left && cr != 0)) out.addAll([a, b, c]);
      next[prev[i]] = next[i];
      prev[next[i]] = prev[i];
      left--;
      stuck = 0;
      i = next[i];
    } else {
      stuck++;
      i = next[i];
    }
  }
  final a = poly[prev[i]], b = poly[i], c = poly[next[i]];
  if (cross(a, b, c) != 0) out.addAll([a, b, c]);
  return out;
}

bool _inTri(double ax, double ay, double bx, double by, double cx, double cy, double px, double py) {
  final d1 = (bx - ax) * (py - ay) - (by - ay) * (px - ax);
  final d2 = (cx - bx) * (py - by) - (cy - by) * (px - bx);
  final d3 = (ax - cx) * (py - cy) - (ay - cy) * (px - cx);
  final neg = d1 < 0 || d2 < 0 || d3 < 0, pos = d1 > 0 || d2 > 0 || d3 > 0;
  return !(neg && pos);
}
