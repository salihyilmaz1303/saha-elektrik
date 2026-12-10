import 'package:material_ui/material_ui.dart';

import '../../../core/ui/format.dart';
import '../../../core/ui/theme.dart';
import '../../../core/ui/widgets.dart';
import '../data/conductors.dart';
import '../engine/electrical.dart';
import '../engine/pole_force.dart';
import 'calc_frame.dart';

class GroundingPage extends StatefulWidget {
  const GroundingPage({super.key});
  @override
  State<GroundingPage> createState() => _GroundingPageState();
}

class _GroundingPageState extends State<GroundingPage> {
  Electrode _type = Electrode.cubuk;
  final _rho = TextEditingController(text: '100');
  final _dim = TextEditingController(text: '1,5');
  final _n = TextEditingController(text: '1');
  final _d = TextEditingController(text: '16');
  final _rcd = TextEditingController(text: '300');
  void _refresh([_]) => setState(() {});

  @override
  Widget build(BuildContext context) {
    final r = tryCalc(() {
      final rho = req(_rho, 'ρ');
      final dim = req(_dim, 'Boyut');
      final single = earthResistance(type: _type, rho: rho, dim: dim);
      final n = (opt(_n) ?? 1).round();
      final dwight = _type == Electrode.cubuk
          ? rodResistanceDwight(rho: rho, lengthM: dim, diameterMm: opt(_d) ?? 16)
          : null;
      final total = parallelElectrodes(single, n);
      final maxR = maxEarthForRcd(iDeltaNmA: opt(_rcd) ?? 300);
      return (single: single, dwight: dwight, total: total, n: n, maxR: maxR);
    });
    return CalcPageFrame(
      title: 'Topraklama direnci',
      subtitle: 'Topraklama Yönetmeliği yaklaşık formülleri',
      children: [
        const SectionTitle('Toprak'),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final e in soilResistivity.entries)
              ActionChip(
                label: Text('${e.key} · ${fmt(e.value, 0)}'),
                onPressed: () => setState(() => _rho.text = e.value.toStringAsFixed(0)),
              ),
          ],
        ),
        const SizedBox(height: 12),
        NumField(label: 'Özgül direnç ρ', suffix: 'Ω·m', controller: _rho, onChanged: _refresh),
        const SectionTitle('Elektrot'),
        DropdownButtonFormField<Electrode>(
          isExpanded: true,
          initialValue: _type,
          decoration: const InputDecoration(labelText: 'Tip'),
          items: [for (final e in Electrode.values) DropdownMenuItem(value: e, child: Text(e.label))],
          onChanged: (v) => setState(() => _type = v ?? _type),
        ),
        const SizedBox(height: 12),
        FieldRow([
          NumField(label: _type.dimLabel, controller: _dim, onChanged: _refresh),
          NumField(label: 'Paralel adet', controller: _n, onChanged: _refresh),
          if (_type == Electrode.cubuk)
            NumField(label: 'Çubuk çapı', suffix: 'mm', controller: _d, onChanged: _refresh),
        ]),
        NumField(label: 'Kaçak akım rölesi IΔn', suffix: 'mA', controller: _rcd, onChanged: _refresh),
        const SizedBox(height: 12),
        if (r.error != null)
          ErrorBox(r.error!)
        else
          Builder(
            builder: (_) {
              final v = r.value!;
              final ok = v.total <= v.maxR;
              return ResultPanel(
                title: 'TOPRAKLAMA — ${_type.label}',
                lines: [
                  ResultLine('Toplam yayılma direnci', fmt(v.total, 2), unit: 'Ω', highlight: true),
                  ResultLine('Tek elektrot (yönetmelik)', fmt(v.single, 2), unit: 'Ω'),
                  if (v.dwight != null) ResultLine('Tek çubuk (Dwight)', fmt(v.dwight, 2), unit: 'Ω'),
                  ResultLine('TT + RCD için izin verilen', fmt(v.maxR, 1), unit: 'Ω'),
                  ResultLine(
                    'Durum (50 V / IΔn)',
                    ok ? 'Uygun' : 'Yetersiz',
                    color: ok ? AppColors.lime : AppColors.red,
                  ),
                ],
                notes: const [
                  'Çubuk ρ/L, şerit 2ρ/L, levha ρ/4,5a, halka 2ρ/3D, gözlü ρ/2D (D = 1,13√A).',
                  'Paralel elektrotlar en az 2L aralıkla; etkileşim için 1,15 katsayısı alındı.',
                  'Trafo merkezi / OG topraklamasında dokunma ve adım gerilimleri ayrıca hesaplanmalıdır.',
                ],
              );
            },
          ),
      ],
    );
  }
}

