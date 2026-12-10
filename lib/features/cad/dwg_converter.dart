import 'dart:io';

import 'package:path/path.dart' as p;

import '../../core/native_bridge.dart';
import 'drawing_repository.dart';

/// DWG → DXF çevirisi, telefonda (internet gerekmez).
///
/// GNU LibreDWG'nin dwg2dxf aracı Android arm64 için CI'da derlenip APK'ya
/// `libdwg2dxf.so` adıyla konur (Android yalnızca kütüphane klasöründeki
/// dosyaların çalıştırılmasına izin verir). Ayrı süreçte çalışır: bozuk bir
/// dosya çeviriciyi çökertse bile uygulama etkilenmez.
class DwgConverter {
  DwgConverter._();

  static Future<String?> _tool() async {
    final dir = await NativeBridge.nativeLibDir();
    if (dir == null) return null;
    final f = File(p.join(dir, 'libdwg2dxf.so'));
    return await f.exists() ? f.path : null;
  }

  static Future<bool> available() async => (await _tool()) != null;

  static Future<void> convert(String dwg, String dxf) async {
    final tool = await _tool();
    if (tool == null) {
      throw ImportException('DWG çevirici bu sürümde yok. Dosyayı CAD programında DXF olarak kaydedip ekleyin.');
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
