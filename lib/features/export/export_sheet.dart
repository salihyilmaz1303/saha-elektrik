import 'package:flutter_map/flutter_map.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/ui/theme.dart';
import '../map/point_models.dart';
import '../tkgm/tkgm_parcels.dart';
import 'map_export.dart';

/// "Haritayı kaydet" penceresi: haritadaki çizimleri, TKGM parsellerini ve
/// noktaları anlık olarak koordinatlı DWG/DXF verir.
Future<void> showMapExportSheet(
  BuildContext context, {
  required List<ExportDrawing> drawings,
  required List<TkgmParcel> parcels,
  required List<GeoPoint> points,
  required LatLngBounds screen,
  required String baseName,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.surface,
    showDragHandle: true,
    builder: (ctx) => _ExportSheet(
      drawings: drawings,
      parcels: parcels,
      points: points,
      screen: areaOf(screen.southWest, screen.northEast),
      baseName: baseName,
    ),
  );
}

class _ExportSheet extends StatefulWidget {
  const _ExportSheet({
    required this.drawings,
    required this.parcels,
    required this.points,
    required this.screen,
    required this.baseName,
  });
  final List<ExportDrawing> drawings;
  final List<TkgmParcel> parcels;
  final List<GeoPoint> points;
  final ExportArea screen;
  final String baseName;

  @override
  State<_ExportSheet> createState() => _ExportSheetState();
}

class _ExportSheetState extends State<_ExportSheet> {
  late bool _drawings = widget.drawings.isNotEmpty;
  late bool _parcels = widget.parcels.isNotEmpty;
  late bool _points = widget.points.isNotEmpty;
  bool _onlyScreen = true;
  MapExportFormat _format = MapExportFormat.dwg;
  String? _busy;
  String? _error;

  ExportArea? get _area => _onlyScreen ? widget.screen : null;

  (Object, ({MapExportSummary summary, int zone}))? _pv;

  ({MapExportSummary summary, int zone}) get _preview {
    final key = (_drawings, _parcels, _points, _onlyScreen);
    final c = _pv;
    if (c != null && c.$1 == key) return c.$2;
    final r = buildMapDxf(
      drawings: _drawings ? widget.drawings : const [],
      parcels: _parcels ? widget.parcels : const [],
      points: _points ? widget.points : const [],
      area: _area,
    );
    final v = (summary: r.summary, zone: r.zone);
    _pv = (key, v);
    return v;
  }

  Future<void> _run({required bool save}) async {
    setState(() {
      _busy = _format == MapExportFormat.dwg ? 'DWG yazılıyor…' : 'DXF yazılıyor…';
      _error = null;
    });
    try {
      final r = await writeMapExport(
        format: _format,
        baseName: widget.baseName,
        drawings: _drawings ? widget.drawings : const [],
        parcels: _parcels ? widget.parcels : const [],
        points: _points ? widget.points : const [],
        area: _area,
      );
      if (!mounted) return;
      final name = r.file.uri.pathSegments.last;
      if (save) {
        final ok = await saveExportedFile(r.file, _format);
        if (!mounted) return;
        if (!ok) {
          setState(() => _busy = null);
          return;
        }
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('$name kaydedildi (${r.summary})'),
            behavior: SnackBarBehavior.floating,
            margin: const EdgeInsets.fromLTRB(16, 0, 16, 150),
          ),
        );
      } else {
        await shareExportedFile(r.file, _format, '${widget.baseName} (${r.summary})');
        if (mounted) Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = null;
          _error = '$e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final pv = _preview;
    final empty = pv.summary.total == 0;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Haritayı kaydet', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text(
              'Koordinatlı çizim: ITRF96 3° TM, DOM ${pv.zone} (Y sağa, X yukarı).',
              style: const TextStyle(fontSize: 12, color: AppColors.textDim),
            ),
            const SizedBox(height: 8),
            _check(
              'Proje çizimleri',
              widget.drawings.isEmpty
                  ? 'Haritada açık çizim yok'
                  : '${widget.drawings.map((d) => d.name).join(', ')} · görünen katmanlar',
              Icons.architecture_rounded,
              _drawings,
              widget.drawings.isEmpty ? null : (v) => setState(() => _drawings = v),
            ),
            _check(
              'TKGM parselleri',
              widget.parcels.isEmpty ? 'Yüklü parsel yok' : 'Sınırlar + ada/parsel yazısı',
              Icons.grid_on_rounded,
              _parcels,
              widget.parcels.isEmpty ? null : (v) => setState(() => _parcels = v),
            ),
            _check(
              'Noktalar',
              widget.points.isEmpty ? 'Nokta yok' : '${widget.points.length} nokta (ad, kot)',
              Icons.place_rounded,
              _points,
              widget.points.isEmpty ? null : (v) => setState(() => _points = v),
            ),
            const SizedBox(height: 8),
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: true, label: Text('Ekrandaki alan'), icon: Icon(Icons.crop_free_rounded)),
                ButtonSegment(value: false, label: Text('Tümü'), icon: Icon(Icons.public_rounded)),
              ],
              selected: {_onlyScreen},
              onSelectionChanged: (s) => setState(() => _onlyScreen = s.first),
            ),
            const SizedBox(height: 10),
            SegmentedButton<MapExportFormat>(
              segments: const [
                ButtonSegment(value: MapExportFormat.dwg, label: Text('DWG (AutoCAD 2000)')),
                ButtonSegment(value: MapExportFormat.dxf, label: Text('DXF')),
              ],
              selected: {_format},
              onSelectionChanged: (s) => setState(() => _format = s.first),
            ),
            const SizedBox(height: 10),
            Text(
              empty ? 'Seçilen alanda kaydedilecek bir şey yok.' : 'İçerik: ${pv.summary}',
              style: TextStyle(color: empty ? AppColors.amber : AppColors.text),
            ),
            if (_error != null) ...[
              const SizedBox(height: 6),
              Text(_error!, style: const TextStyle(color: AppColors.red)),
            ],
            const SizedBox(height: 12),
            if (_busy != null)
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2.5, color: AppColors.cyan),
                  ),
                  const SizedBox(width: 12),
                  Text(_busy!),
                ],
              )
            else
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: empty ? null : () => _run(save: false),
                      icon: const Icon(Icons.share_rounded),
                      label: const Text('Paylaş'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: empty ? null : () => _run(save: true),
                      icon: const Icon(Icons.save_alt_rounded),
                      label: const Text('Kaydet'),
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _check(String title, String sub, IconData icon, bool value, ValueChanged<bool>? onChanged) => CheckboxListTile(
    contentPadding: EdgeInsets.zero,
    secondary: Icon(icon, color: onChanged == null ? AppColors.textDim : AppColors.cyan),
    title: Text(title),
    subtitle: Text(sub, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)),
    value: value && onChanged != null,
    onChanged: onChanged == null ? null : (v) => onChanged(v ?? false),
  );
}
