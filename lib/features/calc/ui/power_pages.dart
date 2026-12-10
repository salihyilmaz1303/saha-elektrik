import 'package:material_ui/material_ui.dart';

import '../../../core/ui/format.dart';
import '../../../core/ui/theme.dart';
import '../../../core/ui/widgets.dart';
import '../data/conductors.dart';
import '../engine/electrical.dart';
import 'calc_frame.dart';

Widget _trafoPicker(double kva, ValueChanged<TrafoData> onPick) => DropdownButtonFormField<double>(
  isExpanded: true,
  initialValue: kva,
  decoration: const InputDecoration(labelText: 'Trafo gücü (tipik değerleri doldurur)'),
  items: [for (final t in standardTrafos) DropdownMenuItem(value: t.kva, child: Text('${fmt(t.kva, 0)} kVA'))],
  onChanged: (v) => onPick(standardTrafos.firstWhere((t) => t.kva == v)),
);

class ShortCircuitPage extends StatefulWidget {
  const ShortCircuitPage({super.key});
  @override
  State<ShortCircuitPage> createState() => _ShortCircuitPageState();
}

class _ShortCircuitPageState extends State<ShortCircuitPage> {
  double _kva = 400;
  final _s = TextEditingController(text: '400');
  final _uk = TextEditingController(text: '4');
  final _pk = TextEditingController(text: '4600');
  final _sk = TextEditingController(text: '500');
  final _l = TextEditingController(text: '0');
  String _code = 'aer_3x70';
  final _r = TextEditingController();
  final _x = TextEditingController();
  void _refresh([_]) => setState(() {});

  @override
  void initState() {
    super.initState();
    _fill();
  }

  void _fill() {
    final c = conductorByCode(_code);
    _r.text = fmt(c.r20OhmPerKm, 4);
    _x.text = fmt(c.xOhmPerKm, 2);
  }

  @override
  Widget build(BuildContext context) {
    final r = tryCalc(
      () => shortCircuit(
        sKva: req(_s, 'Trafo gücü'),
        ukPercent: req(_uk, 'uk'),
        pkW: req(_pk, 'Bakır kaybı'),
        skMva: req(_sk, 'Şebeke kısa devre gücü'),
        lengthM: opt(_l) ?? 0,
        rOhmPerKm: opt(_r) ?? 0,
        xOhmPerKm: opt(_x) ?? 0,
      ),
    );
    return CalcPageFrame(
      title: 'Kısa devre akımı',
      subtitle: 'AG tarafı · IEC 60909 yaklaşımı',
      children: [
        const SectionTitle('Trafo ve şebeke'),
        _trafoPicker(
          _kva,
          (t) => setState(() {
            _kva = t.kva;
            _s.text = fmt(t.kva, 0).replaceAll('.', '');
            _uk.text = fmt(t.ukPercent, 0);
            _pk.text = t.pkW.toStringAsFixed(0);
          }),
        ),
        const SizedBox(height: 12),
        FieldRow([
          NumField(label: 'Sn', suffix: 'kVA', controller: _s, onChanged: _refresh),
          NumField(label: 'uk', suffix: '%', controller: _uk, onChanged: _refresh),
        ]),
        FieldRow([
          NumField(label: 'Bakır kaybı Pk', suffix: 'W', controller: _pk, onChanged: _refresh),
          NumField(label: 'OG kısa devre gücü', suffix: 'MVA', controller: _sk, onChanged: _refresh),
        ]),
        const SectionTitle('Hat (hat sonu arızası için)'),
        DropdownButtonFormField<String>(
          initialValue: _code,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'İletken'),
          items: [for (final c in conductors) DropdownMenuItem(value: c.code, child: Text(c.display))],
          onChanged: (v) => setState(() {
            _code = v ?? _code;
            _fill();
          }),
        ),
        const SizedBox(height: 12),
        FieldRow([
          NumField(label: 'Uzunluk', suffix: 'm', controller: _l, onChanged: _refresh),
          NumField(label: 'r', suffix: 'Ω/km', controller: _r, onChanged: _refresh),
          NumField(label: 'x', suffix: 'Ω/km', controller: _x, onChanged: _refresh),
        ]),
        if (r.error != null)
          ErrorBox(r.error!)
        else
          Builder(
            builder: (_) {
              final v = r.value!;
              return ResultPanel(
                title: 'KISA DEVRE',
                lines: [
                  ResultLine('3 faz kısa devre Ik3 (max)', fmt(v.ik3kA, 2), unit: 'kA', highlight: true),
                  ResultLine('Darbe akımı ip', fmt(v.ipkA, 2), unit: 'kA'),
                  ResultLine('Faz-nötr Ik1 (min)', fmt(v.ik1kA, 2), unit: 'kA'),
                  ResultLine('Trafo anma akımı', fmt(v.inTrafoA, 0), unit: 'A'),
                  ResultLine('Z şebeke', '${fmt(v.zNet.abs * 1000, 2)} mΩ'),
                  ResultLine('Z trafo (R / X)', '${fmt(v.zTrafo.re * 1000, 2)} / ${fmt(v.zTrafo.im * 1000, 2)} mΩ'),
                  ResultLine('Z hat (R / X)', '${fmt(v.zLine.re * 1000, 1)} / ${fmt(v.zLine.im * 1000, 1)} mΩ'),
                ],
                notes: const [
                  'Ik3: c = 1,05; Ik1: c = 0,95, nötr faz ile aynı kesitte, hat direnci 20 °C.',
                  'Kesici/sigorta kesme kapasitesi Ik3\'ten, açma koşulu Ik1\'den kontrol edilir.',
                ],
              );
            },
          ),
      ],
    );
  }
}

