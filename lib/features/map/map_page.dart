import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart' hide Crs;
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart' hide Path;
import 'package:material_ui/material_ui.dart';

import '../../core/geo/crs.dart';
import '../../core/native_bridge.dart';
import '../../core/ui/app_nav.dart';
import '../../core/ui/format.dart';
import '../../core/ui/theme.dart';
import '../cad/cad_overlay.dart';
import '../cad/drawing_sheets.dart';
import '../export/export_sheet.dart';
import '../export/map_export.dart';
import '../projects/models.dart';
import '../projects/project_repository.dart';
import '../route/route_service.dart';
import '../route/route_ui.dart';
import '../tkgm/tkgm_overlay.dart';
import '../tkgm/tkgm_parcels.dart';
import '../tkgm/tkgm_session.dart';
import 'location_service.dart';
import 'map_layers.dart';
import 'point_models.dart';
import 'point_repository.dart';
import 'point_sheets.dart';
import 'points_page.dart';
import 'stakeout_page.dart';

/// Harita sekmesi: online altlık (sokak/uydu), canlı GPS, ITRF96 3° TM
/// koordinat göstergesi, nokta alma ve noktaları listeleme/dışa aktarma.
class MapPage extends StatefulWidget {
  const MapPage({super.key});
  @override
  State<MapPage> createState() => _MapPageState();
}

class _MapPageState extends State<MapPage> with TickerProviderStateMixin, WidgetsBindingObserver {
  final _map = MapController();
  final _loc = LocationService.instance;
  final _points = PointRepository.instance;

  BaseMap _base = BaseMap.hibrit;
  bool _follow = true;
  bool _mapReady = false;
  bool _hudExpanded = true;
  bool _firstFix = true;
  List<Project> _projects = [];
  AnimationController? _moveAnim;

