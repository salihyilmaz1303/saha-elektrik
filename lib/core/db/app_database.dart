import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../../features/calc/data/poles.dart';

/// Uygulamanın tek SQLite veritabanı (telefonda yerel).
///
/// Tablolar:
///  projects, notes, photos — Projeler modülü
///  poles                   — düzenlenebilir direk kataloğu
///  points                  — GPS noktaları (Harita aşaması için hazır)
///  layers                  — projeye bağlı DXF/DWG katmanları (ileride)
class AppDatabase {
  AppDatabase._();
  static final AppDatabase instance = AppDatabase._();

  Database? _db;
  Database get db => _db ?? (throw StateError('Veritabanı açılmadı'));

  Future<void> open() async {
    if (_db != null) return;
    final dir = await getDatabasesPath();
    _db = await openDatabase(
      p.join(dir, 'saha_elektrik.db'),
      version: 1,
      onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
      onCreate: (db, v) async {
        final b = db.batch();
        b.execute('''
          CREATE TABLE projects(
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            name TEXT NOT NULL,
            code TEXT,
            client TEXT,
            location TEXT,
            status TEXT NOT NULL DEFAULT 'aktif',
            start_date INTEGER,
            end_date INTEGER,
            description TEXT,
            tm_zone INTEGER,
            created_at INTEGER NOT NULL,
            updated_at INTEGER NOT NULL
          )''');
        b.execute('''
          CREATE TABLE notes(
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            project_id INTEGER NOT NULL REFERENCES projects(id) ON DELETE CASCADE,
            text TEXT NOT NULL,
            kind TEXT NOT NULL DEFAULT 'not',
            lat REAL, lon REAL,
            created_at INTEGER NOT NULL,
            updated_at INTEGER NOT NULL
          )''');
        b.execute('''
          CREATE TABLE photos(
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            project_id INTEGER NOT NULL REFERENCES projects(id) ON DELETE CASCADE,
            path TEXT NOT NULL,
            caption TEXT,
            lat REAL, lon REAL,
            created_at INTEGER NOT NULL
          )''');
        b.execute('''
          CREATE TABLE poles(
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            family TEXT NOT NULL,
            name TEXT NOT NULL,
            height_m REAL NOT NULL,
            nominal_force_dan REAL NOT NULL,
            wind_area_m2 REAL NOT NULL,
            drag_coeff REAL NOT NULL,
            note TEXT,
            is_sample INTEGER NOT NULL DEFAULT 0
          )''');
        b.execute('''
          CREATE TABLE points(
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            project_id INTEGER REFERENCES projects(id) ON DELETE CASCADE,
            name TEXT NOT NULL,
            lat REAL NOT NULL, lon REAL NOT NULL,
            alt REAL, accuracy REAL,
            easting REAL, northing REAL, tm_zone INTEGER,
            created_at INTEGER NOT NULL
          )''');
        b.execute('''
          CREATE TABLE layers(
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            project_id INTEGER REFERENCES projects(id) ON DELETE CASCADE,
            name TEXT NOT NULL,
            path TEXT NOT NULL,
            format TEXT NOT NULL,
            tm_zone INTEGER,
            created_at INTEGER NOT NULL
          )''');
        b.execute('CREATE INDEX idx_notes_project ON notes(project_id)');
        b.execute('CREATE INDEX idx_photos_project ON photos(project_id)');
        b.execute('CREATE INDEX idx_points_project ON points(project_id)');
        for (final pole in samplePoles()) {
          b.insert('poles', pole.toMap());
        }
        await b.commit(noResult: true);
      },
    );
  }
}
