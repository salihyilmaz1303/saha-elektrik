import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import '../../core/db/app_database.dart';
import 'cad_geo.dart';
import 'dwg_converter.dart';
import 'dxf_parser.dart';
import 'ncn_parser.dart';
import 'ncz_parser.dart';

/// İşe bağlı proje çizimi (DWG/DXF/NCZ/NCN). Tablo: layers.
class Drawing {
  Drawing({
    this.id,
    required this.projectId,
    required this.name,
    required this.path,
    required this.format,
    required this.zone,
    this.sourcePath,
    this.visible = true,
    Set<String>? hiddenLayers,
    DateTime? createdAt,
  }) : hiddenLayers = hiddenLayers ?? {},
       createdAt = createdAt ?? DateTime.now();

  int? id;
  final int projectId;
  String name;

  /// Okunan dosya: DXF/NCZ/NCN'de kendisi, DWG'de doğrudan okuyucunun
  /// çıktısı (.sdw) ya da eski DWG'lerde çevrilmiş DXF.
  final String path;

  /// Kullanıcının yüklediği özgün dosya.
  final String? sourcePath;

  /// 'dwg', 'dxf', 'ncz', 'nca' veya 'ncn'.
  final String format;

  /// ITRF96 3° dilim orta meridyeni.
  int zone;
  bool visible;
  Set<String> hiddenLayers;
  final DateTime createdAt;

  Map<String, Object?> toMap() => {
    if (id != null) 'id': id,
    'project_id': projectId,
    'name': name,
    'path': path,
    'format': format,
    'tm_zone': zone,
    'source_path': sourcePath,
    'visible': visible ? 1 : 0,
    'hidden_layers': jsonEncode(hiddenLayers.toList()),
    'created_at': createdAt.millisecondsSinceEpoch,
  };

  static Drawing fromMap(Map<String, Object?> m) {
    Set<String> hidden = {};
    try {
      hidden = {for (final s in jsonDecode((m['hidden_layers'] as String?) ?? '[]') as List) s as String};
    } catch (_) {}
    return Drawing(
      id: m['id'] as int?,
      projectId: m['project_id'] as int,
      name: m['name'] as String,
      path: m['path'] as String,
      format: m['format'] as String,
      zone: (m['tm_zone'] as int?) ?? 33,
      sourcePath: m['source_path'] as String?,
      visible: ((m['visible'] as int?) ?? 1) == 1,
      hiddenLayers: hidden,
      createdAt: DateTime.fromMillisecondsSinceEpoch(m['created_at'] as int),
    );
  }
}

class ImportException implements Exception {
  ImportException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Çizim dosyaları ve okunmuş (haritaya oturmuş) halleri.
class DrawingRepository {
  DrawingRepository._();
  static final DrawingRepository instance = DrawingRepository._();

  final ValueNotifier<int> revision = ValueNotifier(0);
  Database get _db => AppDatabase.instance.db;

  // Okunmuş çizimler bellekte tutulur: harita/iş değişince yeniden okunmaz.
  final Map<String, GeoDrawing> _cache = {};

  Future<List<Drawing>> list(int projectId) async {
    final rows = await _db.query('layers', where: 'project_id = ?', whereArgs: [projectId], orderBy: 'created_at');
    return rows.map(Drawing.fromMap).toList();
  }

  Future<int> countFor(int projectId) async =>
      Sqflite.firstIntValue(await _db.rawQuery('SELECT COUNT(*) FROM layers WHERE project_id = ?', [projectId])) ?? 0;

  Future<void> update(Drawing d) async {
    await _db.update('layers', d.toMap(), where: 'id = ?', whereArgs: [d.id]);
    revision.value++;
  }

  Future<void> delete(Drawing d) async {
    await _db.delete('layers', where: 'id = ?', whereArgs: [d.id]);
    for (final f in {d.path, d.sourcePath}) {
      if (f == null) continue;
      try {
        await File(f).delete();
      } catch (_) {}
    }
    _cache.removeWhere((k, _) => k.startsWith('${d.path}|'));
    revision.value++;
  }

  /// Dosyayı uygulama klasörüne alır, DWG ise doğrudan okur ve okuyup
  /// doğrular. [zone] null ise çizimin konumuna göre seçilir.
  Future<(Drawing, GeoDrawing)> import({
    required int projectId,
    required String sourceFile,
    required int zone,
    String? displayName,
  }) async {
    final base = p.basename(sourceFile);
    final ext = p.extension(base).toLowerCase();
    if (!drawingExtensions.contains(ext)) {
      throw ImportException('Yalnızca $drawingExtensionsText dosyaları açılabilir (seçilen: $base).');
    }
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(docs.path, 'drawings', '$projectId'));
    await dir.create(recursive: true);
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final safe = base.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    final src = p.join(dir.path, '${stamp}_$safe');
    await File(sourceFile).copy(src);

