import 'package:material_ui/material_ui.dart';

import '../../../core/ui/format.dart';
import '../../../core/ui/theme.dart';
import '../../../core/ui/widgets.dart';
import '../data/conductors.dart';
import '../engine/electrical.dart';
import 'calc_frame.dart';

/// Sistem seçimi: AG 3 faz, AG 1 faz, OG.
enum Sys { ag3, ag1, og }

extension SysX on Sys {
  String get label => switch (this) {
    Sys.ag3 => 'AG 3~ 400 V',
    Sys.ag1 => 'AG 1~ 230 V',
    Sys.og => 'OG',
  };
  Phase get phase => this == Sys.ag1 ? Phase.mono : Phase.three;
}

class VoltageDropPage extends StatefulWidget {
  const VoltageDropPage({super.key});
  @override
  State<VoltageDropPage> createState() => _VoltageDropPageState();
}

class _LoadRow {
  _LoadRow(String p, String l) : p = TextEditingController(text: p), l = TextEditingController(text: l);
  final TextEditingController p, l;
}

class _VoltageDropPageState extends State<VoltageDropPage> {
  Sys _sys = Sys.ag3;
  String _code = 'aer_3x70';
  final _ogKv = TextEditingController(text: '34,5');
  final _r = TextEditingController();
  final _x = TextEditingController();
  final _cos = TextEditingController(text: '0,9');
  final _loads = [_LoadRow('30', '250')];

  @override
  void initState() {
    super.initState();
    _fillRx();
  }

  void _fillRx() {
    final c = conductorByCode(_code);
    _r.text = fmt(c.r20OhmPerKm, 4);
    _x.text = fmt(c.xOhmPerKm, 2);
  }

  void _refresh([_]) => setState(() {});

  @override
  Widget build(BuildContext context) {
    final u = switch (_sys) {
      Sys.ag3 => 400.0,
      Sys.ag1 => 230.0,
      Sys.og => (parseNum(_ogKv.text) ?? 34.5) * 1000,
    };
    final r = tryCalc(
      () => voltageDrop(
        loads: [for (final l in _loads) LoadPoint(powerKw: req(l.p, 'Yük gücü'), distanceM: req(l.l, 'Uzaklık'))],
        uV: u,
        rOhmPerKm: req(_r, 'r'),
        xOhmPerKm: req(_x, 'x'),
        cosPhi: req(_cos, 'cosφ'),
        phase: _sys.phase,
      ),
    );
    final limit = _sys == Sys.og ? 7.0 : 5.0;
    return CalcPageFrame(
      title: 'Gerilim düşümü',
      subtitle: 'Moment yöntemi · %e = ΣP·L·(r + x·tanφ) / 10U²',
      children: [
        const SectionTitle('Sistem'),
        SegmentedButton<Sys>(
          segments: [for (final s in Sys.values) ButtonSegment(value: s, label: Text(s.label))],
          selected: {_sys},
          showSelectedIcon: false,
          onSelectionChanged: (v) => setState(() => _sys = v.first),
        ),
        if (_sys == Sys.og) ...[
          const SizedBox(height: 12),
          NumField(label: 'OG gerilimi', suffix: 'kV', controller: _ogKv, onChanged: _refresh),
        ],
        const SectionTitle('İletken'),
        DropdownButtonFormField<String>(
          initialValue: _code,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Katalogdan seç (r, x doldurulur)'),
          items: [for (final c in conductors) DropdownMenuItem(value: c.code, child: Text(c.display))],
          onChanged: (v) => setState(() {
            _code = v ?? _code;
            _fillRx();
          }),
        ),
        const SizedBox(height: 12),
        FieldRow([
          NumField(label: 'r', suffix: 'Ω/km', controller: _r, onChanged: _refresh),
          NumField(label: 'x', suffix: 'Ω/km', controller: _x, onChanged: _refresh),
          NumField(label: 'cosφ', controller: _cos, onChanged: _refresh),
        ]),
        SectionTitle(
          'Yükler (kaynaktan uzaklık)',
          trailing: TextButton.icon(
            onPressed: () => setState(() => _loads.add(_LoadRow('', ''))),
            icon: const Icon(Icons.add, size: 18),
            label: const Text('Yük ekle'),
          ),
        ),
        for (var i = 0; i < _loads.length; i++)
          Row(
            children: [
              Expanded(
                child: FieldRow([
                  NumField(label: 'Güç ${i + 1}', suffix: 'kW', controller: _loads[i].p, onChanged: _refresh),
                  NumField(label: 'Uzaklık', suffix: 'm', controller: _loads[i].l, onChanged: _refresh),
                ]),
              ),
              if (_loads.length > 1)
                IconButton(onPressed: () => setState(() => _loads.removeAt(i)), icon: const Icon(Icons.close_rounded)),
            ],
          ),
        const SizedBox(height: 6),
        if (r.error != null)
          ErrorBox(r.error!)
        else
          Builder(
            builder: (context) {
              final v = r.value!;
              return ResultPanel(
                title: 'GERİLİM DÜŞÜMÜ — ${_sys.label} · ${conductorByCode(_code).name}',
                lines: [
                  ResultLine(
                    'Gerilim düşümü',
                    '%${fmt(v.percent, 2)}',
                    highlight: true,
                    color: v.percent <= limit ? null : AppColors.red,
                  ),
                  ResultLine('Düşüm', fmt(v.volts, 1), unit: 'V'),
                  ResultLine('Toplam moment ΣP·L', fmt(v.momentKwM, 0), unit: 'kW·m'),
                  ResultLine('Toplam akım (kaynakta)', fmt(v.currentA, 1), unit: 'A'),
                  ResultLine('Yaklaşık hat kaybı', fmt(v.lossKw, 2), unit: 'kW'),
                  ResultLine(
                    'Durum',
                    v.percent <= limit ? 'Uygun (≤ %${fmt(limit, 0)})' : 'Sınır aşıldı (> %${fmt(limit, 0)})',
                    color: v.percent <= limit ? AppColors.lime : AppColors.red,
                  ),
                ],
                notes: const [
                  'r değeri 20 °C katalog direncidir; sıcak iletkende %20–25 daha yüksek düşüm beklenir.',
                  'Sınır değeri projenize/şartnameye göre kontrol edin (AG şebeke tipik %5, OG %7).',
                ],
              );
            },
          ),
      ],
    );
  }
}

