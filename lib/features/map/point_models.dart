import '../../core/geo/crs.dart';

/// Nokta türleri (saha işine göre). Haritada renk ve ikon farkı için.
enum PointKind { nokta, direk, trafo, pano, menhol, kofre, diger }

extension PointKindX on PointKind {
  String get label => switch (this) {
    PointKind.nokta => 'Nokta',
    PointKind.direk => 'Direk',
    PointKind.trafo => 'Trafo',
    PointKind.pano => 'Pano / Dağıtım kutusu',
    PointKind.menhol => 'Menhol',
    PointKind.kofre => 'Kofre',
    PointKind.diger => 'Diğer',
  };

  /// Otomatik ad öneki.
  String get prefix => switch (this) {
    PointKind.nokta => 'N',
    PointKind.direk => 'D',
    PointKind.trafo => 'TR',
    PointKind.pano => 'P',
    PointKind.menhol => 'M',
    PointKind.kofre => 'K',
    PointKind.diger => 'X',
  };

  static PointKind parse(String? s) => PointKind.values.firstWhere((k) => k.name == s, orElse: () => PointKind.nokta);
}

DateTime? _dt(Object? v) => v == null ? null : DateTime.fromMillisecondsSinceEpoch(v as int);

/// Haritada alınan nokta. Koordinat WGS84 olarak saklanır; ITRF96 3° TM
/// karşılığı da kayıt anında hesaplanıp yazılır (DOM ile birlikte).
class GeoPoint {
  GeoPoint({
    this.id,
    this.projectId,
    required this.name,
    required this.lat,
    required this.lon,
    this.alt,
    this.accuracy,
    this.kind = PointKind.nokta,
    this.note = '',
    int? tmZone,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) : tmZone = tmZone ?? Crs.autoZone(lon),
       createdAt = createdAt ?? DateTime.now(),
       updatedAt = updatedAt ?? DateTime.now();

  int? id;
  int? projectId;
  String name;
  double lat, lon;

  /// Deniz seviyesinden yükseklik (m), GPS'ten.
  double? alt;

  /// Yatay doğruluk (m, ~%68).
  double? accuracy;
  PointKind kind;
  String note;
  int tmZone;
  DateTime createdAt, updatedAt;

  TmPoint get tm => Crs.toTm(lat, lon, zone: tmZone);

  Map<String, Object?> toMap() {
    final t = tm;
    return {
      if (id != null) 'id': id,
      'project_id': projectId,
      'name': name,
      'lat': lat,
      'lon': lon,
      'alt': alt,
      'accuracy': accuracy,
      'easting': t.easting,
      'northing': t.northing,
      'tm_zone': tmZone,
      'kind': kind.name,
      'note': note,
      'created_at': createdAt.millisecondsSinceEpoch,
      'updated_at': updatedAt.millisecondsSinceEpoch,
    };
  }

  static GeoPoint fromMap(Map<String, Object?> m) => GeoPoint(
    id: m['id'] as int?,
    projectId: m['project_id'] as int?,
    name: m['name'] as String,
    lat: (m['lat'] as num).toDouble(),
    lon: (m['lon'] as num).toDouble(),
    alt: (m['alt'] as num?)?.toDouble(),
    accuracy: (m['accuracy'] as num?)?.toDouble(),
    kind: PointKindX.parse(m['kind'] as String?),
    note: (m['note'] as String?) ?? '',
    tmZone: m['tm_zone'] as int?,
    createdAt: _dt(m['created_at']),
    updatedAt: _dt(m['updated_at']),
  );
}