class OhmPowerPage extends StatefulWidget {
  const OhmPowerPage({super.key});
  @override
  State<OhmPowerPage> createState() => _OhmPowerPageState();
}

class _OhmPowerPageState extends State<OhmPowerPage> {
  final _u = TextEditingController(text: '230');
  final _i = TextEditingController();
  final _r = TextEditingController();
  final _p = TextEditingController(text: '2000');
  Phase _ph = Phase.three;
  bool _fromP = true;
  final _pv = TextEditingController(text: '15');
  final _uv = TextEditingController(text: '400');
  final _cos = TextEditingController(text: '0,85');
  void _refresh([_]) => setState(() {});

  @override
  Widget build(BuildContext context) {
    final o = tryCalc(() => solveOhm(u: opt(_u), i: opt(_i), r: opt(_r), p: opt(_p)));
    final pw = tryCalc(() {
      final v = req(_pv, _fromP ? 'Güç' : 'Akım');
      return _fromP
          ? powerFromP(pW: v * 1000, uV: req(_uv, 'Gerilim'), cosPhi: req(_cos, 'cosφ'), phase: _ph)
          : powerFromI(iA: v, uV: req(_uv, 'Gerilim'), cosPhi: req(_cos, 'cosφ'), phase: _ph);
    });
    return CalcPageFrame(
      title: 'Ohm ve güç',
      children: [
        const SectionTitle('Ohm kanunu — iki değer girin'),
        FieldRow([
          NumField(label: 'Gerilim U', suffix: 'V', controller: _u, onChanged: _refresh),
          NumField(label: 'Akım I', suffix: 'A', controller: _i, onChanged: _refresh),
        ]),
        FieldRow([
          NumField(label: 'Direnç R', suffix: 'Ω', controller: _r, onChanged: _refresh),
          NumField(label: 'Güç P', suffix: 'W', controller: _p, onChanged: _refresh),
        ]),
        if (o.error != null)
          ErrorBox(o.error!)
        else
          ResultPanel(
            title: 'OHM',
            lines: [
              ResultLine('U', fmt(o.value!.u, 3), unit: 'V'),
              ResultLine('I', fmt(o.value!.i, 3), unit: 'A'),
              ResultLine('R', fmt(o.value!.r, 3), unit: 'Ω'),
              ResultLine('P', fmt(o.value!.p, 2), unit: 'W'),
            ],
          ),
        const SectionTitle('AC güç ve akım'),
        SegmentedButton<Phase>(
          segments: const [
            ButtonSegment(value: Phase.three, label: Text('3 faz')),
            ButtonSegment(value: Phase.mono, label: Text('1 faz')),
          ],
          selected: {_ph},
          showSelectedIcon: false,
          onSelectionChanged: (v) => setState(() {
            _ph = v.first;
            _uv.text = _ph == Phase.three ? '400' : '230';
          }),
        ),
        const SizedBox(height: 10),
        SegmentedButton<bool>(
          segments: const [
            ButtonSegment(value: true, label: Text('Güçten akım')),
            ButtonSegment(value: false, label: Text('Akımdan güç')),
          ],
          selected: {_fromP},
          showSelectedIcon: false,
          onSelectionChanged: (v) => setState(() => _fromP = v.first),
        ),
        const SizedBox(height: 12),
        FieldRow([
          NumField(
            label: _fromP ? 'Aktif güç P' : 'Akım I',
            suffix: _fromP ? 'kW' : 'A',
            controller: _pv,
            onChanged: _refresh,
          ),
          NumField(label: 'Gerilim', suffix: 'V', controller: _uv, onChanged: _refresh),
          NumField(label: 'cosφ', controller: _cos, onChanged: _refresh),
        ]),
        if (pw.error != null)
          ErrorBox(pw.error!)
        else
          ResultPanel(
            title: 'AC GÜÇ',
            lines: [
              ResultLine(
                _fromP ? 'Akım' : 'Aktif güç',
                _fromP ? fmt(pw.value!.i, 2) : fmt(pw.value!.p / 1000, 2),
                unit: _fromP ? 'A' : 'kW',
                highlight: true,
              ),
              ResultLine('Görünür güç S', fmt(pw.value!.s / 1000, 2), unit: 'kVA'),
              ResultLine('Reaktif güç Q', fmt(pw.value!.q / 1000, 2), unit: 'kVAr'),
              if (!_fromP) ResultLine('Akım', fmt(pw.value!.i, 2), unit: 'A'),
            ],
          ),
      ],
    );
  }
}

