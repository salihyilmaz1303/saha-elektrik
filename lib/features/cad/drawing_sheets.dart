import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_map/flutter_map.dart' show LatLngBounds;
import 'package:flutter/services.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../core/geo/crs.dart';
import '../../core/ui/app_nav.dart';
import '../../core/ui/format.dart';
import '../../core/ui/theme.dart';
import '../cad3d/mesh_files.dart';
import '../cad3d/viewer_page.dart';
import '../map/location_service.dart';
import '../projects/models.dart';
import '../projects/project_repository.dart';
import '../route/route_ui.dart';
import 'cad_geo.dart';
import 'cad_overlay.dart';
import 'drawing_repository.dart';
import 'dxf_parser.dart' show DxfException;

const _sheetShape = RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24)));

/// Çizim (DWG/DXF/NCZ/NCN) ekleme akışı: dosya seç → iş seç (yoksa dosya
/// adıyla yeni iş) → oku (koordinat sistemi kendiliğinden) → haritada aç.
/// Eklendiyse true döner. [zoneHint]/[crs]: hızlı açmada bulunan / seçilen.
Future<bool> importDrawingFlow(BuildContext context, {String? file, int? projectId, int? zoneHint, String? crs}) async {
  final messenger = ScaffoldMessenger.of(context);
  final rootContext = Navigator.of(context, rootNavigator: true).context;
  var path = file;
  if (path == null) {
    final res = await FilePicker.pickFiles(type: FileType.any);
    if (res.isEmpty) return false;
    final f = res.first;
    path = f.path;
    if (path == null) {
      // content:// ise önbelleğe kopyala.
      final dir = await getTemporaryDirectory();
      final tmp = File(p.join(dir.path, 'incoming', f.name));
      await tmp.parent.create(recursive: true);
      await tmp.writeAsBytes(await f.readAsBytes());
      path = tmp.path;
    }
  }
  final ext = p.extension(path).toLowerCase();
  if (!context.mounted || !await _checkExt(context, path)) return false;
  final baseName = p.basenameWithoutExtension(path);

  // İş seçimi.
  var pid = projectId;
  Project? project;
  if (pid == null) {
    if (!context.mounted) return false;
    final projects = await ProjectRepository.instance.list();
    if (!context.mounted) return false;
    final choice = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: AppColors.surface,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      shape: _sheetShape,
      builder: (ctx) => _ProjectChooser(fileName: p.basename(path!), projects: projects),
    );
    if (choice == null) return false;
    if (choice > 0) {
      pid = choice;
      project = projects.where((e) => e.id == choice).firstOrNull;
    }
  } else {
    project = await ProjectRepository.instance.get(pid);
  }

  // Koordinat sistemi kendiliğinden bulunur (çizimdeki bilgi → işin dilimi
  // → GPS'e en yakın dilim); işin dilimi yoksa çizimden alınır.
  final gps = LocationService.instance.position.value;
  final zone = project?.tmZone ?? zoneHint;
  pid ??= await ProjectRepository.instance.save(Project(name: baseName));

  if (!context.mounted) return false;
  if (mesh3dExtensions.contains(ext)) return _importUnplaced(context, path, pid);
  try {
    final watch = Stopwatch()..start();
    final (d, geo) = await withProgress(
      context,
      '${ext.substring(1).toUpperCase()} okunuyor',
      () => DrawingRepository.instance.import(
        projectId: pid!,
        sourceFile: path!,
        zone: zone,
        crs: crs,
        gps: gps == null ? null : (lat: gps.latitude, lon: gps.longitude),
      ),
    );
    final pr = await ProjectRepository.instance.get(pid);
    if (pr != null && pr.tmZone == null) {
      pr.tmZone = geo.zone;
      await ProjectRepository.instance.save(pr);
    }
    AppNav.showProjectOnMap(pid);
    DrawingController.instance.fitRequest.value = (
      bounds: LatLngBounds(LatLng(geo.south, geo.west), LatLng(geo.north, geo.east)),
      auto: true,
    );
    messenger.showSnackBar(_resultSnack(d.name, geo, watch, open3d: () => _try3d(rootContext, d)));
    return true;
  } catch (e) {
    if (_onlyViewer(e) && context.mounted) return _importUnplaced(context, path, pid);
    if (context.mounted) await _error(context, 'Çizim eklenemedi', '$e');
    return false;
  }
}