  // Türkiye ortası; ilk GPS konumu gelince oraya uçar.
  static const _start = LatLng(37.87, 32.49);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    AppNav.tab.addListener(_onTab);
    _loc.position.addListener(_onPosition);
    ProjectRepository.instance.revision.addListener(_loadProjects);
    _drawings.fitRequest.addListener(_onFitRequest);
    _drawings.error.addListener(_onDrawingError);
    NativeBridge.incomingFile.addListener(_onIncomingFile);
    NativeBridge.init();
    _drawings.start();
    _tkgm.error.addListener(_onTkgmError);
    _route.target.addListener(_onRoute);
    TkgmOverlay.bind();
    _tkgm.init().then((_) {
      // Kayıtlı TKGM oturumunu arka planda aç (sayfa yüklenince durumu okunur).
      if (_tkgm.enabled.value) TkgmSession.instance.controller;
      _onPosition();
    });
    _loadProjects();
    _onTab();
  }

  final _drawings = DrawingController.instance;
  final _tkgm = TkgmController.instance;
  final _route = RouteController.instance;
  RoutePath? _shownPath;

  /// Yeni rota gelince tamamını ekrana sığdırır.
  void _onRoute() {
    final path = _route.target.value?.path;
    if (identical(path, _shownPath)) return;
    _shownPath = path;
    if (path == null || path.points.isEmpty || !_mapReady) return;
    _fitBounds(LatLngBounds.fromPoints([...path.points, _route.target.value!.point]), bottom: 290);
  }

  void _onTkgmError() {
    final e = _tkgm.error.value;
    if (e == null) return;
    _tkgm.error.value = null;
    if (!mounted || !_visible) return;
    if (TkgmSession.instance.needsLogin.value) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('TKGM parselleri için e-Devlet ile giriş gerekiyor.'),
          behavior: SnackBarBehavior.floating,
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 150),
          duration: const Duration(seconds: 8),
          action: SnackBarAction(label: 'Giriş yap', onPressed: _tkgmLogin),
        ),
      );
      return;
    }
    _snack(e);
  }

  /// TKGM giriş penceresi; giriş olunca çevre hemen taranır.
  Future<void> _tkgmLogin() async {
    final ok = await showTkgmLogin(context);
    if (!ok || !mounted) return;
    final at = _here;
    if (at != null) _tkgm.update(at, force: true);
  }

  Future<void> _toggleTkgm(bool v) async {
    if (v && !await TkgmSession.instance.refreshState()) {
      if (!mounted) return;
      final ok = await showTkgmLogin(context);
      if (!ok) return;
    }
    _tkgm.setEnabled(v, at: _here);
  }

  void _snack(String text) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(text),
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 150),
      ),
    );
  }

  /// WhatsApp / Dosyalar'dan "Birlikte aç" ile gelen DWG/DXF/NCZ/NCN.
  void _onIncomingFile() {
    final f = NativeBridge.incomingFile.value;
    if (f == null) return;
    NativeBridge.incomingFile.value = null;
    AppNav.tab.value = AppNav.mapTab;
    // İşe bağlamaya zorlamadan aç; istenirse üstteki çubuktan kaydedilir.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) openDrawingQuick(context, f);
    });
  }

  void _onDrawingError() {
    final e = _drawings.error.value;
    if (e == null || !mounted) return;
    _drawings.error.value = null;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(e),
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 150),
      ),
    );
  }

  ({LatLngBounds bounds, bool auto})? _pendingFit;

  void _onFitRequest() {
    final r = _drawings.fitRequest.value;
    if (r == null) return;
    _drawings.fitRequest.value = null;
    if (!_mapReady) {
      _pendingFit = r;
      return;
    }
    // Çizim ilk açıldığında: kullanıcı zaten çizim alanındaysa konumda kal.
    final p = _loc.position.value;
    if (r.auto && p != null && r.bounds.contains(LatLng(p.latitude, p.longitude))) return;
    _fitBounds(r.bounds);
  }

  void _fitBounds(LatLngBounds b, {double bottom = 200}) {
    setState(() => _follow = false);
    final fit = CameraFit.bounds(
      bounds: b,
      padding: EdgeInsets.fromLTRB(40, 200, 70, bottom),
      maxZoom: 19,
    ).fit(_map.camera);
    _animateTo(fit.center, zoom: fit.zoom);
  }

  void _onMapTap(LatLng ll) {
    final scale = _map.camera.crs.scale(_map.camera.zoom);
    for (final o in MapOverlays.items.value.reversed) {
      if (o.handleTap(context, ll, scale)) return;
    }
    // Boş yere dokunuldu: hedef iğnesi ve yol tarifi kartı.
    _route.select(ll, _tmShort(Crs.toTm(ll.latitude, ll.longitude)));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    AppNav.tab.removeListener(_onTab);
    _loc.position.removeListener(_onPosition);
    ProjectRepository.instance.revision.removeListener(_loadProjects);
    _drawings.fitRequest.removeListener(_onFitRequest);
    _drawings.error.removeListener(_onDrawingError);
    _tkgm.error.removeListener(_onTkgmError);
    _route.target.removeListener(_onRoute);
    NativeBridge.incomingFile.removeListener(_onIncomingFile);
    _moveAnim?.dispose();
    _loc.stop();
    super.dispose();
  }

  bool get _visible => AppNav.tab.value == AppNav.mapTab;

  // GPS yalnızca harita sekmesi açıkken çalışır.
  void _onTab() => _visible ? _loc.start() : _loc.stop();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (_visible) _loc.start();
    } else if (state == AppLifecycleState.paused) {
      _loc.stop();
    }
  }

  Future<void> _loadProjects() async {
    final list = await ProjectRepository.instance.list();
    if (!mounted) return;
    setState(() => _projects = list);
    final cur = AppNav.mapProject.value;
    if (cur != null && !list.any((p) => p.id == cur)) AppNav.mapProject.value = null;
  }

  void _onPosition() {
    final p = _loc.position.value;
    if (p == null || !_mapReady) return;
    final ll = LatLng(p.latitude, p.longitude);
    if (_visible) _tkgm.update(ll);
    if (_firstFix) {
      _firstFix = false;
      _animateTo(ll, zoom: math.max(_map.camera.zoom, 17));
    } else if (_follow && (_moveAnim == null || !_moveAnim!.isAnimating)) {
      _map.move(ll, _map.camera.zoom);
    }
  }

  /// Yumuşak kamera geçişi.
  void _animateTo(LatLng to, {double? zoom, double? rotation}) {
    if (!_mapReady) return;
    final cam = _map.camera;
    final latT = Tween(begin: cam.center.latitude, end: to.latitude);
    final lonT = Tween(begin: cam.center.longitude, end: to.longitude);
    final zT = Tween(begin: cam.zoom, end: zoom ?? cam.zoom);
    final rT = Tween(begin: cam.rotation, end: rotation ?? cam.rotation);
    _moveAnim?.dispose();
    final c = _moveAnim = AnimationController(vsync: this, duration: const Duration(milliseconds: 550));
    final a = CurvedAnimation(parent: c, curve: Curves.easeInOutCubic);
    c.addListener(() {
      _map.moveAndRotate(LatLng(latT.evaluate(a), lonT.evaluate(a)), zT.evaluate(a), rT.evaluate(a));
    });
    c.forward();
  }

  void _locate() {
    HapticFeedback.lightImpact();
    final p = _loc.position.value;
    if (p == null) {
      if (_loc.status.value != GpsStatus.ok && _loc.status.value != GpsStatus.searching) _loc.start();
      return;
    }
    setState(() => _follow = true);
    _animateTo(LatLng(p.latitude, p.longitude), zoom: math.max(_map.camera.zoom, 18));
  }

  Project? get _activeProject {
    final id = AppNav.mapProject.value;
    for (final p in _projects) {
      if (p.id == id) return p;
    }
    return null;
  }

  Future<void> _pickProject() async {
    final chosen = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: AppColors.surface,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text('Haritada hangi iş?', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            ),
            ListTile(
              leading: const Icon(Icons.public_rounded, color: AppColors.textDim),
              title: const Text('Tüm noktalar (iş seçilmedi)'),
              selected: AppNav.mapProject.value == null,
              onTap: () => Navigator.pop(ctx, -1),
            ),
            for (final p in _projects)
              ListTile(
                leading: const Icon(Icons.folder_outlined, color: AppColors.cyan),
                title: Text(p.name),
                subtitle: Text('${_points.forProject(p.id).length} nokta${p.code.isEmpty ? '' : ' · ${p.code}'}'),
                selected: AppNav.mapProject.value == p.id,
                onTap: () => Navigator.pop(ctx, p.id),
              ),
            if (_projects.isEmpty)
              const Padding(
                padding: EdgeInsets.all(20),
                child: Text(
                  'Henüz iş yok. Projeler sekmesinden iş oluşturunca noktaları işe bağlayabilirsiniz.',
                  style: TextStyle(color: AppColors.textDim),
                ),
              ),
          ],
        ),
      ),
    );
    if (chosen == null) return;
    AppNav.mapProject.value = chosen == -1 ? null : chosen;
    final pts = _points.forProject(AppNav.mapProject.value);
    if (AppNav.mapProject.value != null && pts.isNotEmpty) _fitPoints(pts);
  }

  void _fitPoints(List<GeoPoint> pts) {
    if (!_mapReady || pts.isEmpty) return;
    setState(() => _follow = false);
    if (pts.length == 1) {
      _animateTo(LatLng(pts.first.lat, pts.first.lon), zoom: 18);
      return;
    }
    final fit = CameraFit.coordinates(
      coordinates: [for (final p in pts) LatLng(p.lat, p.lon)],
      padding: const EdgeInsets.fromLTRB(60, 220, 60, 120),
      maxZoom: 19,
    ).fit(_map.camera);
    _animateTo(fit.center, zoom: fit.zoom);
  }

  /// Haritadaki tüm veriler → koordinatlı DWG/DXF.
  void _export() {
    if (!_mapReady) return;
    HapticFeedback.lightImpact();
    final project = _activeProject;
    showMapExportSheet(
      context,
      drawings: [
        for (final o in MapOverlays.items.value.whereType<DrawingOverlay>())
          ExportDrawing(o.drawing.name, o.geo, o.hidden),
      ],
      parcels: _tkgm.enabled.value ? _tkgm.parcels.value.values.toList() : const [],
      points: _points.forProject(AppNav.mapProject.value),
      screen: _map.camera.visibleBounds,
      baseName: project == null ? 'harita' : project.name,
    );
  }

  /// GPS konumu; yoksa haritanın ortası.
  LatLng? get _here {
    final p = _loc.position.value;
    if (p != null) return LatLng(p.latitude, p.longitude);
    return _mapReady ? _map.camera.center : null;
  }

  Future<void> _pickBase() async {
    final b = await showModalBottomSheet<BaseMap>(
      context: context,
      backgroundColor: AppColors.surface,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('Altlık harita', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              const SizedBox(height: 12),
              GridView.count(
                crossAxisCount: 2,
                shrinkWrap: true,
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                childAspectRatio: 2.6,
                children: [
                  for (final m in BaseMap.values)
                    _BaseTile(map: m, selected: m == _base, onTap: () => Navigator.pop(ctx, m)),
                ],
              ),
              const SizedBox(height: 18),
              const Text('Katmanlar', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              ValueListenableBuilder<bool>(
                valueListenable: _tkgm.enabled,
                builder: (_, on, _) => SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  secondary: const Icon(Icons.grid_on_rounded, color: Color(0xFFFFD54F)),
                  title: const Text('TKGM parselleri'),
                  subtitle: const Text(
                    'Çevremdeki (~120 m) kadastro parsellerini gösterir. e-Devlet girişi ve internet ister; '
                    'bir kez gelen parseller telefonda saklanır.',
                    style: TextStyle(fontSize: 12, color: AppColors.textDim),
                  ),
                  value: on,
                  onChanged: _toggleTkgm,
                ),
              ),
              ValueListenableBuilder<bool>(
                valueListenable: TkgmSession.instance.loggedIn,
                builder: (_, inn, _) => ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    inn ? Icons.verified_user_rounded : Icons.login_rounded,
                    color: inn ? AppColors.lime : AppColors.textDim,
                  ),
                  title: Text(inn ? 'TKGM oturumu açık' : 'TKGM girişi (e-Devlet)'),
                  subtitle: Text(
                    inn ? 'Parseller bu oturumla alınır.' : 'Parsel Sorgu artık e-Devlet girişi istiyor.',
                    style: const TextStyle(fontSize: 12, color: AppColors.textDim),
                  ),
                  trailing: inn
                      ? TextButton(onPressed: () => TkgmSession.instance.logout(), child: const Text('Çıkış'))
                      : const Icon(Icons.chevron_right_rounded),
                  onTap: inn
                      ? null
                      : () {
                          Navigator.pop(ctx);
                          _tkgmLogin();
                        },
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (b != null) setState(() => _base = b);
  }

  Future<void> _takePoint({LatLng? at}) async {
    HapticFeedback.mediumImpact();
    final saved = await showAddPointSheet(context, at: at, projects: _projects);
    if (saved != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('${saved.name} kaydedildi · ${_tmShort(saved.tm)}'),
          behavior: SnackBarBehavior.floating,
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 80),
        ),
      );
    }
  }

  Future<void> _openList() async {
    final target = await Navigator.of(context).push<GeoPoint>(
      MaterialPageRoute(
        builder: (_) => PointsPage(projectId: AppNav.mapProject.value, projects: _projects),
      ),
    );
    if (target != null) {
      setState(() => _follow = false);
      _animateTo(LatLng(target.lat, target.lon), zoom: math.max(_map.camera.zoom, 19));
    }
  }

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.paddingOf(context);
    return Scaffold(
      body: Stack(
        children: [
          Positioned.fill(
            child: FlutterMap(
              mapController: _map,
              options: MapOptions(
                initialCenter: _start,
                initialZoom: 6,
                minZoom: 3,
                maxZoom: 22,
                backgroundColor: AppColors.bg,
                keepAlive: true,
                onMapReady: () {
                  _mapReady = true;
                  final f = _pendingFit;
                  if (f != null) {
                    _pendingFit = null;
                    _drawings.fitRequest.value = f;
                  } else {
                    _onPosition();
                  }
                },
                onTap: (_, ll) => _onMapTap(ll),
                onPositionChanged: (cam, gesture) {
                  if (gesture && _follow) setState(() => _follow = false);
                },
                onLongPress: (_, ll) => _takePoint(at: ll),
                interactionOptions: const InteractionOptions(flags: InteractiveFlag.all, rotationThreshold: 25),
              ),
              children: [
                ...baseLayers(_base),
                ValueListenableBuilder(
                  valueListenable: MapOverlays.items,
                  builder: (context, items, _) => Stack(children: [for (final o in items) ...o.buildLayers(context)]),
                ),
                RouteLayer(controller: _route),
                const _AccuracyLayer(),
                ListenableBuilder(
                  listenable: Listenable.merge([_points.points, AppNav.mapProject]),
                  builder: (context, _) => _PointsLayer(
                    points: _points.forProject(AppNav.mapProject.value),
                    onTap: (p) => showPointDetailSheet(context, p, projects: _projects),
                  ),
                ),
                const _UserLayer(),
              ],
            ),
          ),
          // Üst gösterge: iş, GPS durumu, koordinatlar.
          Positioned(
            left: 12,
            right: 12,
            top: pad.top + 8,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ListenableBuilder(
                  listenable: AppNav.mapProject,
                  builder: (_, _) => _Hud(
                    project: _activeProject,
                    expanded: _hudExpanded,
                    onToggle: () => setState(() => _hudExpanded = !_hudExpanded),
                    onProject: _pickProject,
                  ),
                ),
                const QuickDrawingBar(),
              ],
            ),
          ),
          // Sağ düğmeler.
          Positioned(
            right: 12,
            bottom: 92 + pad.bottom,
            child: Column(
              children: [
                ValueListenableBuilder<String?>(
                  valueListenable: _tkgm.status,
                  builder: (_, busy, _) => _RoundBtn(
                    tooltip: busy ?? 'Altlık harita ve katmanlar',
                    onTap: _pickBase,
                    child: busy != null
                        ? const SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(strokeWidth: 2.5, color: Color(0xFFFFD54F)),
                          )
                        : const Icon(Icons.layers_rounded, color: AppColors.text),
                  ),
                ),
                const SizedBox(height: 10),
                ValueListenableBuilder<String?>(
                  valueListenable: _drawings.busy,
                  builder: (_, busy, _) => _RoundBtn(
                    tooltip: 'Proje çizimleri (DWG/DXF/NCZ/NCN)',
                    onTap: () => showDrawingsSheet(context),
                    child: busy != null
                        ? const SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(strokeWidth: 2.5, color: AppColors.cyan),
                          )
                        : const Icon(Icons.architecture_rounded, color: AppColors.text),
                  ),
                ),
                const SizedBox(height: 10),
                _RoundBtn(icon: Icons.save_alt_rounded, tooltip: 'Haritayı DWG/DXF kaydet', onTap: _export),
                const SizedBox(height: 10),
                _RoundBtn(icon: Icons.format_list_bulleted_rounded, tooltip: 'Noktalar', onTap: _openList),
                const SizedBox(height: 10),
                _RoundBtn(
                  icon: Icons.near_me_rounded,
                  tooltip: 'Aplikasyon',
                  onTap: () => showStakeoutPicker(context, projectId: AppNav.mapProject.value),
                ),
                const SizedBox(height: 10),
                StreamBuilder<MapEvent>(
                  stream: _map.mapEventStream,
                  builder: (_, _) {
                    final rot = _mapReady ? _map.camera.rotation : 0.0;
                    if (rot.abs() < 0.5) return const SizedBox.shrink();
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: _RoundBtn(
                        tooltip: 'Kuzeyi yukarı al',
                        onTap: () => _animateTo(_map.camera.center, rotation: 0),
                        child: Transform.rotate(
                          angle: rot * math.pi / 180,
                          child: const Icon(Icons.navigation_rounded, color: AppColors.red),
                        ),
                      ),
                    );
                  },
                ),
                _RoundBtn(
                  icon: _follow ? Icons.my_location_rounded : Icons.location_searching_rounded,
                  tooltip: 'Konumuma git',
                  active: _follow,
                  onTap: _locate,
                ),
              ],
            ),
          ),
          // Seçili hedef: yol tarifi (sağdaki düğmeleri kapatmaz).
          Positioned(
            left: 12,
            right: 72,
            bottom: 92 + pad.bottom,
            child: RouteCard(controller: _route),
          ),
          // Nokta al.
          Positioned(
            left: 0,
            right: 0,
            bottom: 14 + pad.bottom,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Center(child: _TakePointButton(onTap: () => _takePoint())),
                const SizedBox(height: 6),
                Text(
                  '${_base.attribution} · Uzun bas: haritadan nokta',
                  style: const TextStyle(fontSize: 9.5, color: Color(0xCCFFFFFF), shadows: [Shadow(blurRadius: 4)]),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

String _tmShort(TmPoint t) => 'Y ${fmt(t.easting, 2)}  X ${fmt(t.northing, 2)}';

// ---------------------------------------------------------------------------
// Katmanlar

class _AccuracyLayer extends StatelessWidget {
  const _AccuracyLayer();
  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Position?>(
      valueListenable: LocationService.instance.position,
      builder: (context, p, _) {
        if (p == null) return const SizedBox.shrink();
        return CircleLayer(
          circles: [
            CircleMarker(
              point: LatLng(p.latitude, p.longitude),
              radius: p.accuracy,
              useRadiusInMeter: true,
              color: AppColors.cyan.withValues(alpha: 0.12),
              borderColor: AppColors.cyan.withValues(alpha: 0.5),
              borderStrokeWidth: 1,
            ),
          ],
        );
      },
    );
  }
}

class _UserLayer extends StatelessWidget {
  const _UserLayer();
  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Position?>(
      valueListenable: LocationService.instance.position,
      builder: (context, p, _) {
        if (p == null) return const SizedBox.shrink();
        final moving = p.speed > 0.7 && p.heading >= 0;
        return MarkerLayer(
          markers: [
            Marker(
              point: LatLng(p.latitude, p.longitude),
              width: 64,
              height: 64,
              child: _UserDot(heading: moving ? p.heading : null),
            ),
          ],
        );
      },
    );
  }
}

