import 'package:material_ui/material_ui.dart';

import '../../../core/ui/format.dart';
import '../../../core/ui/theme.dart';
import '../../../core/ui/widgets.dart';
import '../data/conductors.dart';
import '../data/pole_repository.dart';
import '../data/poles.dart';
import '../engine/pole_force.dart';
import 'calc_frame.dart';
import 'pole_catalog_page.dart';

class _Group {
  _Group(Conductor c, {int count = 3, double height = 9})
    : code = c.code,
      count = TextEditingController(text: '$count'),
      tension = TextEditingController(text: c.maxTensionDaN.toStringAsFixed(0)),
      height = TextEditingController(text: fmt(height, 1));
  String code;
  final TextEditingController count, tension, height;
  Conductor get conductor => conductorByCode(code);
}

class PoleForcePage extends StatefulWidget {
  const PoleForcePage({super.key});
  @override
  State<PoleForcePage> createState() => _PoleForcePageState();
}

class _PoleForcePageState extends State<PoleForcePage> {
  PoleFunction _fn = PoleFunction.tasiyici;
  final _span1 = TextEditingController(text: '80');
  final _span2 = TextEditingController(text: '80');
  final _angle = TextEditingController(text: '0');
  final _height = TextEditingController(text: '9,3');
  final _groups = <_Group>[_Group(conductorByCode('raven'), height: 9)];
  int _ice = 2;
  bool _poleWind = false;
  PoleFamily? _family;
  int? _poleId;

  void _refresh([_]) => setState(() {});

  Pole? get _pole {
    final list = PoleRepository.instance.poles.value;
    for (final p in list) {
      if (p.id == _poleId) return p;
    }
    return null;
  }

  PoleForceInput _input() {
    final h = req(_height, 'Direk yüksekliği');
    final pole = _pole;
    return PoleForceInput(
      function: _fn,
      groups: [
        for (final g in _groups)
          ConductorGroup(
            label: g.conductor.name,
            count: req(g.count, 'İletken sayısı').round(),
            diameterMm: g.conductor.diameterMm,
            weightKgPerM: g.conductor.weightKgPerM,
            tensionDaN: req(g.tension, 'Çekme kuvveti'),
            attachHeightM: req(g.height, 'Bağlantı yüksekliği'),
          ),
      ],
      span1M: req(_span1, 'Açıklık 1'),
      span2M: _fn == PoleFunction.nihayet ? 0 : req(_span2, 'Açıklık 2'),
      angleDeg: _fn == PoleFunction.tasiyici || _fn == PoleFunction.nihayet
          ? (opt(_angle) ?? 0)
          : req(_angle, 'Sapma açısı'),
      poleHeightM: h,
      poleWindAreaM2: pole?.windAreaM2 ?? h * 0.09,
      poleDragCoeff: pole?.dragCoeff ?? 2.8,
      includePoleWind: _poleWind,
      iceZone: _ice,
    );
  }

