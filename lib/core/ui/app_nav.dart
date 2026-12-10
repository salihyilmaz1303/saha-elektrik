import 'package:flutter/foundation.dart';

/// Uygulama içi gezinme durumu (sekmeler arası geçiş için).
class AppNav {
  AppNav._();

  /// Seçili alt sekme: 0 Projeler, 1 Hesaplamalar, 2 Harita.
  static final ValueNotifier<int> tab = ValueNotifier(0);
  static const mapTab = 2;

  /// Haritada etkin iş (null = tüm noktalar). Yeni noktalar bu işe bağlanır.
  static final ValueNotifier<int?> mapProject = ValueNotifier(null);

  /// Bir işi haritada açar.
  static void showProjectOnMap(int projectId) {
    mapProject.value = projectId;
    tab.value = mapTab;
  }
}
