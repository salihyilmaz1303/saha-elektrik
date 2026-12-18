import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/geo/crs.dart';
import '../../core/ui/format.dart';
import '../../core/ui/theme.dart';
import 'compass.dart';
import 'location_service.dart';
import 'map_page.dart' show pointColor, pointIcon;
import 'point_models.dart';
import 'point_repository.dart';
import 'precision_panel.dart';

/// Aplikasyon hedefi: ITRF96 3° TM koordinatı.
class StakeoutTarget {
  const StakeoutTarget({required this.name, required this.y, required this.x, required this.zone});
  final String name;
  final double y, x;
  final int zone;

  factory StakeoutTarget.of(GeoPoint p) {
    final t = p.tm;
    return StakeoutTarget(name: p.name, y: t.easting, x: t.northing, zone: t.zone);
  }
}

/// Hedefe göre konum farkı (grid, metre). dE: doğu(+), dN: kuzey(+).
class StakeoutDelta {
  const StakeoutDelta(this.dE, this.dN);
  final double dE, dN;
  double get distance => math.sqrt(dE * dE + dN * dN);

  /// Hedefin grid kuzeyine göre yönü (derece, 0..360).
  double get bearing => (math.atan2(dE, dN) * 180 / math.pi + 360) % 360;

  static StakeoutDelta between(StakeoutTarget t, double lat, double lon) {
    final me = Crs.toTm(lat, lon, zone: t.zone);
    return StakeoutDelta(t.y - me.easting, t.x - me.northing);
  }
}

Future<void> openStakeout(BuildContext context, StakeoutTarget t) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => StakeoutPage(target: t)));

/// Aplikasyon hedefi seçimi: kayıtlı nokta ya da elle koordinat.
Future<void> showStakeoutPicker(BuildContext context, {int? projectId}) async {
  final t = await showModalBottomSheet<StakeoutTarget>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: AppColors.surface,
    showDragHandle: true,
    builder: (_) => _TargetPicker(projectId: projectId),
  );
  if (t != null && context.mounted) await openStakeout(context, t);
}

class _TargetPicker extends StatefulWidget {
  const _TargetPicker({this.projectId});
  final int? projectId;
  @override
  State<_TargetPicker> createState() => _TargetPickerState();
}

class _TargetPickerState extends State<_TargetPicker> {
  bool _manual = false;
  final _y = TextEditingController();
  final _x = TextEditingController();
  final _name = TextEditingController(text: 'Hedef');
  late int _zone;
  String _q = '';

  @override
  void initState() {
    super.initState();
    final p = LocationService.instance.position.value;
    _zone = p == null ? 33 : Crs.autoZone(p.longitude);
    _manual = PointRepository.instance.forProject(widget.projectId).isEmpty;
  }

  @override
  void dispose() {
    _y.dispose();
    _x.dispose();
    _name.dispose();
    super.dispose();
  }

  void _submitManual() {
    var y = parseNum(_y.text), x = parseNum(_x.text);
    if (y == null || x == null) return;
    // Y/X yer değiştirmiş girildiyse düzelt (Y ~ 500 000, X ~ 4 000 000).
    if (y > x) (y, x) = (x, y);
    final n = _name.text.trim();
    Navigator.pop(context, StakeoutTarget(name: n.isEmpty ? 'Hedef' : n, y: y, x: x, zone: _zone));
  }

