import 'package:material_ui/material_ui.dart';

import '../../core/ui/theme.dart';
import '../../core/ui/widgets.dart';

/// Harita sekmesi — 3. aşamada canlı GPS, nokta alma, DXF/DWG katmanı
/// (ITRF96 3° TM → WGS84, bkz. core/geo/tm_projection.dart) ve TKGM parsel
/// sorgusu buraya gelecek. Veritabanında `points` ve `layers` tabloları hazır.
class MapPage extends StatelessWidget {
  const MapPage({super.key});

  @override
  Widget build(BuildContext context) {
    const upcoming = [
      (Icons.my_location_rounded, 'Canlı konum', 'Harita üzerinde anlık GPS konumu ve doğruluk halkası'),
      (Icons.add_location_alt_outlined, 'Nokta al', 'Bulunduğun yerden nokta al, isim ver, işe bağla, KML/CSV/DXF dışa aktar'),
      (Icons.layers_outlined, 'DXF / DWG proje', 'ITRF96 3° koordinatlı projeyi haritaya oturt, en yakın direği göster'),
      (Icons.grid_on_rounded, 'TKGM parsel', 'Ada/parsel sorgusu ve parsel sınırı'),
    ];
    return Scaffold(
      body: CustomScrollView(
        slivers: [
          const SliverAppBar(
            pinned: true,
            expandedHeight: 120,
            backgroundColor: AppColors.bg,
            flexibleSpace: FlexibleSpaceBar(
              titlePadding: EdgeInsetsDirectional.only(start: 20, bottom: 14),
              title: Text('Harita', style: TextStyle(fontWeight: FontWeight.w800)),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 110),
            sliver: SliverList.list(
              children: [
                GlowCard(
                  glow: true,
                  child: Row(
                    children: [
                      const Icon(Icons.rocket_launch_outlined, color: AppColors.cyan),
                      const SizedBox(width: 12),
                      const Expanded(
                        child: Text(
                          'Harita modülü bir sonraki aşamada geliyor. Altyapısı (koordinat dönüşümü, nokta tabloları) hazır.',
                          style: TextStyle(height: 1.35),
                        ),
                      ),
                    ],
                  ),
                ),
                const SectionTitle('Planlanan özellikler'),
                for (final u in upcoming)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: GlowCard(
                      child: Row(
                        children: [
                          Icon(u.$1, color: AppColors.violet),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(u.$2, style: const TextStyle(fontWeight: FontWeight.w700)),
                                const SizedBox(height: 2),
                                Text(u.$3, style: const TextStyle(color: AppColors.textDim, fontSize: 12.5)),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
