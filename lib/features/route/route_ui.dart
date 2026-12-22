import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/ui/format.dart';
import '../../core/ui/theme.dart';
import '../map/location_service.dart';
import 'route_service.dart';

/// Google Haritalar'ı hedefe navigasyonla açar; yoksa başka harita uygulaması
/// ya da tarayıcı.
Future<void> startNavigation(BuildContext context, LatLng to) async {
  final messenger = ScaffoldMessenger.of(context);
  for (final u in navigationUris(to, RouteController.instance.mode.value)) {
    try {
      if (await launchUrl(u, mode: LaunchMode.externalApplication)) return;
    } catch (_) {
      // Bu adresi açan uygulama yok, sıradakini dene.
    }
  }
  messenger.showSnackBar(const SnackBar(content: Text('Navigasyon uygulaması bulunamadı')));
}

/// Bilgi pencerelerindeki (parsel, çizim, nokta) düğmeler: pencereyi kapatır,
/// rotayı haritada gösterir ya da navigasyonu açar.
class RouteButtons extends StatelessWidget {
  const RouteButtons({super.key, required this.point, required this.label});
  final LatLng point;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: FilledButton.tonalIcon(
          onPressed: () {
            Navigator.pop(context);
            RouteController.instance
              ..select(point, label)
              ..route();
          },
          icon: const Icon(Icons.directions_rounded, size: 18),
          label: const Text('Yol tarifi'),
        ),
      ),
      const SizedBox(width: 8),
      Expanded(
        child: FilledButton.tonalIcon(
          onPressed: () => startNavigation(context, point),
          icon: const Icon(Icons.navigation_rounded, size: 18),
          label: const Text('Navigasyon'),
        ),
      ),
    ],
  );
}

/// Rota çizgisi ve hedef iğnesi.
class RouteLayer extends StatelessWidget {
  const RouteLayer({super.key, required this.controller});
  final RouteController controller;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<RouteTarget?>(
    valueListenable: controller.target,
    builder: (context, t, _) {
      if (t == null) return const SizedBox.shrink();
      final path = t.path;
      return Stack(
        children: [
          if (path != null && path.points.isNotEmpty)
            PolylineLayer(
              polylines: [
                Polyline(
                  points: path.points,
                  color: const Color(0xFF2F7BFF),
                  strokeWidth: 6,
                  borderColor: Colors.white,
                  borderStrokeWidth: 2,
                ),
                // Yolun bittiği yerden hedefe kadar arazi kısmı.
                Polyline(
                  points: [path.points.last, t.point],
                  color: Colors.white,
                  strokeWidth: 3,
                  pattern: StrokePattern.dashed(segments: const [10, 8]),
                ),
              ],
            ),
          MarkerLayer(
            markers: [
              Marker(
                point: t.point,
                width: 44,
                height: 44,
                alignment: Alignment.topCenter,
                rotate: true,
                child: const IgnorePointer(
                  child: Icon(Icons.location_on, size: 44, color: AppColors.red, shadows: [Shadow(blurRadius: 8)]),
                ),
              ),
            ],
          ),
        ],
      );
    },
  );
}

/// Haritanın altındaki hedef kartı: uzaklık, süre, yol tarifi, navigasyon.
class RouteCard extends StatelessWidget {
  const RouteCard({super.key, required this.controller});
  final RouteController controller;

  static const _far = 75.0;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([controller.target, controller.mode, LocationService.instance.position]),
    builder: (context, _) {
      final t = controller.target.value;
      if (t == null) return const SizedBox.shrink();
      return _card(context, t, LocationService.instance.position.value);
    },
  );

  Widget _card(BuildContext context, RouteTarget t, Position? pos) {
    const d = Distance();
    final here = pos == null ? null : LatLng(pos.latitude, pos.longitude);
    final path = t.path;
    final progress = path == null || here == null ? null : path.progress(here);
    final offRoad = path == null || path.points.isEmpty ? 0.0 : d.distance(path.points.last, t.point);

    final String main;
    if (path != null) {
      final left = progress?.remaining ?? path.distance;
      final secs = path.distance == 0 ? 0.0 : path.duration * left / path.distance;
      main = '${_dist(left)} · ${fmtDuration(secs)}';
    } else if (here != null) {
      main = '${_dist(d.distance(here, t.point))} kuş uçuşu';
    } else {
      main = 'Konum bekleniyor';
    }
    final strayed = progress != null && progress.offset > _far;

    return Container(
      padding: const EdgeInsets.fromLTRB(14, 8, 8, 10),
      decoration: BoxDecoration(
        color: AppColors.surface.withValues(alpha: 0.95),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.border),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    t.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: AppColors.textDim, fontSize: 12.5),
                  ),
                ),
                for (final (m, icon, tip) in const [
                  (TravelMode.car, Icons.directions_car_rounded, 'Araçla'),
                  (TravelMode.foot, Icons.directions_walk_rounded, 'Yürüyerek'),
                ])
                  _icon(icon, tip, () => controller.setMode(m), on: controller.mode.value == m),
                _icon(Icons.close_rounded, 'Kapat', controller.clear),
              ],
            ),
            Text(
              main,
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
            if (offRoad > 20) _note('Yol bitince hedefe ${_dist(offRoad)} daha var (kesikli çizgi)'),
            if (strayed) _note('Rotadan uzaksınız, yenileyin', AppColors.amber),
            if (t.error != null) _note(t.error!, AppColors.red),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: FilledButton.tonal(
                    style: _btn,
                    onPressed: t.loading ? null : controller.route,
                    child: t.loading
                        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.5))
                        : _label(path == null ? 'Yol tarifi' : 'Yenile'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton(
                    style: _btn,
                    onPressed: () => startNavigation(context, t.point),
                    child: _label('Navigasyon'),
                  ),
                ),
              ],
            ),
            if (path != null)
              InkWell(
                onTap: () => launchUrl(
                  Uri.parse('https://www.openstreetmap.org/fixthemap'),
                  mode: LaunchMode.externalApplication,
                ).catchError((_) => false),
                child: const Padding(
                  padding: EdgeInsets.only(top: 6),
                  child: Text(
                    'Rota: FOSSGIS / OSRM · © OpenStreetMap · Haritayı düzelt',
                    style: TextStyle(fontSize: 9.5, color: AppColors.textDim),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  static final _btn = FilledButton.styleFrom(
    minimumSize: const Size.fromHeight(42),
    padding: const EdgeInsets.symmetric(horizontal: 8),
  );

  static Widget _label(String s) => FittedBox(fit: BoxFit.scaleDown, child: Text(s));

  static Widget _note(String s, [Color c = AppColors.textDim]) => Padding(
    padding: const EdgeInsets.only(top: 2),
    child: Text(s, style: TextStyle(fontSize: 12, color: c)),
  );

  static Widget _icon(IconData i, String tip, VoidCallback onTap, {bool on = false}) => IconButton(
    tooltip: tip,
    visualDensity: VisualDensity.compact,
    onPressed: onTap,
    icon: Icon(i, size: 20, color: on ? AppColors.cyan : AppColors.textDim),
  );

  static String _dist(double m) => m < 1000 ? '${fmt(m, 0)} m' : '${fmt(m / 1000, 1)} km';
}