  @override
  Widget build(BuildContext context) {
    final pts = PointRepository.instance
        .forProject(widget.projectId)
        .where((p) => _q.isEmpty || p.name.toLowerCase().contains(_q.toLowerCase()))
        .toList();
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, MediaQuery.viewInsetsOf(context).bottom + 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Aplikasyon', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          const Text(
            'Gidilecek noktayı seçin; uzaklık ve yön canlı gösterilir.',
            style: TextStyle(fontSize: 12, color: AppColors.textDim),
          ),
          const SizedBox(height: 12),
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, label: Text('Kayıtlı nokta'), icon: Icon(Icons.place_outlined)),
              ButtonSegment(value: true, label: Text('Koordinat gir'), icon: Icon(Icons.edit_location_alt_outlined)),
            ],
            selected: {_manual},
            onSelectionChanged: (s) => setState(() => _manual = s.first),
          ),
          const SizedBox(height: 12),
          if (_manual) ...[
            TextField(
              controller: _name,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(labelText: 'Ad', prefixIcon: Icon(Icons.label_outline)),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _y,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'Y (sağa)', hintText: '4xx xxx,xxx'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _x,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'X (yukarı)', hintText: '4 xxx xxx,xxx'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<int>(
              initialValue: _zone,
              decoration: const InputDecoration(labelText: 'DOM (ITRF96 3°)'),
              items: [
                for (final z in const [27, 30, 33, 36, 39, 42, 45]) DropdownMenuItem(value: z, child: Text('$z°')),
              ],
              onChanged: (v) => setState(() => _zone = v ?? _zone),
            ),
            const SizedBox(height: 14),
            FilledButton.icon(
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
              onPressed: _submitManual,
              icon: const Icon(Icons.navigation_rounded),
              label: const Text('Aplikasyona başla'),
            ),
          ] else ...[
            TextField(
              decoration: const InputDecoration(hintText: 'Nokta ara', prefixIcon: Icon(Icons.search)),
              onChanged: (v) => setState(() => _q = v.trim()),
            ),
            const SizedBox(height: 6),
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.5),
              child: pts.isEmpty
                  ? const Padding(
                      padding: EdgeInsets.all(20),
                      child: Text('Kayıtlı nokta yok.', textAlign: TextAlign.center),
                    )
                  : ListView.builder(
                      shrinkWrap: true,
                      itemCount: pts.length,
                      itemBuilder: (_, i) {
                        final p = pts[i];
                        final t = p.tm;
                        return ListTile(
                          leading: Icon(pointIcon(p.kind), color: pointColor(p.kind)),
                          title: Text(p.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                          subtitle: Text('Y ${fmt(t.easting, 2)}  X ${fmt(t.northing, 2)}'),
                          onTap: () => Navigator.pop(context, StakeoutTarget.of(p)),
                        );
                      },
                    ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Canlı aplikasyon ekranı.
class StakeoutPage extends StatefulWidget {
  const StakeoutPage({super.key, required this.target});
  final StakeoutTarget target;
  @override
  State<StakeoutPage> createState() => _StakeoutPageState();
}

class _StakeoutPageState extends State<StakeoutPage> {
  final _loc = LocationService.instance;
  final _compass = Compass.instance;
  PrecisionSession? _session;
  GpsFix? _check;
  bool _wasInside = false;

  @override
  void initState() {
    super.initState();
    _loc.start();
    _compass.start();
    _loc.position.addListener(_onPos);
  }

  @override
  void dispose() {
    _loc.position.removeListener(_onPos);
    _compass.stop();
    _session?.dispose();
    super.dispose();
  }

  void _onPos() {
    final p = _loc.position.value;
    if (p == null || !mounted) return;
    final d = StakeoutDelta.between(widget.target, p.latitude, p.longitude).distance;
    final inside = d <= math.max(p.accuracy, 0.5);
    if (inside && !_wasInside) HapticFeedback.heavyImpact();
    _wasInside = inside;
    setState(() {});
  }

  void _toggleCheck() {
    final s = _session;
    if (s == null) {
      HapticFeedback.selectionClick();
      setState(() {
        _check = null;
        _session = _loc.startPrecision();
      });
    } else {
      final fix = s.stop();
      HapticFeedback.mediumImpact();
      setState(() {
        _session = null;
        _check = fix;
      });
      s.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.target;
    final live = _loc.position.value;
    final sessMean = _session?.stats.value?.mean;
    final GpsFix? fix = sessMean ?? _check ?? (live == null ? null : GpsFix.of(live));
    final d = fix == null ? null : StakeoutDelta.between(t, fix.lat, fix.lon);
    final acc = fix?.accuracy;
    final dist = d?.distance;
    final c = dist == null
        ? AppColors.textDim
        : acc != null && dist <= math.max(acc, 0.5)
        ? AppColors.lime
        : dist <= 2
        ? AppColors.cyan
        : dist <= 10
        ? AppColors.amber
        : AppColors.text;
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(title: Text('Aplikasyon · ${t.name}'), backgroundColor: AppColors.bg),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          children: [
            Text(
              'Hedef  Y ${fmt(t.y, 3)}   X ${fmt(t.x, 3)}   DOM ${t.zone}°',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 12, color: AppColors.textDim),
            ),
            const SizedBox(height: 8),
            Center(
              child: Text(
                fmtDist(dist),
                style: TextStyle(
                  fontSize: 52,
                  fontWeight: FontWeight.w900,
                  color: c,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
            if (d != null)
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  _chip(d.dN >= 0 ? 'Kuzey' : 'Güney', d.dN.abs(), d.dN >= 0 ? Icons.north : Icons.south),
                  const SizedBox(width: 10),
                  _chip(d.dE >= 0 ? 'Doğu' : 'Batı', d.dE.abs(), d.dE >= 0 ? Icons.east : Icons.west),
                ],
              ),
            const SizedBox(height: 10),
            AspectRatio(
              aspectRatio: 1,
              child: ValueListenableBuilder<double?>(
                valueListenable: _compass.heading,
                builder: (_, heading, _) => CustomPaint(
                  painter: StakeoutPainter(delta: d, heading: heading, accuracy: acc, color: c),
                ),
              ),
            ),
            const SizedBox(height: 6),
            ValueListenableBuilder<double?>(
              valueListenable: _compass.heading,
              builder: (_, h, _) => Text(
                [
                  if (acc != null) 'GPS ±${fmtAcc(acc)}',
                  if (h == null) 'Pusula yok: ekran kuzey yukarı' else 'Ekran telefonun baktığı yöne döner',
                  if (_check != null && _session == null) 'Kontrol ölçümü (${_check!.samples} örnek)',
                ].join('  ·  '),
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 11.5, color: AppColors.textDim),
              ),
            ),
            if (dist != null && acc != null && dist <= math.max(acc, 0.5))
              const Padding(
                padding: EdgeInsets.only(top: 6),
                child: Text(
                  'Hedefe GPS hassasiyeti kadar yakınsınız',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: AppColors.lime, fontWeight: FontWeight.w700),
                ),
              ),
            const SizedBox(height: 12),
            if (_session != null)
              PrecisionPanel(session: _session!, onFinish: _toggleCheck)
            else
              FilledButton.tonalIcon(
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                onPressed: live == null ? null : _toggleCheck,
                icon: const Icon(Icons.gps_fixed_rounded),
                label: Text(_check == null ? 'Hassas kontrol ölçümü' : 'Yeniden kontrol ölç'),
              ),
            if (_check != null && _session == null)
              TextButton(onPressed: () => setState(() => _check = null), child: const Text('Canlı konuma dön')),
          ],
        ),
      ),
    );
  }

  Widget _chip(String dir, double m, IconData icon) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
    decoration: BoxDecoration(
      color: AppColors.surfaceHigh,
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: AppColors.border),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 16, color: AppColors.cyan),
        const SizedBox(width: 6),
        Text('$dir ${fmtDist(m)}', style: const TextStyle(fontWeight: FontWeight.w700)),
      ],
    ),
  );
}