class TrafoLoadPage extends StatefulWidget {
  const TrafoLoadPage({super.key});
  @override
  State<TrafoLoadPage> createState() => _TrafoLoadPageState();
}

class _TrafoLoadPageState extends State<TrafoLoadPage> {
  double _kva = 250;
  final _s = TextEditingController(text: '250');
  final _p0 = TextEditingController(text: '425');
  final _pk = TextEditingController(text: '3250');
  final _i1 = TextEditingController(text: '250');
  final _i2 = TextEditingController(text: '220');
  final _i3 = TextEditingController(text: '270');
  final _cos = TextEditingController(text: '0,9');
  void _refresh([_]) => setState(() {});

  @override
  Widget build(BuildContext context) {
    final r = tryCalc(
      () => trafoLoading(
        sKva: req(_s, 'Trafo gücü'),
        phaseCurrentsA: [req(_i1, 'L1'), req(_i2, 'L2'), req(_i3, 'L3')],
        cosPhi: req(_cos, 'cosφ'),
        p0W: opt(_p0) ?? 0,
        pkW: opt(_pk) ?? 0,
      ),
    );
    return CalcPageFrame(
      title: 'Trafo yüklenmesi',
      subtitle: 'Pens ampermetre ölçümünden',
      children: [
        const SectionTitle('Trafo'),
        _trafoPicker(
          _kva,
          (t) => setState(() {
            _kva = t.kva;
            _s.text = t.kva.toStringAsFixed(0);
            _p0.text = t.p0W.toStringAsFixed(0);
            _pk.text = t.pkW.toStringAsFixed(0);
          }),
        ),
        const SizedBox(height: 12),
        FieldRow([
          NumField(label: 'Sn', suffix: 'kVA', controller: _s, onChanged: _refresh),
          NumField(label: 'Boşta kayıp P0', suffix: 'W', controller: _p0, onChanged: _refresh),
          NumField(label: 'Yük kaybı Pk', suffix: 'W', controller: _pk, onChanged: _refresh),
        ]),
        const SectionTitle('Ölçülen faz akımları'),
        FieldRow([
          NumField(label: 'L1', suffix: 'A', controller: _i1, onChanged: _refresh),
          NumField(label: 'L2', suffix: 'A', controller: _i2, onChanged: _refresh),
          NumField(label: 'L3', suffix: 'A', controller: _i3, onChanged: _refresh),
        ]),
        NumField(label: 'cosφ', controller: _cos, onChanged: _refresh),
        const SizedBox(height: 12),
        if (r.error != null)
          ErrorBox(r.error!)
        else
          Builder(
            builder: (_) {
              final v = r.value!;
              final c = v.loadPercent <= 80 ? AppColors.lime : (v.loadPercent <= 100 ? AppColors.amber : AppColors.red);
              return ResultPanel(
                title: 'TRAFO YÜKLENMESİ',
                lines: [
                  ResultLine('Yüklenme', '%${fmt(v.loadPercent, 1)}', highlight: true, color: c),
                  ResultLine('Görünür güç', fmt(v.loadKva, 1), unit: 'kVA'),
                  ResultLine('Anma faz akımı', fmt(v.ratedCurrentA, 0), unit: 'A'),
                  ResultLine(
                    'Faz dengesizliği',
                    '%${fmt(v.imbalancePercent, 1)}',
                    color: v.imbalancePercent > 20 ? AppColors.amber : null,
                  ),
                  ResultLine('Toplam kayıp', fmt(v.lossW, 0), unit: 'W'),
                  ResultLine('Verim', '%${fmt(v.efficiencyPercent, 2)}'),
                ],
                notes: const [
                  'S = U0·(I1+I2+I3), U0 = 230 V. Kayıp değerleri tipik (EN 50464) — etiket değerini girin.',
                  'Dengesizlik: en büyük sapma / ortalama akım.',
                ],
              );
            },
          ),
      ],
    );
  }
}

class CompensationPage extends StatefulWidget {
  const CompensationPage({super.key});
  @override
  State<CompensationPage> createState() => _CompensationPageState();
}