    var dxf = src;
    if (ext == '.dwg') {
      try {
        dxf = await DwgConverter.read(src, p.withoutExtension(src));
      } catch (e) {
        try {
          await File(src).delete();
        } catch (_) {}
        rethrow;
      }
    }

    final GeoDrawing geo;
    try {
      geo = await _read(dxf, zone);
    } catch (e) {
      for (final f in {src, dxf}) {
        try {
          await File(f).delete();
        } catch (_) {}
      }
      rethrow;
    }

    final d = Drawing(
      projectId: projectId,
      name: displayName ?? p.basenameWithoutExtension(base),
      path: dxf,
      sourcePath: src,
      format: ext.substring(1),
      zone: zone,
      // CAD'de kapalı katmanlar haritada da gizli başlar.
      hiddenLayers: {
        for (final l in geo.layers)
          if (l.offInCad) l.name,
      },
    );
    d.id = await _db.insert('layers', d.toMap());
    _cache['${d.path}|$zone'] = geo;
    revision.value++;
    return (d, geo);
  }

  /// Dosyayı işe bağlamadan okur (WhatsApp'tan "Birlikte aç"). Hiçbir şey
  /// kaydedilmez; DWG'nin okuma çıktısı geçici klasöre yazılır.
  Future<(Drawing, GeoDrawing)> readQuick(String file, int zone) async {
    final base = p.basename(file);
    final ext = p.extension(base).toLowerCase();
    if (!drawingExtensions.contains(ext)) {
      throw ImportException('Yalnızca $drawingExtensionsText dosyaları açılabilir (seçilen: $base).');
    }
    var path = file;
    if (ext == '.dwg') {
      final tmp = await getTemporaryDirectory();
      final dir = Directory(p.join(tmp.path, 'quick'));
      await dir.create(recursive: true);
      path = await DwgConverter.read(file, p.join(dir.path, p.basenameWithoutExtension(base)));
      _cache.removeWhere((k, _) => k.startsWith('$path|')); // aynı adla yeni dosya
    }
    final geo = await _read(path, zone);
    final d = Drawing(
      id: -1,
      projectId: 0,
      name: p.basenameWithoutExtension(base),
      path: path,
      sourcePath: file,
      format: ext.substring(1),
      zone: zone,
      hiddenLayers: {
        for (final l in geo.layers)
          if (l.offInCad) l.name,
      },
    );
    return (d, geo);
  }

  /// Çizimi okur (önbellekten ya da ayrı isolate'te).
  Future<GeoDrawing> load(Drawing d) => _read(d.path, d.zone);

  GeoDrawing? cached(Drawing d) => _cache['${d.path}|${d.zone}'];

  Future<GeoDrawing> _read(String path, int zone) async {
    final key = '$path|$zone';
    final hit = _cache[key];
    if (hit != null) return hit;
    final bytes = await File(path).readAsBytes();
    final ext = p.extension(path).toLowerCase();
    final geo = await Isolate.run(() => _parse(bytes, zone, ext));
    _cache[key] = geo;
    return geo;
  }

  /// Dosyanın konumuna bakmadan, sadece okuyup türünü söyler (DOM önerisi için).
  static Future<CadDrawing> peek(String path) async {
    final bytes = await File(path).readAsBytes();
    final ext = p.extension(path).toLowerCase();
    return Isolate.run(() => readCadBytes(bytes, ext));
  }
}

/// Eklenebilen çizim dosyaları.
const drawingExtensions = {'.dwg', '.dxf', '.ncz', '.nca', '.ncn'};
const drawingExtensionsText = '.dwg, .dxf, .ncz ve .ncn';

/// Dosyayı türüne göre okur (DWG doğrudan okuyucu çıktısı DXF yolundan).
CadDrawing readCadBytes(Uint8List bytes, String ext) {
  switch (ext) {
    case '.ncz' || '.nca':
      return parseNcz(bytes);
    case '.ncn':
      // Bazı NetCAD sürümleri .ncn'i de ikili çizim olarak yazar.
      if (!looksLikePointText(bytes) && looksLikeNcz(bytes)) return parseNcz(bytes);
      return parseNcn(bytes);
  }
  return parseDxfBytes(bytes);
}

GeoDrawing _parse(Uint8List bytes, int zone, String ext) {
  final d = readCadBytes(bytes, ext);
  return georeference(d, zone);
}