/// Merkez = ben. Hedef nokta ölçekli halkalar üzerinde; uzaksa kenarda ok.
/// Pusula varsa ekranın üstü telefonun baktığı yön, yoksa kuzey.
class StakeoutPainter extends CustomPainter {
  StakeoutPainter({required this.delta, required this.heading, required this.accuracy, required this.color});
  final StakeoutDelta? delta;
  final double? heading, accuracy;
  final Color color;

  static const _ranges = [1.0, 2.0, 5.0, 10.0, 20.0, 50.0];

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2 - 14;
    final rot = -(heading ?? 0) * math.pi / 180;
    final d = delta;
    final dist = d?.distance ?? 0;
    final range = _ranges.firstWhere((x) => x >= dist * 1.15, orElse: () => _ranges.last);
    final k = r / range;

    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..color = AppColors.cyan.withValues(alpha: 0.18);
    for (var i = 1; i <= 4; i++) {
      canvas.drawCircle(c, r * i / 4, ring);
    }
    _label(canvas, fmtDist(range), Offset(c.dx + r * 0.71 + 2, c.dy + r * 0.71), AppColors.textDim);

    // Kuzey işareti.
    final nDir = Offset(math.sin(rot), -math.cos(rot));
    _label(canvas, 'K', c + nDir * (r + 8), AppColors.red, center: true, bold: true);