class _UserDot extends StatefulWidget {
  const _UserDot({this.heading});
  final double? heading;
  @override
  State<_UserDot> createState() => _UserDotState();
}

class _UserDotState extends State<_UserDot> with SingleTickerProviderStateMixin {
  late final _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 1800))..repeat();

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cam = MapCamera.maybeOf(context);
    final heading = widget.heading;
    return Stack(
      alignment: Alignment.center,
      children: [
        if (heading != null)
          Transform.rotate(
            // Harita döndürülmüşse yön konisini de düzelt.
            angle: (heading + (cam?.rotation ?? 0)) * math.pi / 180,
            child: CustomPaint(size: const Size(64, 64), painter: _ConePainter()),
          ),
        AnimatedBuilder(
          animation: _pulse,
          builder: (_, _) {
            final t = _pulse.value;
            return Container(
              width: 18 + 30 * t,
              height: 18 + 30 * t,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: AppColors.cyan.withValues(alpha: 0.35 * (1 - t)),
              ),
            );
          },
        ),
        Container(
          width: 18,
          height: 18,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: AppColors.cyan,
            border: Border.all(color: Colors.white, width: 3),
            boxShadow: [BoxShadow(color: AppColors.cyan.withValues(alpha: 0.8), blurRadius: 12)],
          ),
        ),
      ],
    );
  }
}

