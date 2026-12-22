import 'dart:async';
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
  /// [threeD]: 3B görünüm için yükseklik ve katı verisi de okunur.
  static Future<String> read(String dwg, String base, {bool threeD = false}) async {
    final direct = await _tool('libsahadwg.so');
    if (direct != null) {
      final out = '$base.sdw';
      try {
        final code = await _run(direct, [if (threeD) '--3d', dwg, out], const Duration(seconds: 60));
        final f = File(out);
        if (code == 0 && await f.exists() && await f.length() > 16) return out;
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
    final int code;
    final err = StringBuffer();
    try {
      code = await _run(tool, ['-y', '-o', dxf, dwg], const Duration(minutes: 3), stderr: err);
    } catch (e) {
      throw ImportException('DWG çevrilemedi: $e');
    }
    final out = File(dxf);
    if (!await out.exists() || await out.length() < 100) {
      final msg = '$err'.split('\n').where((l) => l.isNotEmpty && !l.startsWith('Warning')).take(3).join(' ');
      throw ImportException(
        'DWG okunamadı (çıkış kodu $code). ${msg.isEmpty ? '' : '$msg. '}'
        'Dosya bozuk ya da çok yeni bir DWG sürümü olabilir; CAD programında DXF olarak kaydedip ekleyin.',
      );
    }
  }

  /// Aracı çalıştırır; süre aşılırsa süreci öldürür (takılı kalmasın).
  static Future<int> _run(String exe, List<String> args, Duration limit, {StringBuffer? stderr}) async {
    final proc = await Process.start(exe, args);
    // Çıktılar okunmazsa boru dolup süreç bekleyebilir: hep boşalt.
    proc.stdout.drain<void>();
    final errDone = proc.stderr.listen((b) {
      if (stderr != null && stderr.length < 20000) stderr.write(String.fromCharCodes(b));
    }).asFuture<void>();
    try {
      final code = await proc.exitCode.timeout(limit);
      await errDone.timeout(const Duration(seconds: 2), onTimeout: () {});
      return code;
    } on TimeoutException {
      proc.kill(ProcessSignal.sigkill);
      throw ImportException('DWG okuma ${limit.inSeconds} sn içinde bitmedi.');
    }
  }
}