/// Haritaya oturmayan (koordinatsız) ya da yalnız 3B katı içeren çizim:
/// hata yerine 3B/plan görüntüleyicide açılır.
bool _onlyViewer(Object e) => e is GeoReferenceException || e is DxfException;

Future<bool> _importUnplaced(BuildContext context, String path, int projectId) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    // Okunamayan dosya işe eklenmesin: kayıt, görünüm hazır olunca.
    await openViewer3d(
      context,
      file: path,
      title: p.basenameWithoutExtension(path),
      onReady: () => DrawingRepository.instance.importUnplaced(projectId: projectId, sourceFile: path),
    );
    messenger.showSnackBar(
      const SnackBar(
        content: Text(
          'Dosyada ülke koordinatı olmadığı için haritaya konmadı. İşteki çizimlerden "3B" ile yeniden açabilirsiniz.',
        ),
      ),
    );
    return true;
  } catch (e) {
    if (context.mounted) await _error(context, 'Çizim eklenemedi', '$e');
    return false;
  }
}

Future<void> _try3d(BuildContext context, Drawing d) async {
  try {
    await openDrawing3d(context, d);
  } catch (e) {
    if (context.mounted) await _error(context, '3B görünüm açılamadı', '$e');
  }
}

/// Dosyayı işe bağlamadan haritada açar (WhatsApp / Dosyalar → "Birlikte
/// aç"). Haritanın üstündeki çubuktan istenirse bir işe kaydedilir.
Future<void> openDrawingQuick(BuildContext context, String path, {int? zone, String? crs}) async {
  if (!await _checkExt(context, path)) return;
  if (!context.mounted) return;
  if (mesh3dExtensions.contains(p.extension(path).toLowerCase())) return _quickViewer(context, path);
  final messenger = ScaffoldMessenger.of(context);
  final rootContext = Navigator.of(context, rootNavigator: true).context;
  // Dilim önerisi: haritadaki işin dilimi, yoksa GPS'e en yakın dilim.
  final active = AppNav.mapProject.value;
  final project = active == null ? null : await ProjectRepository.instance.get(active);
  final gps = LocationService.instance.position.value;
  final z = zone ?? project?.tmZone;
  if (!context.mounted) return;
  try {
    final watch = Stopwatch()..start();
    final ext = p.extension(path).toLowerCase();
    final (d, geo) = await withProgress(
      context,
      '${ext.substring(1).toUpperCase()} okunuyor',
      () => DrawingRepository.instance.readQuick(
        path,
        zone: z,
        crs: crs,
        gps: gps == null ? null : (lat: gps.latitude, lon: gps.longitude),
      ),
    );
    AppNav.tab.value = AppNav.mapTab;
    DrawingController.instance.showQuick(d, geo);
    messenger.showSnackBar(_resultSnack(d.name, geo, watch, open3d: () => _try3d(rootContext, d)));
  } catch (e) {
    if (!context.mounted) return;
    if (_onlyViewer(e)) return _quickViewer(context, path);
    await _error(context, 'Çizim açılamadı', '$e');
  }
}

Future<void> _quickViewer(BuildContext context, String path) async {
  try {
    await openViewer3d(context, file: path, title: p.basenameWithoutExtension(path));
  } catch (e) {
    if (context.mounted) await _error(context, 'Çizim açılamadı', '$e');
  }
}

/// "ITRF96 3° · DOM 33 (çizimdeki yazılar; Y/X ters)".
String crsSummary(CrsFit f) {
  final extra = [f.reason, if (f.adjustments.isNotEmpty) f.adjustments].where((e) => e.isNotEmpty).join('; ');
  return extra.isEmpty ? f.choice.label : '${f.choice.label} ($extra)';
}

SnackBar _resultSnack(String name, GeoDrawing geo, Stopwatch watch, {required VoidCallback open3d}) {
  final eq = geo.marks.length;
  final secs = (watch.elapsedMilliseconds / 1000).toStringAsFixed(1).replaceAll('.', ',');
  return SnackBar(
    behavior: SnackBarBehavior.floating,
    margin: const EdgeInsets.fromLTRB(16, 0, 16, 150),
    action: geo.has3d ? SnackBarAction(label: '3B gör', onPressed: open3d) : null,
    content: Text(
      '$name: ${geo.shapes.length} çizgi, ${geo.texts.length} yazı, ${geo.layers.length} katman'
      '${eq > 0 ? ', $eq direk/trafo vb.' : ''} ($secs sn)\n${crsSummary(geo.crs)}',
    ),
  );
}

