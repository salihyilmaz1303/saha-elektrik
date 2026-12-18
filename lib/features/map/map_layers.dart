import 'package:flutter/widgets.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

/// Altlık harita türleri. Hepsi API anahtarı istemeyen ücretsiz kaynaklar
/// (kişisel, ticari olmayan kullanım).
enum BaseMap { sokak, uydu, hibrit, topo }

extension BaseMapX on BaseMap {
  String get label => switch (this) {
    BaseMap.sokak => 'Sokak',
    BaseMap.uydu => 'Uydu',
    BaseMap.hibrit => 'Uydu + yol/yer adı',
    BaseMap.topo => 'Topoğrafik',
  };

  String get attribution => switch (this) {
    BaseMap.sokak => '© OpenStreetMap katkıcıları',
    BaseMap.uydu || BaseMap.hibrit => 'Görüntü: Esri, Maxar, Earthstar Geographics',
    BaseMap.topo => '© OpenStreetMap, SRTM · OpenTopoMap (CC-BY-SA)',
  };
}

const _ua = 'com.salihyilmaz.saha_elektrik';
const _esri = 'https://server.arcgisonline.com/ArcGIS/rest/services';

// Sağlayıcılar tek kez oluşturulur: döşemeler diskte önbelleklenir
// (flutter_map yerleşik önbellek), aynı yerde ikinci açılış anında gelir.
final _provider = NetworkTileProvider(silenceExceptions: true);

List<Widget> baseLayers(BaseMap m) => switch (m) {
  BaseMap.sokak => [
    TileLayer(
      key: const ValueKey('osm'),
      urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
      userAgentPackageName: _ua,
      tileProvider: _provider,
      maxNativeZoom: 19,
      maxZoom: 22,
    ),
  ],
  BaseMap.uydu => [_imagery()],
  BaseMap.hibrit => [
    _imagery(),
    TileLayer(
      key: const ValueKey('esri-road'),
      urlTemplate: '$_esri/Reference/World_Transportation/MapServer/tile/{z}/{y}/{x}',
      userAgentPackageName: _ua,
      tileProvider: _provider,
      maxNativeZoom: 19,
      maxZoom: 22,
    ),
    TileLayer(
      key: const ValueKey('esri-labels'),
      urlTemplate: '$_esri/Reference/World_Boundaries_and_Places/MapServer/tile/{z}/{y}/{x}',
      userAgentPackageName: _ua,
      tileProvider: _provider,
      maxNativeZoom: 19,
      maxZoom: 22,
    ),
  ],
  BaseMap.topo => [
    TileLayer(
      key: const ValueKey('topo'),
      urlTemplate: 'https://{s}.tile.opentopomap.org/{z}/{x}/{y}.png',
      subdomains: const ['a', 'b', 'c'],
      userAgentPackageName: _ua,
      tileProvider: _provider,
      maxNativeZoom: 17,
      maxZoom: 22,
    ),
  ],
};

TileLayer _imagery() => TileLayer(
  key: const ValueKey('esri-img'),
  urlTemplate: '$_esri/World_Imagery/MapServer/tile/{z}/{y}/{x}',
  userAgentPackageName: _ua,
  tileProvider: _provider,
  maxNativeZoom: 19,
  maxZoom: 22,
);

/// Haritada adı olan bir öğe (nokta, direk, parsel köşesi…). "En yakın"
/// aramasında kullanılır.
class MapFeature {
  const MapFeature(this.name, this.point, {this.kind = '', this.source = ''});
  final String name;
  final LatLng point;
  final String kind;

  /// Hangi katmandan geldiği (ör. proje DXF adı).
  final String source;
}

/// Haritanın üzerine eklenebilen katman.
///
/// Aşama 4 (DXF/DWG proje) ve aşama 5 (TKGM parsel) bu sınıftan türeyip
/// [MapOverlays.items] listesine eklenecek; harita sayfası başka değişiklik
/// gerektirmeden çizer ve "en yakın" aramasına katar. Koordinat dönüşümü
/// için core/geo/crs.dart (Crs.fromTm) kullanılır.
abstract class MapOverlay {
  String get id;
  String get title;

  /// flutter_map katmanları (PolylineLayer, PolygonLayer, MarkerLayer…).
  List<Widget> buildLayers(BuildContext context);

  /// En yakın öğe aramasına katılan noktalar (ör. direkler).
  Iterable<MapFeature> get features => const [];

  /// Katmanın kapsadığı alan (haritayı ona sığdırmak için).
  LatLngBounds? get bounds => null;

  /// Haritaya dokunuşu işler (ör. çizimdeki parsele dokununca bilgi).
  /// [scale]: o anki dünya → piksel ölçeği. İşlediyse true döner.
  bool handleTap(BuildContext context, LatLng point, double scale) => false;
}

class MapOverlays {
  MapOverlays._();
  static final ValueNotifier<List<MapOverlay>> items = ValueNotifier(const []);

  /// [bottom]: katman en alta (çizimlerin altına) konur, dokunuşu en son alır.
  static void add(MapOverlay o, {bool bottom = false}) {
    final rest = items.value.where((e) => e.id != o.id);
    items.value = bottom ? [o, ...rest] : [...rest, o];
  }

  static void remove(String id) => items.value = items.value.where((e) => e.id != id).toList();
}

/// [features] içinde [from] noktasına en yakın öğe ve uzaklığı (m).
(MapFeature, double)? nearestFeature(LatLng from, Iterable<MapFeature> features) {
  const d = Distance();
  MapFeature? best;
  var bestD = double.infinity;
  for (final f in features) {
    final m = d.as(LengthUnit.Meter, from, f.point);
    if (m < bestD) {
      bestD = m;
      best = f;
    }
  }
  return best == null ? null : (best, bestD);
}
