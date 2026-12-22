import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/ui/theme.dart';
import '../map/map_layers.dart';
import '../route/route_ui.dart';
import 'tkgm_parcels.dart';

const _line = Color(0xFFFFD54F);

/// Haritadaki TKGM parsel sınırları (yalnızca konum: sınır + ada/parsel).
class TkgmOverlay extends MapOverlay {
  TkgmOverlay._();
  static final TkgmOverlay instance = TkgmOverlay._();

  /// Katmanı ayarla eşler (açıkken haritada, kapalıyken değil).
  static void bind() {
    final c = TkgmController.instance;
    void sync() => c.enabled.value ? MapOverlays.add(instance, bottom: true) : MapOverlays.remove(instance.id);
    c.enabled.addListener(sync);
    sync();
  }

  final _ctl = TkgmController.instance;

  @override
  String get id => 'tkgm';

  @override
  String get title => 'TKGM parselleri';

  @override
  List<Widget> buildLayers(BuildContext context) => [
    ValueListenableBuilder<Map<String, TkgmParcel>>(
      key: const ValueKey('tkgm'),
      valueListenable: _ctl.parcels,
      builder: (context, parcels, _) => _TkgmLayer(parcels: parcels),
    ),
  ];

  // Listeye en alta eklenir: proje çizimleri üstte çizilir ve dokunuşu önce
  // alır; çizimde bir şeye dokunulmadıysa parsel bilgisi açılır.
  @override
  bool handleTap(BuildContext context, LatLng point, double scale) {
    TkgmParcel? hit;
    for (final pc in _ctl.parcels.value.values) {
      if (pc.contains(point)) {
        hit = pc;
        break;
      }
    }
    if (hit == null) return false;
    showTkgmParcelSheet(context, hit, at: point);
    return true;
  }
}

class _TkgmLayer extends StatelessWidget {
  const _TkgmLayer({required this.parcels});
  final Map<String, TkgmParcel> parcels;

  @override
  Widget build(BuildContext context) {
    final cam = MapCamera.of(context);
    final b = cam.visibleBounds;
    final showLabels = cam.zoom >= 17;
    final visible = [
      for (final pc in parcels.values)
        if (pc.east >= b.west && pc.west <= b.east && pc.north >= b.south && pc.south <= b.north) pc,
    ];
    return Stack(
      children: [
        PolygonLayer(
          polygons: [
            for (final pc in visible)
              for (final r in pc.rings)
                Polygon(points: r, color: _line.withValues(alpha: 0.06), borderColor: _line, borderStrokeWidth: 1.6),
          ],
        ),
        if (showLabels)
          MarkerLayer(
            markers: [
              for (final pc in visible)
                Marker(
                  point: pc.center,
                  width: 90,
                  height: 22,
                  child: IgnorePointer(
                    child: Center(
                      child: Text(
                        pc.label,
                        maxLines: 1,
                        overflow: TextOverflow.fade,
                        softWrap: false,
                        style: const TextStyle(
                          color: _line,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          shadows: [Shadow(blurRadius: 3), Shadow(blurRadius: 6)],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
      ],
    );
  }
}

/// Parsele dokununca: kısa kimlik bilgisi.
Future<void> showTkgmParcelSheet(BuildContext context, TkgmParcel pc, {required LatLng at}) {
  String v(String k) => '${pc.props[k] ?? ''}'.trim();
  final rows = <(String, String)>[
    ('İl / İlçe', [v('ilAd'), v('ilceAd')].where((e) => e.isNotEmpty).join(' / ')),
    ('Mahalle', v('mahalleAd')),
    ('Ada / Parsel', pc.label),
    ('Alan', v('alan').isEmpty ? '' : '${v('alan')} m²'),
    ('Nitelik', v('nitelik')),
    ('Pafta', v('pafta')),
  ].where((r) => r.$2.isNotEmpty).toList();
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: AppColors.surface,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.grid_on_rounded, color: _line),
                const SizedBox(width: 10),
                Text('Parsel ${pc.label}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              ],
            ),
            const SizedBox(height: 12),
            for (final r in rows)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 110,
                      child: Text(r.$1, style: const TextStyle(color: AppColors.textDim)),
                    ),
                    Expanded(child: Text(r.$2)),
                  ],
                ),
              ),
            const SizedBox(height: 12),
            RouteButtons(point: at, label: 'Parsel ${pc.label}'),
            const SizedBox(height: 8),
            const Text(
              'Kaynak: TKGM Parsel Sorgu. Bilgi amaçlıdır, resmi işlemde kullanılamaz.',
              style: TextStyle(fontSize: 11, color: AppColors.textDim),
            ),
          ],
        ),
      ),
    ),
  );
}
