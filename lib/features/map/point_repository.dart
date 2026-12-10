import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

import '../../core/db/app_database.dart';
import 'point_models.dart';

/// Nokta verisi. Tüm noktalar bellekte de tutulur ([points]); harita ve
/// liste ekranları bunu dinler, böylece her açılışta sorgu beklenmez.
class PointRepository {
  PointRepository._();
  static final PointRepository instance = PointRepository._();

  final ValueNotifier<List<GeoPoint>> points = ValueNotifier(const []);

  Database get _db => AppDatabase.instance.db;

  Future<void> load() async {
    final rows = await _db.query('points', orderBy: 'created_at DESC');
    points.value = rows.map(GeoPoint.fromMap).toList();
  }

  List<GeoPoint> forProject(int? projectId) =>
      projectId == null ? points.value : points.value.where((p) => p.projectId == projectId).toList();

  Future<GeoPoint> save(GeoPoint p) async {
    p.updatedAt = DateTime.now();
    if (p.id == null) {
      p.id = await _db.insert('points', p.toMap());
    } else {
      await _db.update('points', p.toMap(), where: 'id = ?', whereArgs: [p.id]);
    }
    await load();
    return p;
  }

  Future<void> delete(GeoPoint p) async {
    await _db.delete('points', where: 'id = ?', whereArgs: [p.id]);
    await load();
  }

  /// Bir sonraki otomatik ad: aynı önekli en büyük numara + 1 (ör. D12 → D13).
  String nextName(PointKind kind, int? projectId) {
    final re = RegExp('^${RegExp.escape(kind.prefix)}(\\d+)\$');
    var max = 0;
    for (final p in forProject(projectId)) {
      final m = re.firstMatch(p.name.trim());
      if (m != null) {
        final n = int.parse(m.group(1)!);
        if (n > max) max = n;
      }
    }
    return '${kind.prefix}${max + 1}';
  }
}