class _ConePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final path = Path()
      ..moveTo(c.dx, c.dy)
      ..lineTo(c.dx - 14, 2)
      ..quadraticBezierTo(c.dx, -4, c.dx + 14, 2)
      ..close();
    canvas.drawPath(
      path,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [AppColors.cyan.withValues(alpha: 0.7), AppColors.cyan.withValues(alpha: 0)],
        ).createShader(Rect.fromLTWH(0, 0, size.width, c.dy)),
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

Color pointColor(PointKind k) => switch (k) {
  PointKind.nokta => AppColors.lime,
  PointKind.direk => AppColors.amber,
  PointKind.trafo => AppColors.red,
  PointKind.pano => AppColors.violet,
  PointKind.menhol => const Color(0xFF4DA3FF),
  PointKind.kofre => const Color(0xFFFF8AD8),
  PointKind.diger => Colors.white,
};

IconData pointIcon(PointKind k) => switch (k) {
  PointKind.nokta => Icons.adjust_rounded,
  PointKind.direk => Icons.electric_bolt_rounded,
  PointKind.trafo => Icons.electrical_services_rounded,
  PointKind.pano => Icons.dns_rounded,
  PointKind.menhol => Icons.radio_button_checked_rounded,
  PointKind.kofre => Icons.inventory_2_outlined,
  PointKind.diger => Icons.place_outlined,
};