class _CompensationPageState extends State<CompensationPage> {
  final _p = TextEditingController(text: '100');
  final _c1 = TextEditingController(text: '0,75');
  final _c2 = TextEditingController(text: '0,99');
  final _ea = TextEditingController(text: '10000');
  final _ei = TextEditingController(text: '2500');
  final _ec = TextEditingController(text: '300');
  final _iL = TextEditingController(text: '20');
  final _cL = TextEditingController(text: '15');
  final _qn = TextEditingController(text: '25');
  final _un = TextEditingController(text: '440');
  final _u = TextEditingController(text: '400');
  void _refresh([_]) => setState(() {});

  @override
  Widget build(BuildContext context) {
    final q = tryCalc(() => compensationKvar(pKw: req(_p, 'P'), cos1: req(_c1, 'cosφ1'), cos2: req(_c2, 'cosφ2')));
    final rr = tryCalc(
      () => reactiveRatios(
        activeKwh: req(_ea, 'Aktif'),
        inductiveKvarh: req(_ei, 'Endüktif'),
        capacitiveKvarh: req(_ec, 'Kapasitif'),
        inductiveLimit: opt(_iL) ?? 20,
        capacitiveLimit: opt(_cL) ?? 15,
      ),
    );
    final cu = tryCalc(() => capacitorAtVoltage(qnKvar: req(_qn, 'Qn'), unV: req(_un, 'Un'), uV: req(_u, 'U')));
    return CalcPageFrame(
      title: 'Kompanzasyon',
      subtitle: 'Qc = P·(tanφ1 − tanφ2)',
      children: [
        const SectionTitle('Gerekli kondansatör gücü'),
        FieldRow([
          NumField(label: 'Aktif güç P', suffix: 'kW', controller: _p, onChanged: _refresh),
          NumField(label: 'Mevcut cosφ1', controller: _c1, onChanged: _refresh),
          NumField(label: 'Hedef cosφ2', controller: _c2, onChanged: _refresh),
        ]),
        if (q.error != null)
          ErrorBox(q.error!)
        else
          ResultPanel(
            title: 'KONDANSATÖR',
            lines: [ResultLine('Gerekli güç Qc', fmt(q.value, 1), unit: 'kVAr', highlight: true)],
          ),
        const SectionTitle('Fatura / sayaç reaktif oranları'),
        FieldRow([
          NumField(label: 'Aktif', suffix: 'kWh', controller: _ea, onChanged: _refresh),
          NumField(label: 'Endüktif', suffix: 'kVArh', controller: _ei, onChanged: _refresh),
          NumField(label: 'Kapasitif', suffix: 'kVArh', controller: _ec, onChanged: _refresh),
        ]),
        FieldRow([
          NumField(label: 'Endüktif sınır', suffix: '%', controller: _iL, onChanged: _refresh),
          NumField(label: 'Kapasitif sınır', suffix: '%', controller: _cL, onChanged: _refresh),
        ]),
        if (rr.error != null)
          ErrorBox(rr.error!)
        else
          Builder(
            builder: (_) {
              final v = rr.value!;
              return ResultPanel(
                title: 'REAKTİF ORANLAR',
                lines: [
                  ResultLine(
                    'Endüktif oran',
                    '%${fmt(v.inductivePercent, 1)}',
                    highlight: true,
                    color: v.inductiveOk ? null : AppColors.red,
                  ),
                  ResultLine(
                    'Kapasitif oran',
                    '%${fmt(v.capacitivePercent, 1)}',
                    color: v.capacitiveOk ? AppColors.lime : AppColors.red,
                  ),
                  ResultLine(
                    'Endüktif durum',
                    v.inductiveOk ? 'Sınır içinde' : 'CEZA RİSKİ',
                    color: v.inductiveOk ? AppColors.lime : AppColors.red,
                  ),
                  ResultLine(
                    'Kapasitif durum',
                    v.capacitiveOk ? 'Sınır içinde' : 'CEZA RİSKİ',
                    color: v.capacitiveOk ? AppColors.lime : AppColors.red,
                  ),
                  ResultLine('Ortalama cosφ', fmt(v.cosPhi, 3)),
                ],
                notes: const ['Sınır yüzdeleri abone grubuna göre değişir; güncel EPDK düzenlemesini kontrol edin.'],
              );
            },
          ),
        const SectionTitle('Kondansatörün farklı gerilimdeki gücü'),
        FieldRow([
          NumField(label: 'Etiket Qn', suffix: 'kVAr', controller: _qn, onChanged: _refresh),
          NumField(label: 'Etiket Un', suffix: 'V', controller: _un, onChanged: _refresh),
          NumField(label: 'Şebeke U', suffix: 'V', controller: _u, onChanged: _refresh),
        ]),
        if (cu.error != null)
          ErrorBox(cu.error!)
        else
          ResultPanel(
            title: 'GERÇEK GÜÇ',
            lines: [ResultLine('Şebekedeki güç', fmt(cu.value, 2), unit: 'kVAr', highlight: true)],
            notes: const ['Q = Qn·(U/Un)²'],
          ),
      ],
    );
  }
}
