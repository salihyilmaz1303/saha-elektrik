import 'dart:io';

import 'package:path/path.dart' as p;

import '../../core/native_bridge.dart';
import 'drawing_repository.dart';

/// DWG okuma, telefonda (internet gerekmez).
///
/// GNU LibreDWG ile iki araç CI'da Android arm64 için derlenip APK'ya konur
/// (Android yalnızca kütüphane klasöründeki dosyaların çalıştırılmasına izin
/// verir):
///  - `libsahadwg.so` (tool/dwg/sahadwg.c): DWG'yi doğrudan okur, yalnızca
///    haritada gösterilen öğeleri küçük bir ikili akış olarak yazar. DXF metni
///    üretilip yeniden ayrıştırılmadığı için birkaç kat hızlıdır.
///  - `libdwg2dxf.so`: DWG → DXF çevirici; doğrudan okuyucu açamazsa (ör.
///    R12 ve öncesi DWG) yedek olarak kullanılır.
/// Araçlar ayrı süreçte çalışır: bozuk bir dosya aracı çökertse bile
/// uygulama etkilenmez.
class DwgConverter {
  DwgConverter._();

  static Future<String?> _tool(String name) async {
    final dir = await NativeBridge.nativeLibDir();
    if (dir == null) return null;
    final f = File(p.join(dir, name));
    return await f.exists() ? f.path : null;
  }

  static Future<bool> available() async =>
      (await _tool('libsahadwg.so')) != null || (await _tool('libdwg2dxf.so')) != null;

  /// DWG'yi okur; okunacak dosyanın yolunu döner ([base] + `.sdw` doğrudan
  /// okumada, `.dxf` yedek çeviride). Her ikisi de `parseDxfBytes` ile açılır.
  static Future<String> read(String dwg, String base) async {
    final direct = await _tool('libsahadwg.so');
    if (direct != null) {
      final out = '$base.sdw';
      try {
        final r = await Process.run(
          direct,
          [dwg, out],
          stdoutEncoding: null,
          stderrEncoding: null,
        ).timeout(const Duration(minutes: 2));
        final f = File(out);
        if (r.exitCode == 0 && await f.exists() && await f.length() > 16) return out;
        if (await f.exists()) await f.delete();
      } catch (_) {
        // Yedek çeviriciyle devam.
      }
    }
    final dxf = '$base.dxf';
    await convert(dwg, dxf);
    return dxf;
  }

  static Future<void> convert(String dwg, String dxf) async {
    final tool = await _tool('libdwg2dxf.so');
    if (tool == null) {
      throw ImportException('DWG okuyucu bu sürümde yok. Dosyayı CAD programında DXF olarak kaydedip ekleyin.');
    }
    final ProcessResult r;
    try {
      r = await Process.run(tool, ['-y', '-o', dxf, dwg]).timeout(const Duration(minutes: 3));
    } catch (e) {
      throw ImportException('DWG çevrilemedi: $e');
    }
    final out = File(dxf);
    if (!await out.exists() || await out.length() < 100) {
      final err = '${r.stderr}'.split('\n').where((l) => l.isNotEmpty && !l.startsWith('Warning')).take(3).join(' ');
      throw ImportException(
        'DWG okunamadı (çıkış kodu ${r.exitCode}). ${err.isEmpty ? '' : '$err. '}'
        'Dosya bozuk ya da çok yeni bir DWG sürümü olabilir; CAD programında DXF olarak kaydedip ekleyin.',
      );
    }
  }
}
