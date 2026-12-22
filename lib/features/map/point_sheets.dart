import 'package:flutter/services.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/geo/crs.dart';
import '../../core/ui/app_nav.dart';
import '../../core/ui/format.dart';
import '../../core/ui/theme.dart';
import '../projects/models.dart';
import '../route/route_ui.dart';
import 'location_service.dart';
import 'map_page.dart' show pointColor, pointIcon;
import 'point_models.dart';
import 'point_repository.dart';
import 'precision_panel.dart';
import 'stakeout_page.dart';

/// Nokta ekleme/düzenleme. [at] verilirse (haritada uzun basma) o konum,
/// verilmezse canlı GPS kullanılır. [existing] verilirse düzenleme yapılır.
Future<GeoPoint?> showAddPointSheet(
  BuildContext context, {
  LatLng? at,
  GeoPoint? existing,
  required List<Project> projects,
}) {
  return showModalBottomSheet<GeoPoint>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: AppColors.surface,
    showDragHandle: true,
    builder: (_) => _PointForm(at: at, existing: existing, projects: projects),
  );
}

class _PointForm extends StatefulWidget {
  const _PointForm({this.at, this.existing, required this.projects});
  final LatLng? at;
  final GeoPoint? existing;
  final List<Project> projects;
  @override
  State<_PointForm> createState() => _PointFormState();
}

class _PointFormState extends State<_PointForm> {
  final _repo = PointRepository.instance;
  final _loc = LocationService.instance;
  late final _name = TextEditingController();
  late final _note = TextEditingController();
  late PointKind _kind;
  int? _projectId;
  bool _autoName = true;

  /// GPS modunda kilitlenmiş ölçüm (hassas ölçümden sonra). null ise canlı.
  GpsFix? _locked;
  PrecisionSession? _session;