class SagPage extends StatefulWidget {
  const SagPage({super.key});
  @override
  State<SagPage> createState() => _SagPageState();
}

class _SagPageState extends State<SagPage> {
  String _code = 'raven';
  final _a = TextEditingController(text: '80');
  final _t = TextEditingController(text: '400');
  final _w = TextEditingController();
  void _refresh([_]) => setState(() {});

  @override
  void initState() {
    super.initState();
    _w.text = fmt(conductorByCode(_code).weightKgPerM, 4);
  }

  @override
  Widget build(BuildContext context) {
    final r = tryCalc(
      () => sagM(weightDaNPerM: req(_w, 'Ağırlık'), spanM: req(_a, 'Açıklık'), tensionDaN: req(_t, 'Çekme')),
    );
    return CalcPageFrame(
      title: 'Sehim (basit)',
      subtitle: 'f = g·a² / 8T',
      children: [
        const SectionTitle('İletken'),
        DropdownButtonFormField<String>(
          initialValue: _code,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'İletken'),
          items: [for (final c in conductors) DropdownMenuItem(value: c.code, child: Text(c.display))],
          onChanged: (v) => setState(() {
            _code = v ?? _code;
            _w.text = fmt(conductorByCode(_code).weightKgPerM, 4);
          }),
        ),
        const SizedBox(height: 12),
        FieldRow([
          NumField(label: 'Açıklık a', suffix: 'm', controller: _a, onChanged: _refresh),
          NumField(label: 'Yatay çekme T', suffix: 'daN', controller: _t, onChanged: _refresh),
          NumField(label: 'Birim ağırlık g', suffix: 'daN/m', controller: _w, onChanged: _refresh),
        ]),
        if (r.error != null)
          ErrorBox(r.error!)
        else
          ResultPanel(
            title: 'SEHİM',
            lines: [ResultLine('Orta noktada sehim f', fmt(r.value, 2), unit: 'm', highlight: true)],
            notes: const [
              'Parabol yaklaşımı, eşit yükseklikte askı noktaları; sıcaklık ve buz durum değişimi hesabı (durum denklemi) sonraki sürümde.',
            ],
          ),
      ],
    );
  }
}

class ConductorTablePage extends StatelessWidget {
  const ConductorTablePage({super.key});
  @override
  Widget build(BuildContext context) {
    return CalcPageFrame(
      title: 'İletken tablosu',
      subtitle: '≈ işaretli değerler yaklaşık katalog',
      children: [
        for (final k in ConductorKind.values) ...[
          SectionTitle(k.label),
          for (final c in conductors.where((c) => c.kind == k))
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: GlowCard(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(c.display, style: const TextStyle(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 14,
                      runSpacing: 4,
                      children: [
                        _kv('Ø', '${fmt(c.diameterMm, 2)} mm'),
                        _kv('Kesit', '${fmt(c.areaMm2, 1)} mm²'),
                        _kv('Ağırlık', '${fmt(c.weightKgPerM, 3)} kg/m'),
                        _kv('Kopma', '${fmt(c.breakingLoadDaN, 0)} daN'),
                        _kv('R20', '${fmt(c.r20OhmPerKm, 4)} Ω/km'),
                        _kv('X', '${fmt(c.xOhmPerKm, 2)} Ω/km'),
                        _kv('Akım', '${fmt(c.ampacityA, 0)} A'),
                      ],
                    ),
                  ],
                ),
              ),
            ),
        ],
      ],
    );
  }

  Widget _kv(String k, String v) => Text.rich(
    TextSpan(
      children: [
        TextSpan(
          text: '$k ',
          style: const TextStyle(color: AppColors.textDim, fontSize: 12),
        ),
        TextSpan(
          text: v,
          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
        ),
      ],
    ),
  );
}