class CableSectionPage extends StatefulWidget {
  const CableSectionPage({super.key});
  @override
  State<CableSectionPage> createState() => _CableSectionPageState();
}

class _CableSectionPageState extends State<CableSectionPage> {
  Sys _sys = Sys.ag3;
  bool _cu = true, _ground = true;
  final _p = TextEditingController(text: '30');
  final _l = TextEditingController(text: '100');
  final _cos = TextEditingController(text: '0,9');
  final _max = TextEditingController(text: '3');
  void _refresh([_]) => setState(() {});

  @override
  Widget build(BuildContext context) {
    final u = _sys == Sys.ag1 ? 230.0 : 400.0;
    final r = tryCalc(
      () => chooseCableSection(
        pW: req(_p, 'Güç') * 1000,
        uV: u,
        cosPhi: req(_cos, 'cosφ'),
        lengthM: req(_l, 'Uzunluk'),
        maxDropPercent: req(_max, 'İzin verilen düşüm'),
        copper: _cu,
        inGround: _ground,
        phase: _sys.phase,
      ),
    );
    return CalcPageFrame(
      title: 'Kablo kesit seçimi',
      subtitle: 'Akım taşıma + gerilim düşümü (NYY/NAYY)',
      children: [
        const SectionTitle('Sistem ve kablo'),
        SegmentedButton<Sys>(
          segments: const [
            ButtonSegment(value: Sys.ag3, label: Text('3~ 400 V')),
            ButtonSegment(value: Sys.ag1, label: Text('1~ 230 V')),
          ],
          selected: {_sys},
          showSelectedIcon: false,
          onSelectionChanged: (v) => setState(() => _sys = v.first),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: true, label: Text('Bakır')),
                  ButtonSegment(value: false, label: Text('Alüminyum')),
                ],
                selected: {_cu},
                showSelectedIcon: false,
                onSelectionChanged: (v) => setState(() => _cu = v.first),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        SegmentedButton<bool>(
          segments: const [
            ButtonSegment(value: true, label: Text('Toprakta')),
            ButtonSegment(value: false, label: Text('Havada')),
          ],
          selected: {_ground},
          showSelectedIcon: false,
          onSelectionChanged: (v) => setState(() => _ground = v.first),
        ),
        const SectionTitle('Yük'),
        FieldRow([
          NumField(label: 'Güç', suffix: 'kW', controller: _p, onChanged: _refresh),
          NumField(label: 'Uzunluk', suffix: 'm', controller: _l, onChanged: _refresh),
        ]),
        FieldRow([
          NumField(label: 'cosφ', controller: _cos, onChanged: _refresh),
          NumField(label: 'İzin verilen düşüm', suffix: '%', controller: _max, onChanged: _refresh),
        ]),
        if (r.error != null)
          ErrorBox(r.error!)
        else
          Builder(
            builder: (context) {
              final v = r.value!;
              String s(double? x) => x == null ? '240 mm² yetmiyor' : '${fmt(x, x < 10 ? 1 : 0)} mm²';
              final lines = [
                ResultLine(
                  'Seçilen kesit',
                  v.selected == null ? 'Paralel kablo gerekli' : fmt(v.selected, v.selected! < 10 ? 1 : 0),
                  unit: v.selected == null ? '' : 'mm²',
                  highlight: true,
                ),
                ResultLine('Hesap akımı', fmt(v.currentA, 1), unit: 'A'),
                ResultLine('Akım taşımaya göre', s(v.byAmpacity)),
                ResultLine('Gerilim düşümüne göre', s(v.byDrop)),
                if (v.selected != null) ResultLine('Seçilen kesitte düşüm', '%${fmt(v.dropPercentAtSelected, 2)}'),
                if (v.selected != null)
                  ResultLine('Seçilen kesit akım kapasitesi', fmt(v.ampacityAtSelected, 0), unit: 'A'),
              ];
              return ResultPanel(
                title: 'KESİT SEÇİMİ',
                lines: lines,
                notes: const [
                  'Akım kapasiteleri VDE 0298-4 NYY (3 yüklü damar) değerleridir; Al için 0,78 katsayısı. '
                      'Gruplama ve ortam sıcaklığı düzeltmesi uygulanmadı.',
                  'Gerilim düşümü iç tesis formülüyle (k: Cu 56, Al 35) hesaplanır.',
                ],
              );
            },
          ),
      ],
    );
  }
}