  bool get _editing => widget.existing != null;
  bool get _gpsMode => widget.at == null && !_editing;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _kind = e?.kind ?? _lastKind;
    _projectId = e != null ? e.projectId : AppNav.mapProject.value;
    _name.text = e?.name ?? _repo.nextName(_kind, _projectId);
    _autoName = e == null;
    _note.text = e?.note ?? '';
    if (_gpsMode) _loc.position.addListener(_tick);
  }

  static PointKind _lastKind = PointKind.nokta;

  void _tick() {
    if (_locked == null && mounted) setState(() {});
  }

  @override
  void dispose() {
    _session?.dispose();
    _loc.position.removeListener(_tick);
    _name.dispose();
    _note.dispose();
    super.dispose();
  }

  GpsFix? get _fix {
    final e = widget.existing;
    if (e != null) return GpsFix(lat: e.lat, lon: e.lon, alt: e.alt, accuracy: e.accuracy);
    final at = widget.at;
    if (at != null) return GpsFix(lat: at.latitude, lon: at.longitude);
    if (_locked != null) return _locked;
    final m = _session?.stats.value?.mean;
    if (m != null) return m;
    final p = _loc.position.value;
    return p == null ? null : GpsFix.of(p);
  }

  void _renumber() {
    if (_autoName) _name.text = _repo.nextName(_kind, _projectId);
  }

  void _startMeasure() {
    HapticFeedback.selectionClick();
    _session?.dispose();
    setState(() {
      _locked = null;
      _session = _loc.startPrecision();
    });
  }

  void _finishMeasure() {
    final s = _session;
    if (s == null) return;
    final fix = s.stop();
    HapticFeedback.mediumImpact();
    setState(() {
      _session = null;
      _locked = fix;
    });
    s.dispose();
  }

  Future<void> _save() async {
    if (_session != null) _finishMeasure();
    final fix = _fix;
    final name = _name.text.trim();
    if (fix == null || name.isEmpty) return;
    final e = widget.existing;
    final GeoPoint p;
    if (e != null) {
      p = e
        ..name = name
        ..kind = _kind
        ..note = _note.text.trim()
        ..projectId = _projectId;
    } else {
      p = GeoPoint(
        projectId: _projectId,
        name: name,
        lat: fix.lat,
        lon: fix.lon,
        alt: fix.alt,
        accuracy: fix.accuracy,
        kind: _kind,
        note: _note.text.trim(),
      );
    }
    _lastKind = _kind;
    await _repo.save(p);
    if (mounted) Navigator.pop(context, p);
  }

  @override
  Widget build(BuildContext context) {
    final fix = _fix;
    final tm = fix == null ? null : Crs.toTm(fix.lat, fix.lon, zone: widget.existing?.tmZone);
    final acc = fix?.accuracy;
    final accColor = acc == null
        ? AppColors.textDim
        : acc <= 1
        ? AppColors.lime
        : acc <= 5
        ? AppColors.amber
        : AppColors.red;
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, MediaQuery.viewInsetsOf(context).bottom + 16),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              _editing
                  ? 'Noktayı düzenle'
                  : _gpsMode
                  ? 'GPS ile nokta al'
                  : 'Haritadan nokta',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 12),
            // Koordinat kartı
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFF0A1120),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AppColors.cyan.withValues(alpha: 0.25)),
              ),
              child: tm == null
                  ? const Row(
                      children: [
                        SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                        SizedBox(width: 12),
                        Text('GPS konumu bekleniyor…'),
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(child: _kv('Y (sağa)', fmt(tm.easting, 3))),
                            Expanded(child: _kv('X (yukarı)', fmt(tm.northing, 3))),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            Expanded(child: _kv('Z', fix!.alt == null ? '—' : '${fmt(fix.alt, 2)} m')),
                            Expanded(child: _kv('DOM', '${tm.zone}°')),
                            if (acc != null) Expanded(child: _kv('Doğruluk', '±${fmtAcc(acc)}', color: accColor)),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '${fix.lat.toStringAsFixed(8)}°, ${fix.lon.toStringAsFixed(8)}°'
                          '${fix.samples > 1 ? '  ·  ${fix.samples} örnek ortalaması' : ''}',
                          style: const TextStyle(fontSize: 11.5, color: AppColors.textDim),
                        ),
                        if (!_gpsMode && !_editing)
                          const Padding(
                            padding: EdgeInsets.only(top: 4),
                            child: Text(
                              'Haritadan seçildi (GPS ölçümü değil)',
                              style: TextStyle(fontSize: 11.5, color: AppColors.amber),
                            ),
                          ),
                      ],
                    ),
            ),
            if (_gpsMode) ...[
              const SizedBox(height: 8),
              if (_session != null)
                PrecisionPanel(session: _session!, onFinish: _finishMeasure)
              else
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.tonalIcon(
                        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(46)),
                        onPressed: fix == null ? null : _startMeasure,
                        icon: const Icon(Icons.gps_fixed_rounded, size: 18),
                        label: Text(_locked == null ? 'Hassas ölçüm başlat' : 'Yeniden ölç'),
                      ),
                    ),
                    if (_locked != null) ...[
                      const SizedBox(width: 8),
                      TextButton(onPressed: () => setState(() => _locked = null), child: const Text('Canlı')),
                    ],
                  ],
                ),
            ],
            const SizedBox(height: 14),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final k in PointKind.values)
                  ChoiceChip(
                    avatar: Icon(pointIcon(k), size: 16, color: pointColor(k)),
                    label: Text(k.label),
                    selected: _kind == k,
                    showCheckmark: false,
                    onSelected: (_) => setState(() {
                      _kind = k;
                      _renumber();
                    }),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _name,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(labelText: 'Nokta adı', prefixIcon: Icon(Icons.label_outline)),
              onChanged: (_) => _autoName = false,
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<int?>(
              initialValue: _projectId,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'İş', prefixIcon: Icon(Icons.folder_outlined)),
              items: [
                const DropdownMenuItem(value: null, child: Text('— İşe bağlama —')),
                for (final p in widget.projects)
                  DropdownMenuItem(
                    value: p.id,
                    child: Text(p.name, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (v) => setState(() {
                _projectId = v;
                _renumber();
              }),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _note,
              minLines: 1,
              maxLines: 4,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'Açıklama (isteğe bağlı)',
                hintText: 'ör. 12I direk, gergi, mevcut ABC…',
                prefixIcon: Icon(Icons.notes_rounded),
              ),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
              onPressed: fix == null ? null : _save,
              icon: const Icon(Icons.check_rounded),
              label: Text(_editing ? 'Kaydet' : 'Noktayı kaydet', style: const TextStyle(fontWeight: FontWeight.w800)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _kv(String k, String v, {Color? color}) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(k, style: const TextStyle(fontSize: 10.5, color: AppColors.textDim)),
      Text(
        v,
        style: TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w800,
          color: color,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    ],
  );
}

/// Nokta ayrıntısı: koordinatlar, konumuma uzaklık, düzenle/sil/paylaş.
Future<void> showPointDetailSheet(BuildContext context, GeoPoint p, {required List<Project> projects}) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: AppColors.surface,
    showDragHandle: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) {
      final t = p.tm;
      final pos = LocationService.instance.position.value;
      String? dist;
      if (pos != null) {
        const d = Distance();
        final here = LatLng(pos.latitude, pos.longitude);
        final there = LatLng(p.lat, p.lon);
        final m = d.as(LengthUnit.Meter, here, there);
        final brg = (d.bearing(here, there) + 360) % 360;
        dist = '${m < 1000 ? '${fmt(m, 1)} m' : '${fmt(m / 1000, 2)} km'} · yön ${fmt(brg, 0)}°';
      }
      String? project;
      for (final pr in projects) {
        if (pr.id == p.projectId) project = pr.name;
      }
      final coordText =
          '${p.name}\nY=${t.easting.toStringAsFixed(3)} X=${t.northing.toStringAsFixed(3)} DOM=${t.zone}'
          '${p.alt == null ? '' : ' Z=${p.alt!.toStringAsFixed(2)}'}\n'
          '${p.lat.toStringAsFixed(8)}, ${p.lon.toStringAsFixed(8)}';
      Widget row(String k, String v, {Color? c}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(
          children: [
            SizedBox(
              width: 110,
              child: Text(k, style: const TextStyle(color: AppColors.textDim)),
            ),
            Expanded(
              child: Text(
                v,
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: c,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
      );
      return SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(pointIcon(p.kind), color: pointColor(p.kind)),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(p.name, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                  ),
                  Text(
                    p.kind.label,
                    style: TextStyle(color: pointColor(p.kind), fontWeight: FontWeight.w600),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              row('Y (sağa)', fmt(t.easting, 3)),
              row('X (yukarı)', fmt(t.northing, 3)),
              if (p.alt != null) row('Z', '${fmt(p.alt, 2)} m'),
              row('DOM', 'ITRF96 3° · ${t.zone}°'),
              row('Enlem, boylam', '${p.lat.toStringAsFixed(7)}, ${p.lon.toStringAsFixed(7)}'),
              if (p.accuracy != null) row('Doğruluk', '±${fmtAcc(p.accuracy)}'),
              row('İş', project ?? '—'),
              row('Tarih', fmtDateTime(p.createdAt)),
              if (dist != null) row('Bana uzaklık', dist, c: AppColors.lime),
              if (p.note.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(p.note, style: const TextStyle(color: AppColors.text)),
              ],
              const SizedBox(height: 14),
              FilledButton.icon(
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(46)),
                onPressed: () {
                  Navigator.pop(ctx);
                  openStakeout(context, StakeoutTarget.of(p));
                },
                icon: const Icon(Icons.near_me_rounded, size: 18),
                label: const Text('Aplikasyon (bu noktaya git)'),
              ),
              const SizedBox(height: 8),
              RouteButtons(point: LatLng(p.lat, p.lon), label: p.name),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: coordText));
                        Navigator.pop(ctx);
                        ScaffoldMessenger.of(context)
                            .showSnackBar(const SnackBar(content: Text('Koordinat kopyalandı')));
                      },
                      icon: const Icon(Icons.copy_rounded, size: 18),
                      label: const Text('Kopyala'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => SharePlus.instance.share(
                        ShareParams(
                          text: '$coordText\nhttps://www.google.com/maps/search/?api=1&query=${p.lat},${p.lon}',
                        ),
                      ),
                      icon: const Icon(Icons.share_rounded, size: 18),
                      label: const Text('Paylaş'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.tonalIcon(
                      onPressed: () {
                        Navigator.pop(ctx);
                        showAddPointSheet(context, existing: p, projects: projects);
                      },
                      icon: const Icon(Icons.edit_outlined, size: 18),
                      label: const Text('Düzenle'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton.tonalIcon(
                      style: FilledButton.styleFrom(foregroundColor: AppColors.red),
                      onPressed: () async {
                        final ok = await confirmDeletePoint(ctx, p);
                        if (ok && ctx.mounted) Navigator.pop(ctx);
                      },
                      icon: const Icon(Icons.delete_outline, size: 18),
                      label: const Text('Sil'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    },
  );
}

Future<bool> confirmDeletePoint(BuildContext context, GeoPoint p) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('${p.name} silinsin mi?'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Vazgeç')),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: AppColors.red),
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Sil'),
        ),
      ],
    ),
  );
  if (ok == true) {
    await PointRepository.instance.delete(p);
    return true;
  }
  return false;
}