    // Ben + doğruluk dairesi.
    final acc = accuracy;
    if (acc != null && acc * k > 3) {
      canvas.drawCircle(c, math.min(acc * k, r), Paint()..color = AppColors.cyan.withValues(alpha: 0.1));
    }
    final me = Path()
      ..moveTo(c.dx, c.dy - 12)
      ..lineTo(c.dx + 8, c.dy + 8)
      ..lineTo(c.dx, c.dy + 3)
      ..lineTo(c.dx - 8, c.dy + 8)
      ..close();
    canvas.drawPath(me, Paint()..color = heading == null ? AppColors.textDim : AppColors.cyan);

    if (d == null) return;
    // Hedefin ekran konumu (döndürülmüş).
    final cs = math.cos(rot), sn = math.sin(rot);
    final ex = d.dE * cs - d.dN * sn;
    final ny = d.dE * sn + d.dN * cs;
    final v = Offset(ex, -ny);
    final line = Paint()
      ..color = color.withValues(alpha: 0.7)
      ..strokeWidth = 2;
    if (dist <= range) {
      final p = c + v * k;
      canvas.drawLine(c, p, line);
      canvas.drawCircle(p, 10, Paint()..color = color.withValues(alpha: 0.25));
      final cross = Paint()
        ..color = color
        ..strokeWidth = 2;
      canvas.drawLine(p - const Offset(9, 0), p + const Offset(9, 0), cross);
      canvas.drawLine(p - const Offset(0, 9), p + const Offset(0, 9), cross);
    } else {
      final u = v / v.distance;
      final tip = c + u * r;
      canvas.drawLine(c + u * 18, tip, line);
      final perp = Offset(-u.dy, u.dx);
      final head = Path()
        ..moveTo(tip.dx, tip.dy)
        ..lineTo((tip - u * 18 + perp * 9).dx, (tip - u * 18 + perp * 9).dy)
        ..lineTo((tip - u * 18 - perp * 9).dx, (tip - u * 18 - perp * 9).dy)
        ..close();
      canvas.drawPath(head, Paint()..color = color);
    }
  }

  void _label(Canvas canvas, String s, Offset at, Color col, {bool center = false, bool bold = false}) {
    final tp = TextPainter(
      text: TextSpan(
        text: s,
        style: TextStyle(fontSize: 11, color: col, fontWeight: bold ? FontWeight.w900 : FontWeight.w500),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, center ? at - Offset(tp.width / 2, tp.height / 2) : at);
  }

  @override
  bool shouldRepaint(StakeoutPainter o) =>
      o.delta?.dE != delta?.dE ||
      o.delta?.dN != delta?.dN ||
      o.heading != heading ||
      o.accuracy != accuracy ||
      o.color != color;
}
