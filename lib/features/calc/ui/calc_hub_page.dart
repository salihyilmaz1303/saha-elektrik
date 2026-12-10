import 'package:material_ui/material_ui.dart';

import '../../../core/ui/theme.dart';
import '../../../core/ui/widgets.dart';
import 'calc_frame.dart';
import 'misc_pages.dart';
import 'pole_force_page.dart';
import 'power_pages.dart';
import 'voltage_pages.dart';

class _CalcItem {
  const _CalcItem(this.title, this.subtitle, this.icon, this.color, this.builder);
  final String title, subtitle;
  final IconData icon;
  final Color color;
  final Widget Function() builder;
}

final _items = <_CalcItem>[
  _CalcItem(
    'Direk tepe kuvveti',
    'Taşıyıcı · köşe · durdurucu · nihayet',
    Icons.cell_tower_rounded,
    AppColors.cyan,
    () => const PoleForcePage(),
  ),
  _CalcItem(
    'Gerilim düşümü',
    'AG / OG · çoklu yük',
    Icons.trending_down_rounded,
    AppColors.violet,
    () => const VoltageDropPage(),
  ),
  _CalcItem('Kesit seçimi', 'Akım + düşüm', Icons.cable_rounded, AppColors.lime, () => const CableSectionPage()),
  _CalcItem('Kısa devre', 'Ik3 · Ik1 · ip', Icons.flash_on_rounded, AppColors.amber, () => const ShortCircuitPage()),
  _CalcItem(
    'Trafo yüklenmesi',
    'Faz akımlarından',
    Icons.electrical_services_rounded,
    AppColors.cyan,
    () => const TrafoLoadPage(),
  ),
  _CalcItem(
    'Kompanzasyon',
    'kVAr · reaktif oran',
    Icons.battery_charging_full_rounded,
    AppColors.violet,
    () => const CompensationPage(),
  ),
  _CalcItem(
    'Topraklama',
    'Çubuk · şerit · ağ',
    Icons.vertical_align_bottom_rounded,
    AppColors.lime,
    () => const GroundingPage(),
  ),
  _CalcItem(
    'Ohm ve güç',
    'U · I · R · P · S · Q',
    Icons.functions_rounded,
    AppColors.amber,
    () => const OhmPowerPage(),
  ),
  _CalcItem('Sehim', 'f = g·a²/8T', Icons.show_chart_rounded, AppColors.cyan, () => const SagPage()),
  _CalcItem(
    'İletken tablosu',
    'ACSR · AER · OG ABC',
    Icons.table_chart_outlined,
    AppColors.violet,
    () => const ConductorTablePage(),
  ),
];

/// Hesaplamalar sekmesi. Açılan her hesap sayfası bellekte kalır (IndexedStack):
/// geri dönüp tekrar açtığınızda girdiler ve sonuçlar olduğu gibi durur.
class CalcHubPage extends StatefulWidget {
  const CalcHubPage({super.key});
  @override
  State<CalcHubPage> createState() => _CalcHubPageState();
}

class _CalcHubPageState extends State<CalcHubPage> with SingleTickerProviderStateMixin {
  int? _open;
  final _built = <int, Widget>{};
  late final AnimationController _anim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 170),
    value: 1,
  );

  void _show(int? i) {
    setState(() {
      if (i != null) _built.putIfAbsent(i, () => _items[i].builder());
      _open = i;
    });
    _anim.forward(from: 0);
  }

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _open == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _show(null);
      },
      child: CalcHubScope(
        close: () => _show(null),
        child: FadeTransition(
          opacity: CurvedAnimation(parent: _anim, curve: Curves.easeOut),
          child: ScaleTransition(
            scale: Tween(begin: 0.985, end: 1.0).animate(CurvedAnimation(parent: _anim, curve: Curves.easeOutCubic)),
            child: IndexedStack(
              index: _open == null ? 0 : _open! + 1,
              children: [
                _grid(),
                for (var i = 0; i < _items.length; i++)
                  TickerMode(enabled: _open == i, child: _built[i] ?? const SizedBox.shrink()),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _grid() {
    return CustomScrollView(
      slivers: [
        const SliverAppBar(
          pinned: true,
          expandedHeight: 120,
          backgroundColor: AppColors.bg,
          flexibleSpace: FlexibleSpaceBar(
            titlePadding: EdgeInsetsDirectional.only(start: 20, bottom: 14),
            title: Text('Hesaplamalar', style: TextStyle(fontWeight: FontWeight.w800)),
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 110),
          sliver: SliverGrid.builder(
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
              childAspectRatio: 0.92,
            ),
            itemCount: _items.length,
            itemBuilder: (_, i) {
              final it = _items[i];
              final first = i == 0;
              return GlowCard(
                glow: first,
                onTap: () => _show(i),
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: it.color.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: it.color.withValues(alpha: 0.35)),
                      ),
                      child: Icon(it.icon, color: it.color, size: 24),
                    ),
                    const Spacer(),
                    Text(it.title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15.5)),
                    const SizedBox(height: 2),
                    Text(
                      it.subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: AppColors.textDim, fontSize: 12),
                    ),
                    if (_built.containsKey(i))
                      const Padding(
                        padding: EdgeInsets.only(top: 4),
                        child: Text('● açık', style: TextStyle(color: AppColors.lime, fontSize: 10.5)),
                      ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
