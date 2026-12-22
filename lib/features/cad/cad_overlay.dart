import 'package:flutter/foundation.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/ui/app_nav.dart';
import '../map/map_layers.dart';
import 'cad_geo.dart';
import 'cad_layer.dart';
import 'drawing_repository.dart';
import 'drawing_sheets.dart';

/// Haritadaki bir proje çizimi.
class DrawingOverlay extends MapOverlay {
  DrawingOverlay(this.drawing, this.geo)
    : hidden = {
        for (var i = 0; i < geo.layers.length; i++)
          if (drawing.hiddenLayers.contains(geo.layers[i].name)) i,
      };

  final Drawing drawing;
  final GeoDrawing geo;
  final Set<int> hidden;
  final _cache = CadPathCache();

  @override
  String get id => 'cad-${drawing.id}';

  @override
  String get title => drawing.name;

  @override
  List<Widget> buildLayers(BuildContext context) => [
    ValueListenableBuilder<(int, int)?>(
      valueListenable: DrawingController.instance.selection,
      builder: (context, sel, _) => CadDrawingLayer(
        key: ValueKey(id),
        drawing: geo,
        hidden: hidden,
        cache: _cache,
        selected: sel != null && sel.$1 == drawing.id ? sel.$2 : null,
      ),
    ),
  ];

  @override
  late final Iterable<MapFeature> features = [
    for (final m in geo.marks)
      if (!hidden.contains(m.layer)) MapFeature(m.name, m.point, kind: m.kind, source: drawing.name),
  ];

  @override
  LatLngBounds get bounds => LatLngBounds(LatLng(geo.south, geo.west), LatLng(geo.north, geo.east));

  @override
  bool handleTap(BuildContext context, LatLng point, double scale) {
    final (wx, wy) = toWorld(point.latitude, point.longitude);
    final hit = hitTestShape(geo, hidden, wx, wy, scale);
    if (hit == null) return false;
    DrawingController.instance.selection.value = (drawing.id!, hit);
    showShapeInfoSheet(context, drawing, geo, hit, at: point).whenComplete(() {
      final s = DrawingController.instance.selection;
      if (s.value == (drawing.id!, hit)) s.value = null;
    });
    return true;
  }
}

/// İşe kaydedilmemiş çizim ([Drawing.id] = [QuickDrawing.quickId]).
class QuickDrawing {
  QuickDrawing(this.drawing, this.geo);
  static const quickId = -1;
  final Drawing drawing;
  final GeoDrawing geo;
}

/// Etkin işin çizimlerini yükler ve haritaya koyar.
class DrawingController {
  DrawingController._() {
    AppNav.mapProject.addListener(sync);
    DrawingRepository.instance.revision.addListener(sync);
  }
  static final DrawingController instance = DrawingController._();

  /// Yükleniyor mesajı (null: boşta).
  final ValueNotifier<String?> busy = ValueNotifier(null);

  /// Son hata (kullanıcıya bir kez gösterilir).
  final ValueNotifier<String?> error = ValueNotifier(null);

  /// Etkin işin çizimleri.
  final ValueNotifier<List<Drawing>> drawings = ValueNotifier(const []);

  /// İşe bağlanmadan açılmış (henüz kaydedilmemiş) çizim.
  final ValueNotifier<QuickDrawing?> quick = ValueNotifier(null);

  /// Çizimi işe kaydetmeden haritada gösterir (öncekinin yerine).
  void showQuick(Drawing d, GeoDrawing geo) {
    closeQuick();
    final o = DrawingOverlay(d, geo);
    quick.value = QuickDrawing(d, geo);
    MapOverlays.add(o);
    fitRequest.value = (bounds: o.bounds, auto: true);
  }

  void closeQuick() {
    final q = quick.value;
    if (q == null) return;
    MapOverlays.remove('cad-${q.drawing.id}');
    quick.value = null;
  }

  /// Seçili şekil: (çizim id, şekil sırası).
  final ValueNotifier<(int, int)?> selection = ValueNotifier(null);

  /// Haritanın gitmesi istenen alan. auto: çizim ilk açıldığında (kullanıcı
  /// zaten çizimin içindeyse harita konumunda kalır).
  final ValueNotifier<({LatLngBounds bounds, bool auto})?> fitRequest = ValueNotifier(null);

  final Map<int, DrawingOverlay> _shown = {};
  int _gen = 0;
  bool _started = false;
  final Set<int> _autoFitted = {};

  void start() {
    if (_started) return;
    _started = true;
    sync();
  }

  Future<void> sync() async {
    if (!_started) return;
    final gen = ++_gen;
    final pid = AppNav.mapProject.value;
    final list = pid == null ? <Drawing>[] : await DrawingRepository.instance.list(pid);
    if (gen != _gen) return;
    drawings.value = list;
    final want = {
      for (final d in list)
        if (d.visible) d.id!: d,
    };

    // Kaldırılanlar / ayarı değişenler.
    for (final id in _shown.keys.toList()) {
      final o = _shown[id]!;
      final d = want[id];
      if (d == null ||
          d.zone != o.drawing.zone ||
          d.crs != o.drawing.crs ||
          !setEquals(d.hiddenLayers, o.drawing.hiddenLayers)) {
        MapOverlays.remove(o.id);
        _shown.remove(id);
      }
    }
    for (final d in want.values) {
      if (_shown.containsKey(d.id)) continue;
      try {
        final cached = DrawingRepository.instance.cached(d);
        if (cached == null) busy.value = '${d.name} açılıyor…';
        final geo = cached ?? await DrawingRepository.instance.load(d);
        if (gen != _gen) return;
        final o = DrawingOverlay(d, geo);
        _shown[d.id!] = o;
        MapOverlays.add(o);
        if (_autoFitted.add(d.id!)) fitRequest.value = (bounds: o.bounds, auto: true);
      } catch (e) {
        error.value = '${d.name}: $e';
      }
    }
    if (gen == _gen) busy.value = null;
  }

  DrawingOverlay? overlayFor(int drawingId) => _shown[drawingId];

  /// Çizimin tamamını ekrana sığdırır.
  Future<void> fitTo(Drawing d) async {
    final o = _shown[d.id];
    if (o != null) {
      fitRequest.value = (bounds: o.bounds, auto: false);
      return;
    }
    final GeoDrawing geo;
    try {
      geo = await DrawingRepository.instance.load(d);
    } catch (e) {
      error.value = '${d.name}: $e';
      return;
    }
    fitRequest.value = (bounds: LatLngBounds(LatLng(geo.south, geo.west), LatLng(geo.north, geo.east)), auto: false);
  }
}
