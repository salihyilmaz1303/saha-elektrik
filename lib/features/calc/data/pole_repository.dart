import 'package:flutter/foundation.dart';

import '../../../core/db/app_database.dart';
import 'poles.dart';

class PoleRepository {
  PoleRepository._();
  static final PoleRepository instance = PoleRepository._();

  /// Bellekte tutulan katalog — ekranlar anında erişir.
  final ValueNotifier<List<Pole>> poles = ValueNotifier(const []);

  Future<void> load() async {
    final rows = await AppDatabase.instance.db.query('poles', orderBy: 'family, nominal_force_dan');
    poles.value = rows.map(Pole.fromMap).toList();
  }

  Future<void> save(Pole p) async {
    final db = AppDatabase.instance.db;
    if (p.id == null) {
      await db.insert('poles', p.toMap());
    } else {
      await db.update('poles', p.toMap(), where: 'id = ?', whereArgs: [p.id]);
    }
    await load();
  }

  Future<void> delete(Pole p) async {
    await AppDatabase.instance.db.delete('poles', where: 'id = ?', whereArgs: [p.id]);
    await load();
  }
}