  @override
  Widget build(BuildContext context) {
    final r = tryCalc(() => calculatePoleForce(_input()));
    return ValueListenableBuilder<List<Pole>>(
      valueListenable: PoleRepository.instance.poles,
      builder: (context, poles, _) => CalcPageFrame(
        title: 'Direk tepe kuvveti',
        subtitle: 'EKAT Yön. Md.48–49',
        actions: [
          IconButton(
            tooltip: 'Direk kataloğu',
            icon: const Icon(Icons.inventory_2_outlined),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const PoleCatalogPage())),
          ),
        ],
        children: [
          const SectionTitle('Direk görevi'),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final f in PoleFunction.values)
                ChoiceChip(label: Text(f.label), selected: _fn == f, onSelected: (_) => setState(() => _fn = f)),
            ],
          ),
          const SectionTitle('Hat geometrisi'),
          FieldRow([
            NumField(
              label: _fn == PoleFunction.nihayet ? 'Açıklık' : 'Açıklık 1',
              suffix: 'm',
              controller: _span1,
              onChanged: _refresh,
            ),
            if (_fn != PoleFunction.nihayet)
              NumField(label: 'Açıklık 2', suffix: 'm', controller: _span2, onChanged: _refresh),
          ]),
          FieldRow([
            if (_fn == PoleFunction.kose || _fn == PoleFunction.durdurucu || _fn == PoleFunction.tasiyici)
              NumField(
                label: 'Sapma açısı α',
                suffix: '°',
                controller: _angle,
                onChanged: _refresh,
                helper: 'Düz hatta 0; 180 − iç açı',
              ),
            NumField(label: 'Direk toprak üstü boy', suffix: 'm', controller: _height, onChanged: _refresh),
          ]),
          DropdownButtonFormField<int>(
            isExpanded: true,
            initialValue: _ice,
            decoration: const InputDecoration(labelText: 'Buz yükü bölgesi (düşey yük için)'),
            items: [
              for (final z in [1, 2, 3, 4, 5])
                DropdownMenuItem(value: z, child: Text('$z. bölge  (k = ${fmt(iceK(z), 1)})')),
            ],
            onChanged: (v) => setState(() => _ice = v ?? 1),
          ),
          SectionTitle(
            'İletkenler',
            trailing: TextButton.icon(
              onPressed: () => setState(() => _groups.add(_Group(conductorByCode('aer_3x50'), count: 1, height: 7.5))),
              icon: const Icon(Icons.add, size: 18),
              label: const Text('Grup ekle'),
            ),
          ),
          for (var i = 0; i < _groups.length; i++) ...[_groupCard(i), const SizedBox(height: 10)],
          const SectionTitle('Direk seçimi (karşılaştırma)'),
          DropdownButtonFormField<PoleFamily?>(
            isExpanded: true,
            initialValue: _family,
            decoration: const InputDecoration(labelText: 'Direk tipi'),
            items: [
              const DropdownMenuItem(value: null, child: Text('Tümü')),
              for (final f in PoleFamily.values) DropdownMenuItem(value: f, child: Text(f.label)),
            ],
            onChanged: (v) => setState(() {
              _family = v;
              _poleId = null;
            }),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<int?>(
            key: ValueKey(_family),
            initialValue: _poleId,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Direk'),
            items: [
              const DropdownMenuItem(value: null, child: Text('Seçilmedi (yalnız gerekli kuvvet)')),
              for (final p in poles.where((p) => _family == null || p.family == _family))
                DropdownMenuItem(
                  value: p.id,
                  child: Text(p.name, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: (v) => setState(() {
              _poleId = v;
              final p = _pole;
              if (p != null) _height.text = fmt(p.heightM, 1);
            }),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _poleWind,
            onChanged: (v) => setState(() => _poleWind = v),
            title: const Text('Direğin kendi rüzgar yükünü ekle'),
            subtitle: const Text(
              'Katalog tepe kuvveti direk rüzgarını içermiyorsa açın',
              style: TextStyle(fontSize: 12, color: AppColors.textDim),
            ),
          ),
          const SizedBox(height: 8),
          if (r.error != null) ErrorBox(r.error!) else _results(r.value!, poles),
        ],
      ),
    );
  }

  Widget _groupCard(int i) {
    final g = _groups[i];
    final c = g.conductor;
    return GlowCard(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<String>(
                  initialValue: g.code,
                  isExpanded: true,
                  decoration: InputDecoration(labelText: 'Grup ${i + 1} iletken'),
                  items: [
                    for (final k in ConductorKind.values) ...[
                      DropdownMenuItem(
                        enabled: false,
                        value: '__${k.name}',
                        child: Text(
                          k.label,
                          style: const TextStyle(color: AppColors.cyan, fontSize: 12, fontWeight: FontWeight.w700),
                        ),
                      ),
                      for (final cc in conductors.where((x) => x.kind == k))
                        DropdownMenuItem(value: cc.code, child: Text(cc.display)),
                    ],
                  ],
                  onChanged: (v) => setState(() {
                    if (v == null || v.startsWith('__')) return;
                    g.code = v;
                    g.tension.text = g.conductor.maxTensionDaN.toStringAsFixed(0);
                    if (g.conductor.kind != ConductorKind.acsr && g.count.text == '3') g.count.text = '1';
                  }),
                ),
              ),
              if (_groups.length > 1)
                IconButton(onPressed: () => setState(() => _groups.removeAt(i)), icon: const Icon(Icons.close_rounded)),
            ],
          ),
          const SizedBox(height: 12),
          FieldRow([
            NumField(label: 'Adet', controller: g.count, onChanged: _refresh),
            NumField(label: 'Max çekme / iletken', suffix: 'daN', controller: g.tension, onChanged: _refresh),
            NumField(label: 'Bağlantı yük.', suffix: 'm', controller: g.height, onChanged: _refresh),
          ]),
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              'Ø ${fmt(c.diameterMm, 1)} mm · ${fmt(c.weightKgPerM, 3)} kg/m · kopma ${fmt(c.breakingLoadDaN, 0)} daN'
              ' · %45 = ${fmt(c.maxTensionDaN, 0)} daN${c.approximate ? ' · ≈ yaklaşık katalog' : ''}',
              style: const TextStyle(fontSize: 11.5, color: AppColors.textDim),
            ),
          ),
        ],
      ),
    );
  }

  Widget _results(PoleForceResult res, List<Pole> poles) {
    final pole = _pole;
    final req0 = res.requiredDaN;
    final lines = <ResultLine>[
      ResultLine('Gerekli tepe kuvveti (${res.governing.title})', fmt(req0, 0), unit: 'daN', highlight: true),
      for (final c in res.cases)
        ResultLine(
          c.title,
          fmt(c.forceDaN, 0),
          unit: 'daN',
          color: c == res.governing ? AppColors.cyan : (c.abnormal ? AppColors.textDim : null),
        ),
      ResultLine('Düşey yük (iletken + buz)', fmt(res.verticalLoadDaN, 0), unit: 'daN'),
      if (res.poleWindTopDaN > 0)
        ResultLine('Direk rüzgarı (tepeye indirgenmiş)', fmt(res.poleWindTopDaN, 0), unit: 'daN'),
    ];
    if (pole != null) {
      final u = req0 / pole.nominalForceDaN * 100;
      lines.add(
        ResultLine('${pole.name} kullanım oranı', '%${fmt(u, 0)}', color: u <= 100 ? AppColors.lime : AppColors.red),
      );
    }
    final suitable = <PoleFamily, Pole>{};
    for (final p in poles) {
      if (p.nominalForceDaN < req0) continue;
      final cur = suitable[p.family];
      if (cur == null || p.nominalForceDaN < cur.nominalForceDaN) suitable[p.family] = p;
    }
    String text() {
      final b = StringBuffer('DİREK TEPE KUVVETİ — ${_fn.label}\n');
      b.writeln(
        'Açıklık: ${_span1.text}${_fn == PoleFunction.nihayet ? '' : ' / ${_span2.text}'} m, α = ${_angle.text}°, H = ${_height.text} m',
      );
      for (final g in _groups) {
        b.writeln('• ${g.count.text} × ${g.conductor.name}, T = ${g.tension.text} daN, h = ${g.height.text} m');
      }
      for (final l in lines) {
        b.writeln('${l.label}: ${l.value} ${l.unit}');
      }
      if (suitable.isNotEmpty) {
        b.writeln('Uygun en küçük direkler: ${suitable.values.map((p) => p.name).join(', ')}');
      }
      return b.toString();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ResultPanel(title: 'SONUÇ', lines: lines, notes: res.notes, saveText: text),
        const SectionTitle('Uygun en küçük direkler'),
        if (suitable.isEmpty)
          const ErrorBox('Katalogda bu kuvveti karşılayan direk yok. Kataloğa direk ekleyin veya hattı bölün.')
        else
          GlowCard(
            child: Column(
              children: [
                for (final p in suitable.values)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        const Icon(Icons.check_circle_outline, size: 18, color: AppColors.lime),
                        const SizedBox(width: 8),
                        Expanded(child: Text(p.name)),
                        Text(
                          '%${fmt(req0 / p.nominalForceDaN * 100, 0)}',
                          style: const TextStyle(color: AppColors.textDim),
                        ),
                      ],
                    ),
                  ),
                if (poles.any((p) => p.isSample))
                  const Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: Text(
                      'Katalogdaki örnek kayıtları kendi direk değerlerinizle güncelleyin (sağ üst ▣).',
                      style: TextStyle(fontSize: 12, color: AppColors.amber),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}