Future<bool> _checkExt(BuildContext context, String path) async {
  final ext = p.extension(path).toLowerCase();
  if (drawingExtensions.contains(ext) || mesh3dExtensions.contains(ext)) return true;
  if (context.mounted) {
    await _error(
      context,
      'Bu dosya açılamaz',
      '${unsupportedFormats[ext] ?? 'Yalnızca $drawingExtensionsText dosyaları açılabilir.'}\n(${p.basename(path)})',
    );
  }
  return false;
}

/// [job] sürerken geçen süreyi gösteren bir bekleme penceresi açar.
///
/// Pencere kök gezginde açılır ve kapatırken tam o rota kaldırılır. (Önceden
/// sekmenin gezgini kapatılıyordu: pencere ekranda kalıyor, "okunuyor"da
/// takılı görünüyordu.)
Future<T> withProgress<T>(BuildContext context, String label, Future<T> Function() job) async {
  final rootNav = Navigator.of(context, rootNavigator: true);
  final status = ValueNotifier('$label…');
  final watch = Stopwatch()..start();
  final ticker = Timer.periodic(const Duration(seconds: 1), (_) {
    status.value = '$label… ${watch.elapsed.inSeconds} sn';
  });
  final route = DialogRoute<void>(
    context: rootNav.context,
    barrierDismissible: false,
    builder: (_) => PopScope(
      canPop: false,
      child: AlertDialog(
        content: Row(
          children: [
            const SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 3)),
            const SizedBox(width: 18),
            Expanded(
              child: ValueListenableBuilder<String>(valueListenable: status, builder: (_, s, _) => Text(s)),
            ),
          ],
        ),
      ),
    ),
  );
  rootNav.push(route);
  try {
    return await job();
  } finally {
    ticker.cancel();
    if (route.isActive) rootNav.removeRoute(route);
  }
}

/// İşe kaydedilmemiş (hızlı açılmış) çizim için haritanın üstündeki çubuk:
/// ad, koordinat sistemi, Kaydet, Kapat.
class QuickDrawingBar extends StatelessWidget {
  const QuickDrawingBar({super.key});

