import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Android tarafıyla köprü (MainActivity.kt, kanal "saha/native").
///  - nativeLibDir: APK içindeki yerel araçların klasörü (DWG çevirici)
///  - dışarıdan gelen dosya: WhatsApp/Dosyalar → "Birlikte aç / Paylaş"
class NativeBridge {
  NativeBridge._();
  static const _ch = MethodChannel('saha/native');

  /// Dışarıdan açılan dosyanın uygulama önbelleğindeki yolu.
  static final ValueNotifier<String?> incomingFile = ValueNotifier(null);

  static bool _init = false;
  static void init() {
    if (_init) return;
    _init = true;
    _ch.setMethodCallHandler((call) async {
      if (call.method == 'incomingFile') await _take();
    });
    _take();
  }

  static Future<void> _take() async {
    try {
      final path = await _ch.invokeMethod<String>('takeIncomingFile');
      if (path != null && path.isNotEmpty) incomingFile.value = path;
    } catch (_) {}
  }

  static String? _libDir;
  static Future<String?> nativeLibDir() async {
    if (_libDir != null) return _libDir;
    try {
      return _libDir = await _ch.invokeMethod<String>('nativeLibDir');
    } catch (_) {
      return null;
    }
  }
}
