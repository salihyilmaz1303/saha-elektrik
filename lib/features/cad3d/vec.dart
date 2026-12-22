/// 3B vektör ve afin dönüşüm.
library;

import 'dart:math' as math;

class V3 {
  const V3(this.x, this.y, this.z);
  static const zero = V3(0, 0, 0);
  static const unitZ = V3(0, 0, 1);
  final double x, y, z;

  V3 operator +(V3 o) => V3(x + o.x, y + o.y, z + o.z);
  V3 operator -(V3 o) => V3(x - o.x, y - o.y, z - o.z);
  V3 operator *(double k) => V3(x * k, y * k, z * k);
  double dot(V3 o) => x * o.x + y * o.y + z * o.z;
  V3 cross(V3 o) => V3(y * o.z - z * o.y, z * o.x - x * o.z, x * o.y - y * o.x);
  double get length2 => dot(this);
  double get length => math.sqrt(length2);
  double distanceTo(V3 o) => (this - o).length;
  bool get isFinite => x.isFinite && y.isFinite && z.isFinite;

  /// Birim vektör; sıfır vektörde [or].
  V3 unit([V3 or = unitZ]) {
    final l = length;
    return l < 1e-300 ? or : this * (1 / l);
  }

  /// Dik bir birim vektör.
  V3 get perpendicular => (x.abs() < 0.9 ? const V3(1, 0, 0) : const V3(0, 1, 0)).cross(this).unit();

  @override
  String toString() => '($x, $y, $z)';
}

/// p' = ex·x + ey·y + ez·z + o
class M3 {
  const M3(this.ex, this.ey, this.ez, this.o);
  static const identity = M3(V3(1, 0, 0), V3(0, 1, 0), V3(0, 0, 1), V3.zero);
  final V3 ex, ey, ez, o;

  static M3 translate(V3 t) => M3(identity.ex, identity.ey, identity.ez, t);

  /// DXF öğe koordinat sistemi (OCS): "arbitrary axis" kuralı.
  static M3 ocs(V3 normal) {
    final n = normal.unit();
    if (n.x == 0 && n.y == 0 && n.z > 0) return identity;
    final ax = (n.x.abs() < 1 / 64 && n.y.abs() < 1 / 64 ? const V3(0, 1, 0) : V3.unitZ).cross(n).unit();
    return M3(ax, n.cross(ax).unit(), n, V3.zero);
  }

  V3 dir(V3 p) => ex * p.x + ey * p.y + ez * p.z;
  V3 call(V3 p) => V3(
    ex.x * p.x + ey.x * p.y + ez.x * p.z + o.x,
    ex.y * p.x + ey.y * p.y + ez.y * p.z + o.y,
    ex.z * p.x + ey.z * p.y + ez.z * p.z + o.z,
  );

  /// Önce [b], sonra bu.
  M3 mul(M3 b) => M3(dir(b.ex), dir(b.ey), dir(b.ez), this(b.o));
}