class _PointsLayer extends StatelessWidget {
  const _PointsLayer({required this.points, required this.onTap});
  final List<GeoPoint> points;
  final ValueChanged<GeoPoint> onTap;

  @override
  Widget build(BuildContext context) {
    // Uzak zoomda adları gizle (kalabalık ve hız için).
    final zoom = MapCamera.of(context).zoom;
    final showLabels = zoom >= 15.5;
    return MarkerLayer(
      rotate: true,
      markers: [
        for (final p in points)
          Marker(
            key: ValueKey(p.id),
            point: LatLng(p.lat, p.lon),
            width: showLabels ? 120 : 26,
            height: showLabels ? 48 : 26,
            alignment: showLabels ? const Alignment(0, 0.45) : Alignment.center,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => onTap(p),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: const Color(0xE6070C17),
                      border: Border.all(color: pointColor(p.kind), width: 2),
                      boxShadow: [BoxShadow(color: pointColor(p.kind).withValues(alpha: 0.6), blurRadius: 8)],
                    ),
                    child: Icon(pointIcon(p.kind), size: 13, color: pointColor(p.kind)),
                  ),
                  if (showLabels) ...[
                    const SizedBox(height: 2),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                      decoration: BoxDecoration(color: const Color(0xCC070C17), borderRadius: BorderRadius.circular(6)),
                      child: Text(
                        p.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Colors.white),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Arayüz parçaları

class _Glass extends StatelessWidget {
  const _Glass({required this.child, this.radius = 20, this.padding = const EdgeInsets.all(12)});
  final Widget child;
  final double radius;
  final EdgeInsets padding;
  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(radius),
    child: BackdropFilter(
      filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
      child: Container(
        padding: padding,
        decoration: BoxDecoration(
          color: const Color(0xB3070C17),
          borderRadius: BorderRadius.circular(radius),
          border: Border.all(color: AppColors.cyan.withValues(alpha: 0.22)),
        ),
        child: child,
      ),
    ),
  );
}

class _Hud extends StatelessWidget {
  const _Hud({required this.project, required this.expanded, required this.onToggle, required this.onProject});
  final Project? project;
  final bool expanded;
  final VoidCallback onToggle, onProject;

  @override
  Widget build(BuildContext context) {
    final loc = LocationService.instance;
    return _Glass(
      padding: const EdgeInsets.fromLTRB(12, 8, 6, 10),
      child: ListenableBuilder(
        listenable: Listenable.merge([loc.position, loc.status]),
        builder: (context, _) {
          final p = loc.position.value;
          final st = loc.status.value;
          final tm = p == null ? null : Crs.toTm(p.latitude, p.longitude);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: onProject,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(
                          children: [
                            Icon(
                              project == null ? Icons.public_rounded : Icons.folder_rounded,
                              size: 18,
                              color: project == null ? AppColors.textDim : AppColors.cyan,
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                project?.name ?? 'İş seçilmedi',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontWeight: FontWeight.w700),
                              ),
                            ),
                            const Icon(Icons.expand_more_rounded, size: 18, color: AppColors.textDim),
                          ],
                        ),
                      ),
                    ),
                  ),
                  _GpsBadge(status: st, accuracy: p?.accuracy),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: expanded ? 'Küçült' : 'Koordinatları göster',
                    icon: Icon(expanded ? Icons.unfold_less_rounded : Icons.unfold_more_rounded, size: 20),
                    onPressed: onToggle,
                  ),
                ],
              ),
              if (st == GpsStatus.denied || st == GpsStatus.deniedForever || st == GpsStatus.serviceOff)
                Padding(
                  padding: const EdgeInsets.only(top: 6, right: 6),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          st == GpsStatus.serviceOff
                              ? 'Telefonun konum (GPS) özelliği kapalı.'
                              : 'Konum izni verilmedi. Nokta almak için izin gerekli.',
                          style: const TextStyle(color: AppColors.amber, fontSize: 12.5),
                        ),
                      ),
                      TextButton(
                        onPressed: () => st == GpsStatus.denied ? loc.start() : loc.openSettings(),
                        child: Text(st == GpsStatus.denied ? 'İzin ver' : 'Ayarlar'),
                      ),
                    ],
                  ),
                ),
              if (expanded && p != null && tm != null)
                GestureDetector(
                  onLongPress: () {
                    Clipboard.setData(
                      ClipboardData(
                        text:
                            'Y=${tm.easting.toStringAsFixed(3)} X=${tm.northing.toStringAsFixed(3)} DOM=${tm.zone}\n'
                            '${p.latitude.toStringAsFixed(8)}, ${p.longitude.toStringAsFixed(8)}',
                      ),
                    );
                    HapticFeedback.selectionClick();
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Koordinat kopyalandı')));
                  },
                  child: Padding(
                    padding: const EdgeInsets.only(top: 6, right: 6),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            _Coord('Y (sağa)', fmt(tm.easting, 2)),
                            _Coord('X (yukarı)', fmt(tm.northing, 2)),
                            _Coord('Z', p.altitude == 0 ? '—' : fmt(p.altitude, 1), flex: 0),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'ITRF96 · 3° · DOM ${tm.zone}   ${p.latitude.toStringAsFixed(7)}°, ${p.longitude.toStringAsFixed(7)}°',
                          style: const TextStyle(
                            fontSize: 11,
                            color: AppColors.textDim,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                        _NearestLine(from: LatLng(p.latitude, p.longitude)),
                      ],
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _NearestLine extends StatelessWidget {
  const _NearestLine({required this.from});
  final LatLng from;
  @override
  Widget build(BuildContext context) {
    final feats = <MapFeature>[
      for (final p in PointRepository.instance.forProject(AppNav.mapProject.value))
        MapFeature(p.name, LatLng(p.lat, p.lon), kind: p.kind.label),
      for (final o in MapOverlays.items.value) ...o.features,
    ];
    final n = nearestFeature(from, feats);
    if (n == null) return const SizedBox.shrink();
    final (f, d) = n;
    final brg = (const Distance().bearing(from, f.point) + 360) % 360;
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        children: [
          Transform.rotate(
            angle: brg * math.pi / 180,
            child: const Icon(Icons.navigation_rounded, size: 14, color: AppColors.lime),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              'En yakın: ${f.name}${f.kind.isEmpty ? '' : ' (${f.kind})'} · ${d < 1000 ? '${fmt(d, d < 10 ? 1 : 0)} m' : '${fmt(d / 1000, 2)} km'}',
              style: const TextStyle(fontSize: 12, color: AppColors.lime, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}

class _Coord extends StatelessWidget {
  const _Coord(this.label, this.value, {this.flex = 1});
  final String label, value;
  final int flex;
  @override
  Widget build(BuildContext context) {
    final w = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(fontSize: 10.5, color: AppColors.textDim, letterSpacing: 0.4)),
        Text(
          value,
          style: const TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w800,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
    return flex == 0 ? w : Expanded(flex: flex, child: w);
  }
}

class _GpsBadge extends StatelessWidget {
  const _GpsBadge({required this.status, this.accuracy});
  final GpsStatus status;
  final double? accuracy;
  @override
  Widget build(BuildContext context) {
    final (Color c, String t) = switch (status) {
      GpsStatus.ok when accuracy != null => (
        accuracy! <= 3
            ? AppColors.lime
            : accuracy! <= 8
            ? AppColors.amber
            : AppColors.red,
        '±${fmtAcc(accuracy)}',
      ),
      GpsStatus.ok => (AppColors.lime, 'GPS'),
      GpsStatus.searching => (AppColors.amber, 'Aranıyor…'),
      GpsStatus.idle => (AppColors.textDim, 'GPS bekliyor'),
      GpsStatus.serviceOff => (AppColors.red, 'GPS kapalı'),
      GpsStatus.denied || GpsStatus.deniedForever => (AppColors.red, 'İzin yok'),
      GpsStatus.error => (AppColors.red, 'GPS hatası'),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: c.withValues(alpha: 0.5)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.satellite_alt_rounded, size: 13, color: c),
          const SizedBox(width: 4),
          Text(
            t,
            style: TextStyle(
              color: c,
              fontSize: 12,
              fontWeight: FontWeight.w700,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class _RoundBtn extends StatelessWidget {
  const _RoundBtn({this.icon, this.child, required this.tooltip, required this.onTap, this.active = false});
  final IconData? icon;
  final Widget? child;
  final String tooltip;
  final VoidCallback onTap;
  final bool active;
  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: _Glass(
      radius: 16,
      padding: EdgeInsets.zero,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            width: 48,
            height: 48,
            child: Center(child: child ?? Icon(icon, color: active ? AppColors.cyan : AppColors.text)),
          ),
        ),
      ),
    ),
  );
}

class _TakePointButton extends StatelessWidget {
  const _TakePointButton({required this.onTap});
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      gradient: AppColors.accentGradient,
      borderRadius: BorderRadius.circular(28),
      boxShadow: [BoxShadow(color: AppColors.cyan.withValues(alpha: 0.45), blurRadius: 22, spreadRadius: -2)],
    ),
    child: Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: BorderRadius.circular(28),
        onTap: onTap,
        child: const Padding(
          padding: EdgeInsets.symmetric(horizontal: 26, vertical: 15),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.add_location_alt_rounded, color: Color(0xFF00141A)),
              SizedBox(width: 8),
              Text(
                'Nokta al',
                style: TextStyle(
                  color: Color(0xFF00141A),
                  fontWeight: FontWeight.w800,
                  fontSize: 16,
                  letterSpacing: 0.3,
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _BaseTile extends StatelessWidget {
  const _BaseTile({required this.map, required this.selected, required this.onTap});
  final BaseMap map;
  final bool selected;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final icon = switch (map) {
      BaseMap.sokak => Icons.map_rounded,
      BaseMap.uydu => Icons.satellite_alt_rounded,
      BaseMap.hibrit => Icons.layers_rounded,
      BaseMap.topo => Icons.terrain_rounded,
    };
    return Material(
      color: selected ? AppColors.cyan.withValues(alpha: 0.16) : AppColors.surfaceHigh,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: selected ? AppColors.cyan : const Color(0x22FFFFFF)),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              Icon(icon, color: selected ? AppColors.cyan : AppColors.textDim),
              const SizedBox(width: 10),
              Expanded(
                child: Text(map.label, style: TextStyle(fontWeight: selected ? FontWeight.w700 : FontWeight.w500)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
