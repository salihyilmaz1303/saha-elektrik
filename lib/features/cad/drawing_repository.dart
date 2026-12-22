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
import 'gis_parsers.dart';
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
    this.crs,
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

  /// ITRF96 3° dilim orta meridyeni (kendiliğinden tanımada öneri).
  int zone;

  /// Elle seçilen koordinat sistemi ([CrsChoice.encode]); null: kendiliğinden.
  String? crs;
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
    'crs': crs,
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
      crs: m['crs'] as String?,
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
  /// doğrular. Koordinat sistemi [crs] verilmezse kendiliğinden bulunur
  /// ([zone]: işin dilimi, yoksa [gps]'e en yakın dilim).
  Future<(Drawing, GeoDrawing)> import({
    required int projectId,
    required String sourceFile,
    int? zone,
    String? crs,
    ({double lat, double lon})? gps,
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
      geo = await _read(dxf, (zone: zone, crs: crs, gps: gps));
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
      zone: geo.zone,
      crs: crs,
      // CAD'de kapalı katmanlar haritada da gizli başlar.
      hiddenLayers: {
        for (final l in geo.layers)
          if (l.offInCad) l.name,
      },
    );
    d.id = await _db.insert('layers', d.toMap());
    _cache[_key(d.path, (zone: d.zone, crs: crs, gps: null))] = geo;
    revision.value++;
    return (d, geo);
  }

  /// Koordinatsız çizimi (ör. bina projesi) ya da 3B modeli işe ekler.
  /// Haritada yeri yoktur: görünürlüğü kapalı kalır, 3B ekranda açılır.
  Future<Drawing> importUnplaced({required int projectId, required String sourceFile}) async {
    final base = p.basename(sourceFile);
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(docs.path, 'drawings', '$projectId'));
    await dir.create(recursive: true);
    final safe = base.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    final src = p.join(dir.path, '${DateTime.now().millisecondsSinceEpoch}_$safe');
    await File(sourceFile).copy(src);
    var path = src;
    if (p.extension(src).toLowerCase() == '.dwg') path = await DwgConverter.read(src, p.withoutExtension(src));
    final d = Drawing(
      projectId: projectId,
      name: p.basenameWithoutExtension(base),
      path: path,
      sourcePath: src,
      format: p.extension(base).toLowerCase().substring(1),
      zone: 33,
      visible: false,
    );
    d.id = await _db.insert('layers', d.toMap());
    revision.value++;
    return d;
  }

  /// Dosyayı işe bağlamadan okur (WhatsApp'tan "Birlikte aç"). Hiçbir şey
  /// kaydedilmez; DWG'nin okuma çıktısı geçici klasöre yazılır.
  Future<(Drawing, GeoDrawing)> readQuick(
    String file, {
    int? zone,
    String? crs,
    ({double lat, double lon})? gps,
  }) async {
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
    final geo = await _read(path, (zone: zone, crs: crs, gps: gps));
    final d = Drawing(
      id: -1,
      projectId: 0,
      name: p.basenameWithoutExtension(base),
      path: path,
      sourcePath: file,
      format: ext.substring(1),
      zone: geo.zone,
      crs: crs,
      hiddenLayers: {
        for (final l in geo.layers)
          if (l.offInCad) l.name,
      },
    );
    return (d, geo);
  }

  /// Çizimi okur (önbellekten ya da ayrı isolate'te).
  Future<GeoDrawing> load(Drawing d) => _read(d.path, _reqOf(d));

  GeoDrawing? cached(Drawing d) => _cache[_key(d.path, _reqOf(d))];

  static CrsRequest _reqOf(Drawing d) => (zone: d.zone, crs: d.crs, gps: null);

  static String _key(String path, CrsRequest r) =>
      '$path|${r.zone ?? '-'}|${r.crs ?? 'auto'}|${r.zone == null && r.gps != null ? '${r.gps!.lat.toStringAsFixed(2)},${r.gps!.lon.toStringAsFixed(2)}' : ''}';

  Future<GeoDrawing> _read(String path, CrsRequest req) async {
    final key = _key(path, req);
    final hit = _cache[key];
    if (hit != null) return hit;
    final bytes = await File(path).readAsBytes();
    final ext = p.extension(path).toLowerCase();
    final geo = await Isolate.run(() => _parse(bytes, req, ext));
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
const drawingExtensions = {
  '.dwg', '.dxf', '.ncz', '.nca', '.ncn', //
  '.kml', '.kmz', '.geojson', '.json', '.gpx', '.shp', //
  '.csv', '.txt', '.xyz',
};
const drawingExtensionsText =
    'DWG, DXF, NetCAD (NCZ/NCN), KML/KMZ, GeoJSON, GPX, Shapefile (SHP) ve nokta listesi (CSV/TXT/XYZ)';

/// Açılamayan bilinen biçimler: neden açılamadığı.
const unsupportedFormats = {
  '.dgn': 'MicroStation DGN kapalı/karmaşık bir biçim; MicroStation ya da NetCAD\'de DXF/DWG olarak kaydedin.',
  '.skp': 'SketchUp dosyası kapalı biçim; SketchUp\'tan DWG/DXF olarak dışa aktarın.',
  '.rvt': 'Revit dosyası kapalı biçim; Revit\'ten DWG ya da IFC olarak dışa aktarın.',
  '.pln': 'ArchiCAD dosyası kapalı biçim; ArchiCAD\'den DWG ya da IFC olarak dışa aktarın.',
  '.3dm': 'Rhino dosyası desteklenmiyor; DWG/DXF olarak dışa aktarın.',
  '.pdf': 'PDF çizim değil, görüntüdür; aslı (DWG/DXF/NCZ) gerekir.',
  '.ncl': 'NetCAD kütüphane dosyası çizim içermez.',
};

/// Dosyayı türüne göre okur (DWG doğrudan okuyucu çıktısı DXF yolundan).
CadDrawing readCadBytes(Uint8List bytes, String ext) {
  switch (ext) {
    case '.kml' || '.kmz':
      return parseKml(bytes);
    case '.gpx':
      return parseGpx(bytes);
    case '.geojson' || '.json':
      return parseGeoJson(bytes);
    case '.shp':
      return parseShp(bytes);
    case '.csv' || '.txt' || '.xyz':
      return parseNcn(bytes);
    case '.ncz' || '.nca':
      return parseNcz(bytes);
    case '.ncn':
      // Bazı NetCAD sürümleri .ncn'i de ikili çizim olarak yazar.
      if (!looksLikePointText(bytes) && looksLikeNcz(bytes)) return parseNcz(bytes);
      return parseNcn(bytes);
  }
  return parseDxfBytes(bytes);
}

/// Koordinat sistemi isteği: elle seçim ([crs]) ya da tanıma ipuçları.
typedef CrsRequest = ({int? zone, String? crs, ({double lat, double lon})? gps});

GeoDrawing _parse(Uint8List bytes, CrsRequest req, String ext) {
  final d = readCadBytes(bytes, ext);
  return georeference(
    d,
    forced: CrsChoice.decode(req.crs),
    zoneHint: req.zone,
    gpsLat: req.gps?.lat,
    gpsLon: req.gps?.lon,
  )..has3d = d.has3d;
}
