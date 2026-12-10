/// Uygulamanın koordinat sistemi katmanı.
///
/// Telefon GPS'i WGS84 enlem/boylam verir; Türkiye'deki projeler (DXF/DWG,
/// TKGM parselleri, aplikasyon) ITRF96 / TUREF 3° dilim TM (Y sağa, X yukarı)
/// ile çizilir. Bütün dönüşümler buradan geçer:
///  - Harita (aşama 3): GPS → TM, ekranda Y/X gösterimi, nokta kaydı
///  - DXF/DWG katmanı (aşama 4): çizim koordinatı (TM) → [fromTm] → harita
///  - TKGM (aşama 5): parsel geometrisi (WGS84/TM) → harita
///
/// ITRF96 ile WGS84 arasındaki fark (< 1 m) telefon GPS doğruluğunun altında
/// kaldığı için datum kaydırması uygulanmaz.
library;

import 'tm_projection.dart';

export 'tm_projection.dart' show LatLon, TmCoord;

/// TM koordinatı + dilim bilgisi.
class TmPoint {
  const TmPoint(this.easting, this.northing, this.zone);

  /// Sağa değer (Y), metre.
  final double easting;

  /// Yukarı değer (X), metre.
  final double northing;

  /// Dilim orta meridyeni (DOM): 27, 30, … 45.
  final int zone;

  @override
  String toString() => 'Y=${easting.toStringAsFixed(3)} X=${northing.toStringAsFixed(3)} DOM=$zone';
}

class Crs {
  Crs._();

  static final Map<int, TmProjection> _cache = {};

  /// Türkiye'deki ITRF96 3° dilim orta meridyenleri.
  static const zones = [27, 30, 33, 36, 39, 42, 45];

  static TmProjection projection(int zone) => _cache.putIfAbsent(zone, () => TmProjection.itrf96(zone));

  /// Boylama göre otomatik DOM.
  static int autoZone(double lon) => TmProjection.zoneFor(lon);

  /// WGS84 → ITRF96 3° TM. [zone] verilmezse boylamdan bulunur.
  static TmPoint toTm(double lat, double lon, {int? zone}) {
    final z = zone ?? autoZone(lon);
    final c = projection(z).forward(lat, lon);
    return TmPoint(c.easting, c.northing, z);
  }

  /// ITRF96 3° TM → WGS84.
  static LatLon fromTm(double easting, double northing, int zone) => projection(zone).inverse(easting, northing);

  /// Çizimlerde Y/X bazen yer değiştirmiş gelir. DXF aşamasında kullanılır:
  /// değer aralığına bakarak (sağa, yukarı) sırasına çevirir.
  static (double easting, double northing) normalize(double a, double b) {
    // Türkiye'de X (kuzey) ~ 3.9e6..4.7e6, Y (doğu) ~ 2e5..8e5.
    bool isNorth(double v) => v > 3.5e6 && v < 4.8e6;
    if (isNorth(a) && !isNorth(b)) return (b, a);
    return (a, b);
  }
}
