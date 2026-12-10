import 'package:material_ui/material_ui.dart';

import '../../../core/ui/format.dart';
import '../../../core/ui/theme.dart';
import '../../../core/ui/widgets.dart';
import '../data/pole_repository.dart';
import '../data/poles.dart';

/// Düzenlenebilir direk kataloğu.
class PoleCatalogPage extends StatelessWidget {
  const PoleCatalogPage({super.key});

  @override
  Widget build(BuildContext context) {
    final repo = PoleRepository.instance;
    return Scaffold(
      appBar: AppBar(title: const Text('Direk kataloğu')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const PoleEditPage())),
        icon: const Icon(Icons.add),
        label: const Text('Direk ekle'),
      ),
      body: ValueListenableBuilder<List<Pole>>(
        valueListenable: repo.poles,
        builder: (context, poles, _) => ListView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 100),
          children: [
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: Text(
                'Örnek kayıtlar yalnızca başlangıç içindir. Kullandığınız direklerin anma tepe kuvveti, boyu ve '
                'rüzgar alanını (TEDAŞ tip projesi / üretici kataloğu) girin.',
                style: TextStyle(color: AppColors.amber, fontSize: 12.5),
              ),
            ),
            for (final f in PoleFamily.values)
              if (poles.any((p) => p.family == f)) ...[
                SectionTitle(f.label),
                for (final p in poles.where((p) => p.family == f))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: GlowCard(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => PoleEditPage(pole: p))),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(p.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                                Text(
                                  'H ${fmt(p.heightM, 1)} m · A ${fmt(p.windAreaM2, 2)} m² · c ${fmt(p.dragCoeff, 1)}'
                                  '${p.isSample ? ' · örnek' : ''}',
                                  style: const TextStyle(color: AppColors.textDim, fontSize: 12),
                                ),
                              ],
                            ),
                          ),
                          Text(
                            '${fmt(p.nominalForceDaN, 0)} daN',
                            style: const TextStyle(color: AppColors.cyan, fontWeight: FontWeight.w700),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
          ],
        ),
      ),
    );
  }
}

class PoleEditPage extends StatefulWidget {
  const PoleEditPage({super.key, this.pole});
  final Pole? pole;
  @override
  State<PoleEditPage> createState() => _PoleEditPageState();
}

class _PoleEditPageState extends State<PoleEditPage> {
  late PoleFamily _family = widget.pole?.family ?? PoleFamily.kaynakli;
  late final _name = TextEditingController(text: widget.pole?.name ?? '');
  late final _h = TextEditingController(text: widget.pole == null ? '' : fmt(widget.pole!.heightM, 1));
  late final _f = TextEditingController(text: widget.pole?.nominalForceDaN.toStringAsFixed(0) ?? '');
  late final _a = TextEditingController(text: widget.pole == null ? '' : fmt(widget.pole!.windAreaM2, 2));
  late final _c = TextEditingController(text: fmt(widget.pole?.dragCoeff ?? _family.defaultDragCoeff, 1));
  late final _note = TextEditingController(text: widget.pole?.isSample == true ? '' : widget.pole?.note ?? '');

  Future<void> _save() async {
    final h = parseNum(_h.text), f = parseNum(_f.text);
    if (_name.text.trim().isEmpty || h == null || f == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Ad, boy ve tepe kuvveti gerekli')));
      return;
    }
    await PoleRepository.instance.save(
      Pole(
        id: widget.pole?.id,
        family: _family,
        name: _name.text.trim(),
        heightM: h,
        nominalForceDaN: f,
        windAreaM2: parseNum(_a.text) ?? h * 0.09,
        dragCoeff: parseNum(_c.text) ?? _family.defaultDragCoeff,
        note: _note.text.trim(),
      ),
    );
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.pole == null ? 'Yeni direk' : 'Direği düzenle'),
        actions: [
          if (widget.pole != null)
            IconButton(
              icon: const Icon(Icons.delete_outline),
              onPressed: () async {
                await PoleRepository.instance.delete(widget.pole!);
                if (context.mounted) Navigator.pop(context);
              },
            ),
          IconButton(icon: const Icon(Icons.check), onPressed: _save),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          DropdownButtonFormField<PoleFamily>(
            isExpanded: true,
            initialValue: _family,
            decoration: const InputDecoration(labelText: 'Direk tipi'),
            items: [for (final f in PoleFamily.values) DropdownMenuItem(value: f, child: Text(f.label))],
            onChanged: (v) => setState(() => _family = v ?? _family),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _name,
            decoration: const InputDecoration(labelText: 'Ad / tip kodu (ör. 12 m K-1500)'),
          ),
          const SizedBox(height: 12),
          FieldRow([
            NumField(label: 'Toprak üstü boy', suffix: 'm', controller: _h),
            NumField(label: 'Anma tepe kuvveti', suffix: 'daN', controller: _f),
          ]),
          FieldRow([
            NumField(label: 'Rüzgar alanı (net)', suffix: 'm²', controller: _a),
            NumField(label: 'Şekil katsayısı c', controller: _c, helper: 'Kafes 2,8 · boru/beton 0,7'),
          ]),
          TextField(
            controller: _note,
            decoration: const InputDecoration(labelText: 'Not'),
          ),
        ],
      ),
    );
  }
}
