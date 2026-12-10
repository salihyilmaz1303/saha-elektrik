import 'package:material_ui/material_ui.dart';

import '../../core/ui/format.dart';
import '../../core/ui/theme.dart';
import '../projects/models.dart';
import 'map_page.dart' show pointColor, pointIcon;
import 'point_export.dart';
import 'point_models.dart';
import 'point_repository.dart';
import 'point_sheets.dart';

/// Nokta listesi: arama, düzenleme, silme, dışa aktarma. Bir noktaya
/// dokunulunca haritada o noktaya gidilir.
class PointsPage extends StatefulWidget {
  const PointsPage({super.key, this.projectId, required this.projects});
  final int? projectId;
  final List<Project> projects;
  @override
  State<PointsPage> createState() => _PointsPageState();
}

class _PointsPageState extends State<PointsPage> {
  final _repo = PointRepository.instance;
  String _q = '';

  String get _title {
    for (final p in widget.projects) {
      if (p.id == widget.projectId) return p.name;
    }
    return 'Tüm noktalar';
  }

  List<GeoPoint> _filtered() {
    final all = _repo.forProject(widget.projectId);
    if (_q.isEmpty) return all;
    final q = _q.toLowerCase();
    return all.where((p) => p.name.toLowerCase().contains(q) || p.note.toLowerCase().contains(q)).toList();
  }

  Future<void> _export(List<GeoPoint> pts) async {
    if (pts.isEmpty) return;
    final f = await showModalBottomSheet<ExportFormat>(
      context: context,
      backgroundColor: AppColors.surface,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(
                '${pts.length} nokta dışa aktarılacak',
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
              ),
            ),
            for (final f in ExportFormat.values)
              ListTile(
                leading: Icon(switch (f) {
                  ExportFormat.csv => Icons.table_chart_outlined,
                  ExportFormat.kml => Icons.public_rounded,
                  ExportFormat.dxf => Icons.architecture_rounded,
                }, color: AppColors.cyan),
                title: Text(f.label),
                onTap: () => Navigator.pop(ctx, f),
              ),
          ],
        ),
      ),
    );
    if (f == null) return;
    try {
      await sharePoints(pts, f, baseName: _title);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Dışa aktarılamadı: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: _repo.points,
      builder: (context, _, _) {
        final pts = _filtered();
        return Scaffold(
          appBar: AppBar(
            title: Text(_title, overflow: TextOverflow.ellipsis),
            actions: [
              IconButton(
                tooltip: 'Dışa aktar (CSV / KML / DXF)',
                icon: const Icon(Icons.ios_share_rounded),
                onPressed: pts.isEmpty ? null : () => _export(pts),
              ),
            ],
            bottom: PreferredSize(
              preferredSize: const Size.fromHeight(60),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                child: TextField(
                  decoration: const InputDecoration(
                    hintText: 'Ad veya açıklamada ara',
                    prefixIcon: Icon(Icons.search_rounded),
                  ),
                  onChanged: (v) => setState(() => _q = v.trim()),
                ),
              ),
            ),
          ),
          body: pts.isEmpty
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(32),
                    child: Text(
                      'Nokta yok. Haritada "Nokta al" ile GPS noktası alın ya da haritaya uzun basın.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: AppColors.textDim),
                    ),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 40),
                  itemCount: pts.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (_, i) {
                    final p = pts[i];
                    final t = p.tm;
                    return Dismissible(
                      key: ValueKey(p.id),
                      direction: DismissDirection.endToStart,
                      confirmDismiss: (_) => confirmDeletePoint(context, p),
                      background: Container(
                        alignment: Alignment.centerRight,
                        padding: const EdgeInsets.only(right: 24),
                        decoration: BoxDecoration(
                          color: AppColors.red.withValues(alpha: 0.2),
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: const Icon(Icons.delete_outline, color: AppColors.red),
                      ),
                      child: Material(
                        color: AppColors.surface,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                          side: const BorderSide(color: Color(0x1AFFFFFF)),
                        ),
                        child: ListTile(
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                          leading: CircleAvatar(
                            backgroundColor: pointColor(p.kind).withValues(alpha: 0.14),
                            child: Icon(pointIcon(p.kind), color: pointColor(p.kind), size: 20),
                          ),
                          title: Text(p.name, style: const TextStyle(fontWeight: FontWeight.w800)),
                          subtitle: Text(
                            'Y ${fmt(t.easting, 2)}  X ${fmt(t.northing, 2)}'
                            '${p.accuracy == null ? '' : '  ±${fmt(p.accuracy, 1)} m'}\n'
                            '${fmtDateTime(p.createdAt)}${p.note.isEmpty ? '' : ' · ${p.note}'}',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12.5, fontFeatures: [FontFeature.tabularFigures()]),
                          ),
                          isThreeLine: true,
                          trailing: IconButton(
                            tooltip: 'Düzenle',
                            icon: const Icon(Icons.edit_outlined, size: 20),
                            onPressed: () => showAddPointSheet(context, existing: p, projects: widget.projects),
                          ),
                          onTap: () => Navigator.pop(context, p),
                        ),
                      ),
                    );
                  },
                ),
        );
      },
    );
  }
}