  @override
  Widget build(BuildContext context) {
    final c = DrawingController.instance;
    return ValueListenableBuilder<QuickDrawing?>(
      valueListenable: c.quick,
      builder: (context, q, _) {
        if (q == null) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Material(
            color: AppColors.surface.withValues(alpha: 0.94),
            borderRadius: BorderRadius.circular(16),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
              child: Row(
                children: [
                  const Icon(Icons.architecture_rounded, color: AppColors.cyan, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          q.drawing.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        const Text('Kaydedilmedi', style: TextStyle(fontSize: 11.5, color: AppColors.textDim)),
                      ],
                    ),
                  ),
                  if (q.geo.has3d) TextButton(onPressed: () => _try3d(context, q.drawing), child: const Text('3B')),
                  TextButton(
                    onPressed: () async {
                      final v = await showCrsPicker(context, current: q.drawing.crs, detected: q.geo.crs);
                      if (v == null || !context.mounted) return;
                      final crs = v == 'auto' ? null : v;
                      await openDrawingQuick(
                        context,
                        q.drawing.sourcePath!,
                        zone: CrsChoice.decode(crs)?.system.isTm3 == true ? CrsChoice.decode(crs)!.zone : null,
                        crs: crs,
                      );
                    },
                    child: Text(q.geo.crs.choice.short),
                  ),
                  FilledButton(
                    onPressed: () async {
                      final ok = await importDrawingFlow(
                        context,
                        file: q.drawing.sourcePath,
                        zoneHint: q.geo.zone,
                        crs: q.drawing.crs,
                      );
                      if (ok && c.quick.value == q) c.closeQuick();
                    },
                    child: const Text('Kaydet'),
                  ),
                  IconButton(tooltip: 'Kapat', onPressed: c.closeQuick, icon: const Icon(Icons.close_rounded)),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

Future<void> _error(BuildContext context, String title, String msg) => showDialog<void>(
  context: context,
  builder: (ctx) => AlertDialog(
    title: Text(title),
    content: Text(msg),
    actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Tamam'))],
  ),
);

class _ProjectChooser extends StatelessWidget {
  const _ProjectChooser({required this.fileName, required this.projects});
  final String fileName;
  final List<Project> projects;
  @override
  Widget build(BuildContext context) {
    final active = AppNav.mapProject.value;
    return SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
            child: Text(
              fileName,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text('Hangi işe eklensin?', style: TextStyle(color: AppColors.textDim)),
          ),
          ListTile(
            leading: const Icon(Icons.create_new_folder_rounded, color: AppColors.lime),
            title: const Text('Yeni iş oluştur'),
            subtitle: const Text('İş adı dosya adından verilir, sonra değiştirebilirsiniz'),
            onTap: () => Navigator.pop(context, -1),
          ),
          for (final pr in [...projects.where((e) => e.id == active), ...projects.where((e) => e.id != active)])
            ListTile(
              leading: Icon(pr.id == active ? Icons.folder_rounded : Icons.folder_outlined, color: AppColors.cyan),
              title: Text(pr.name),
              subtitle: pr.id == active ? const Text('Haritadaki iş') : (pr.code.isEmpty ? null : Text(pr.code)),
              onTap: () => Navigator.pop(context, pr.id),
            ),
        ],
      ),
    );
  }
}

/// Koordinat sistemi seçimi. "auto" (kendiliğinden) ya da
/// [CrsChoice.encode] döner; vazgeçilirse null.
Future<String?> showCrsPicker(BuildContext context, {String? current, CrsFit? detected}) {
  final cur = CrsChoice.decode(current);
  var auto = cur == null;
  var sys = cur?.system ?? detected?.choice.system ?? CrsSystem.itrf96Tm3;
  var zone = cur?.zone ?? detected?.choice.zone ?? 33;
  return showModalBottomSheet<String>(
    context: context,
    backgroundColor: AppColors.surface,
    showDragHandle: true,
    isScrollControlled: true,
    shape: _sheetShape,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) {
        final zones = sys.isUtm ? utmZones : (sys == CrsSystem.geographic ? const <int>[] : Crs.zones);
        if (zones.isNotEmpty && !zones.contains(zone)) {
          zone = sys.isUtm ? utmZoneFor(zone.toDouble()) : utmCentralMeridian(zone).clamp(27, 45);
          if (!zones.contains(zone)) zone = zones[zones.length ~/ 2];
        }
        final choice = CrsChoice(sys, zone);
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('Koordinat sistemi', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                if (detected != null)
                  Text(
                    'Şu an: ${crsSummary(detected)}',
                    style: const TextStyle(color: AppColors.textDim, fontSize: 13),
                  ),
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: auto,
                  onChanged: (v) => setState(() => auto = v),
                  title: const Text('Kendiliğinden bul'),
                  subtitle: const Text(
                    'Çizimdeki bilgi (DOM, ED50, UTM yazıları, NetCAD projeksiyonu), Y/X sırası, mm/cm birimi '
                    've konumunuza göre seçilir.',
                    style: TextStyle(fontSize: 12.5),
                  ),
                ),
                if (!auto) ...[
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final v in CrsSystem.values)
                        ChoiceChip(
                          label: Text(v.label),
                          selected: v == sys,
                          onSelected: (_) => setState(() => sys = v),
                        ),
                    ],
                  ),
                  if (zones.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    Text(
                      sys.isUtm ? 'UTM dilimi (35: 27°, 36: 33°, 37: 39°, 38: 45°)' : 'Dilim orta meridyeni (DOM)',
                      style: const TextStyle(color: AppColors.textDim, fontSize: 13),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final z in zones)
                          ChoiceChip(
                            label: Text('$z'),
                            selected: z == zone,
                            onSelected: (_) => setState(() => zone = z),
                          ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 10),
                  const Text(
                    'Y/X ters yazılmış, mm/cm biriminde ya da Y önünde dilim olan çizimler yine kendiliğinden düzeltilir. '
                    'ED50 → WGS84 dönüşümü: EPSG 1784 (Türkiye, ±2 m).',
                    style: TextStyle(color: AppColors.textDim, fontSize: 12),
                  ),
                ],
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: () => Navigator.pop(ctx, auto ? 'auto' : choice.encode()),
                  icon: const Icon(Icons.check),
                  label: Text(auto ? 'Kendiliğinden bul' : '${choice.short} ile aç'),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

/// Haritadaki "Çizimler" düğmesi: etkin işin çizimleri.
Future<void> showDrawingsSheet(BuildContext context) => showModalBottomSheet<void>(
  context: context,
  backgroundColor: AppColors.surface,
  showDragHandle: true,
  isScrollControlled: true,
  useSafeArea: true,
  shape: _sheetShape,
  builder: (_) => const _DrawingsSheet(),
);

class _DrawingsSheet extends StatelessWidget {
  const _DrawingsSheet();
  @override
  Widget build(BuildContext context) {
    final pid = AppNav.mapProject.value;
    final c = DrawingController.instance;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Proje çizimleri', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text(
              pid == null
                  ? 'Haritada iş seçili değil. Çizim eklerken işi seçer ya da dosya adıyla yeni iş açarsınız.'
                  : 'DWG, DXF, NCZ ve NCN dosyaları ITRF96 koordinatıyla haritaya oturur.',
              style: const TextStyle(color: AppColors.textDim, fontSize: 13),
            ),
            const SizedBox(height: 8),
            if (pid != null)
              Flexible(
                child: ValueListenableBuilder<List<Drawing>>(
                  valueListenable: c.drawings,
                  builder: (context, list, _) => list.isEmpty
                      ? const Padding(
                          padding: EdgeInsets.symmetric(vertical: 16),
                          child: Text('Bu işte henüz çizim yok.', textAlign: TextAlign.center),
                        )
                      : ListView(
                          shrinkWrap: true,
                          children: [for (final d in list) DrawingTile(drawing: d, closeOnAction: true)],
                        ),
                ),
              ),
            const SizedBox(height: 8),
            FilledButton.icon(
              onPressed: () {
                final nav = Navigator.of(context);
                final root = nav.context;
                nav.pop();
                importDrawingFlow(root, projectId: pid);
              },
              icon: const Icon(Icons.upload_file_rounded),
              label: const Text('DWG / DXF ekle'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Çizim satırı (harita sayfası ve iş detayında).
class DrawingTile extends StatelessWidget {
  const DrawingTile({super.key, required this.drawing, this.closeOnAction = false});
  final Drawing drawing;
  final bool closeOnAction;

  @override
  Widget build(BuildContext context) {
    final d = drawing;
    return Card(
      color: AppColors.surfaceHigh,
      margin: const EdgeInsets.symmetric(vertical: 4),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: AppColors.border),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 6, 4, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.architecture_rounded, color: d.visible ? AppColors.cyan : AppColors.textDim),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        d.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      Text(
                        '${d.format.toUpperCase()} · ${DrawingRepository.instance.cached(d)?.crs.choice.short ?? 'DOM ${d.zone}'} · ${fmtDate(d.createdAt)}'
                        '${d.hiddenLayers.isEmpty ? '' : ' · ${d.hiddenLayers.length} katman gizli'}',
                        style: const TextStyle(color: AppColors.textDim, fontSize: 12),
                      ),
                    ],
                  ),
                ),
                Switch(
                  value: d.visible,
                  onChanged: (v) {
                    d.visible = v;
                    DrawingRepository.instance.update(d);
                  },
                ),
              ],
            ),
            Wrap(
              spacing: 2,
              children: [
                TextButton.icon(
                  onPressed: () {
                    if (closeOnAction) Navigator.pop(context);
                    if (!d.visible) {
                      d.visible = true;
                      DrawingRepository.instance.update(d);
                    }
                    AppNav.showProjectOnMap(d.projectId);
                    DrawingController.instance.fitTo(d);
                  },
                  icon: const Icon(Icons.center_focus_strong_rounded, size: 18),
                  label: const Text('Çizime git'),
                ),
                TextButton.icon(
                  onPressed: () => _try3d(context, d),
                  icon: const Icon(Icons.view_in_ar_rounded, size: 18),
                  label: const Text('3B'),
                ),
                TextButton.icon(
                  onPressed: () => showLayersSheet(context, d),
                  icon: const Icon(Icons.layers_outlined, size: 18),
                  label: const Text('Katmanlar'),
                ),
                PopupMenuButton<String>(
                  icon: const Icon(Icons.more_horiz_rounded, color: AppColors.textDim),
                  onSelected: (v) async {
                    switch (v) {
                      case 'crs':
                        final v = await showCrsPicker(
                          context,
                          current: d.crs,
                          detected: DrawingRepository.instance.cached(d)?.crs,
                        );
                        if (v == null) return;
                        final crs = v == 'auto' ? null : v;
                        final c = CrsChoice.decode(crs);
                        d.crs = crs;
                        if (c != null && c.system.isTm3) d.zone = c.zone;
                        await DrawingRepository.instance.update(d);
                        await DrawingController.instance.sync();
                        await DrawingController.instance.fitTo(d);
                      case 'rename':
                        if (!context.mounted) return;
                        final name = await _rename(context, d.name);
                        if (name != null && name.isNotEmpty) {
                          d.name = name;
                          await DrawingRepository.instance.update(d);
                        }
                      case 'delete':
                        if (!context.mounted) return;
                        final ok = await showDialog<bool>(
                          context: context,
                          builder: (ctx) => AlertDialog(
                            title: const Text('Çizim silinsin mi?'),
                            content: Text('${d.name} işten ve telefondan silinir. Alınan noktalar silinmez.'),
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
                        if (ok == true) await DrawingRepository.instance.delete(d);
                    }
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'crs', child: Text('Koordinat sistemi')),
                    PopupMenuItem(value: 'rename', child: Text('Adını değiştir')),
                    PopupMenuItem(value: 'delete', child: Text('Sil')),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

Future<String?> _rename(BuildContext context, String current) {
  final c = TextEditingController(text: current);
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Çizim adı'),
      content: TextField(controller: c, autofocus: true),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Vazgeç')),
        FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('Kaydet')),
      ],
    ),
  );
}

/// Katman listesi: aç/kapat (seçim kaydedilir).
Future<void> showLayersSheet(BuildContext context, Drawing d) async {
  final geo = DrawingRepository.instance.cached(d) ?? await DrawingRepository.instance.load(d);
  if (!context.mounted) return;
  await showModalBottomSheet<void>(
    context: context,
    backgroundColor: AppColors.surface,
    showDragHandle: true,
    isScrollControlled: true,
    useSafeArea: true,
    shape: _sheetShape,
    builder: (_) => _LayersSheet(drawing: d, geo: geo),
  );
}

class _LayersSheet extends StatefulWidget {
  const _LayersSheet({required this.drawing, required this.geo});
  final Drawing drawing;
  final GeoDrawing geo;
  @override
  State<_LayersSheet> createState() => _LayersSheetState();
}

class _LayersSheetState extends State<_LayersSheet> {
  late final Set<String> _hidden = {...widget.drawing.hiddenLayers};
  String _q = '';

  void _save() {
    widget.drawing.hiddenLayers = {..._hidden};
    DrawingRepository.instance.update(widget.drawing);
  }

  @override
  Widget build(BuildContext context) {
    final layers = widget.geo.layers
        .where((l) => l.count > 0 && l.name.toLowerCase().contains(_q.toLowerCase()))
        .toList();
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.75,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 12, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Katmanlar (${widget.geo.layers.length})',
                      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                    ),
                  ),
                  TextButton(
                    onPressed: () {
                      setState(() => _hidden.clear());
                      _save();
                    },
                    child: const Text('Tümü açık'),
                  ),
                  TextButton(
                    onPressed: () {
                      setState(() => _hidden.addAll(widget.geo.layers.map((l) => l.name)));
                      _save();
                    },
                    child: const Text('Tümü kapalı'),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
              child: TextField(
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  hintText: 'Katman ara',
                  isDense: true,
                ),
                onChanged: (v) => setState(() => _q = v),
              ),
            ),
            Expanded(
              child: ListView.builder(
                itemCount: layers.length,
                itemBuilder: (_, i) {
                  final l = layers[i];
                  final on = !_hidden.contains(l.name);
                  return SwitchListTile(
                    dense: true,
                    value: on,
                    secondary: Container(
                      width: 18,
                      height: 18,
                      decoration: BoxDecoration(
                        color: Color(l.color),
                        borderRadius: BorderRadius.circular(5),
                        border: Border.all(color: Colors.white24),
                      ),
                    ),
                    title: Text(l.name),
                    subtitle: Text('${l.count} öğe${l.offInCad ? ' · CAD\'de kapalı' : ''}'),
                    onChanged: (v) {
                      HapticFeedback.selectionClick();
                      setState(() => v ? _hidden.remove(l.name) : _hidden.add(l.name));
                      _save();
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Çizimde dokunulan öğenin bilgisi: katman, uzunluk, alan, yakın yazılar.
Future<void> showShapeInfoSheet(BuildContext context, Drawing d, GeoDrawing geo, int index, {required LatLng at}) {
  final s = geo.shapes[index];
  final layer = geo.layers[s.layer];
  final len = s.lengthM;
  final area = s.closed ? s.areaM2 : 0.0;

  // Şekle yakın yazılar (parsel no, direk tipi…): şeklin kutusu içindekiler.
  final near = <String>[];
  for (final t in geo.texts) {
    if (t.x >= s.minX && t.x <= s.maxX && t.y >= s.minY && t.y <= s.maxY) {
      if (s.closed && !_inside(t.x, t.y, s.world)) continue;
      near.add(t.text.replaceAll('\n', ' '));
      if (near.length >= 8) break;
    }
  }
  final first = fromWorld(s.world[0], s.world[1]);

  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: AppColors.surface,
    showDragHandle: true,
    barrierColor: Colors.transparent,
    shape: _sheetShape,
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 14,
                  height: 14,
                  decoration: BoxDecoration(color: Color(s.color), borderRadius: BorderRadius.circular(4)),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(layer.name, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                ),
                Text(_typeName(s.type), style: const TextStyle(color: AppColors.textDim)),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 18,
              runSpacing: 8,
              children: [
                if (area > 0) _kv('Alan', '${fmt(area, area < 100 ? 2 : 1)} m²'),
                _kv(s.closed ? 'Çevre' : 'Uzunluk', '${fmt(len, len < 100 ? 2 : 1)} m'),
                _kv('Köşe', '${s.tm.length ~/ 2}'),
                _kv('Y (ilk köşe)', fmt(s.tm[0], 2)),
                _kv('X (ilk köşe)', fmt(s.tm[1], 2)),
              ],
            ),
            if (near.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                near.join(' · '),
                style: const TextStyle(color: AppColors.lime, fontWeight: FontWeight.w600),
              ),
            ],
            const SizedBox(height: 8),
            Text(
              '${d.name} · ${first.latitude.toStringAsFixed(6)}°, ${first.longitude.toStringAsFixed(6)}°',
              style: const TextStyle(color: AppColors.textDim, fontSize: 12),
            ),
            const SizedBox(height: 12),
            RouteButtons(point: at, label: near.isEmpty ? layer.name : '${layer.name} · ${near.first}'),
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () {
                  Navigator.pop(ctx);
                  d.hiddenLayers = {...d.hiddenLayers, layer.name};
                  DrawingRepository.instance.update(d);
                },
                icon: const Icon(Icons.visibility_off_outlined, size: 18),
                label: Text('"${layer.name}" katmanını gizle'),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

bool _inside(double x, double y, List<double> w) {
  var c = false;
  final n = w.length ~/ 2;
  for (var i = 0, j = n - 1; i < n; j = i++) {
    final xi = w[2 * i], yi = w[2 * i + 1], xj = w[2 * j], yj = w[2 * j + 1];
    if ((yi > y) != (yj > y) && x < (xj - xi) * (y - yi) / (yj - yi) + xi) c = !c;
  }
  return c;
}

String _typeName(String t) => switch (t) {
  'LINE' => 'Çizgi',
  'LWPOLYLINE' || 'POLYLINE' => 'Polyline',
  'CIRCLE' => 'Daire',
  'ARC' => 'Yay',
  'ELLIPSE' => 'Elips',
  'SPLINE' => 'Spline',
  _ => t,
};

Widget _kv(String k, String v) => Column(
  crossAxisAlignment: CrossAxisAlignment.start,
  children: [
    Text(k, style: const TextStyle(fontSize: 11, color: AppColors.textDim)),
    Text(
      v,
      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, fontFeatures: [FontFeature.tabularFigures()]),
    ),
  ],
);
