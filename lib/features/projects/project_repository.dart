import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import '../../core/db/app_database.dart';
import 'models.dart';

/// Projeler verisi. [revision] her değişiklikte artar; ekranlar dinler.
class ProjectRepository {
  ProjectRepository._();
  static final ProjectRepository instance = ProjectRepository._();

  final ValueNotifier<int> revision = ValueNotifier(0);
  void _bump() => revision.value++;

  Database get _db => AppDatabase.instance.db;

  Future<List<Project>> list() async {
    final rows = await _db.rawQuery('''
      SELECT p.*,
        (SELECT COUNT(*) FROM notes n WHERE n.project_id = p.id) AS note_count,
        (SELECT COUNT(*) FROM photos f WHERE f.project_id = p.id) AS photo_count
      FROM projects p ORDER BY p.updated_at DESC''');
    return rows.map(Project.fromMap).toList();
  }

  Future<Project?> get(int id) async {
    final rows = await _db.query('projects', where: 'id = ?', whereArgs: [id]);
    return rows.isEmpty ? null : Project.fromMap(rows.first);
  }

  Future<int> save(Project pr) async {
    pr.updatedAt = DateTime.now();
    if (pr.id == null) {
      pr.id = await _db.insert('projects', pr.toMap());
    } else {
      await _db.update('projects', pr.toMap(), where: 'id = ?', whereArgs: [pr.id]);
    }
    _bump();
    return pr.id!;
  }

  Future<void> delete(int id) async {
    final photos = await listPhotos(id);
    await _db.delete('projects', where: 'id = ?', whereArgs: [id]);
    for (final ph in photos) {
      try {
        await File(ph.path).delete();
      } catch (_) {}
    }
    // İşin çizim dosyaları (kayıtları veritabanında bağlı silinir).
    try {
      final docs = await getApplicationDocumentsDirectory();
      await Directory(p.join(docs.path, 'drawings', '$id')).delete(recursive: true);
    } catch (_) {}
    _bump();
  }

  Future<void> _touch(int projectId) =>
      _db.update('projects', {'updated_at': DateTime.now().millisecondsSinceEpoch}, where: 'id = ?', whereArgs: [projectId]);

  // Notlar -----------------------------------------------------------------
  Future<List<Note>> listNotes(int projectId) async {
    final rows = await _db.query('notes', where: 'project_id = ?', whereArgs: [projectId], orderBy: 'created_at DESC');
    return rows.map(Note.fromMap).toList();
  }

  Future<void> saveNote(Note n) async {
    n.updatedAt = DateTime.now();
    if (n.id == null) {
      n.id = await _db.insert('notes', n.toMap());
    } else {
      await _db.update('notes', n.toMap(), where: 'id = ?', whereArgs: [n.id]);
    }
    await _touch(n.projectId);
    _bump();
  }

  Future<void> deleteNote(Note n) async {
    await _db.delete('notes', where: 'id = ?', whereArgs: [n.id]);
    _bump();
  }

  // Fotoğraflar ------------------------------------------------------------
  Future<List<Photo>> listPhotos(int projectId) async {
    final rows = await _db.query('photos', where: 'project_id = ?', whereArgs: [projectId], orderBy: 'created_at DESC');
    return rows.map(Photo.fromMap).toList();
  }

  /// Seçilen/çekilen görüntüyü uygulama klasörüne kopyalar ve kaydeder.
  Future<void> addPhoto(int projectId, String sourcePath) async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(docs.path, 'photos', '$projectId'));
    await dir.create(recursive: true);
    final target = p.join(dir.path, '${DateTime.now().millisecondsSinceEpoch}${p.extension(sourcePath)}');
    await File(sourcePath).copy(target);
    await _db.insert('photos', Photo(projectId: projectId, path: target).toMap());
    await _touch(projectId);
    _bump();
  }

  Future<void> updatePhoto(Photo ph) async {
    await _db.update('photos', ph.toMap(), where: 'id = ?', whereArgs: [ph.id]);
    _bump();
  }

  Future<void> deletePhoto(Photo ph) async {
    await _db.delete('photos', where: 'id = ?', whereArgs: [ph.id]);
    try {
      await File(ph.path).delete();
    } catch (_) {}
    _bump();
  }
}
