import 'package:material_ui/material_ui.dart';

import '../../core/ui/format.dart';
import 'models.dart';
import 'project_repository.dart';

/// Yeni iş / iş düzenleme formu. Kaydedince proje id'si ile döner.
class ProjectFormPage extends StatefulWidget {
  const ProjectFormPage({super.key, this.project});
  final Project? project;
  @override
  State<ProjectFormPage> createState() => _ProjectFormPageState();
}

class _ProjectFormPageState extends State<ProjectFormPage> {
  late final Project p = widget.project ?? Project(name: '');
  late final _name = TextEditingController(text: p.name);
  late final _code = TextEditingController(text: p.code);
  late final _client = TextEditingController(text: p.client);
  late final _location = TextEditingController(text: p.location);
  late final _desc = TextEditingController(text: p.description);
  late ProjectStatus _status = p.status;
  late DateTime? _start = p.startDate ?? (widget.project == null ? DateTime.now() : null);
  late DateTime? _end = p.endDate;
  late int? _zone = p.tmZone;

  Future<void> _pickDate(bool start) async {
    final initial = (start ? _start : _end) ?? DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (d != null) setState(() => start ? _start = d : _end = d);
  }

  Future<void> _save() async {
    if (_name.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('İş adı gerekli')));
      return;
    }
    p
      ..name = _name.text.trim()
      ..code = _code.text.trim()
      ..client = _client.text.trim()
      ..location = _location.text.trim()
      ..description = _desc.text.trim()
      ..status = _status
      ..startDate = _start
      ..endDate = _end
      ..tmZone = _zone;
    final id = await ProjectRepository.instance.save(p);
    if (mounted) Navigator.of(context).pop(id);
  }

  @override
  Widget build(BuildContext context) {
    Widget gap() => const SizedBox(height: 12);
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.project == null ? 'Yeni iş' : 'İşi düzenle'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: FilledButton.icon(onPressed: _save, icon: const Icon(Icons.check), label: const Text('Kaydet')),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
        children: [
          TextField(
            controller: _name,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'İş adı *'),
          ),
          gap(),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _code,
                  decoration: const InputDecoration(labelText: 'İş / proje no'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: _client,
                  decoration: const InputDecoration(labelText: 'İşveren'),
                ),
              ),
            ],
          ),
          gap(),
          TextField(
            controller: _location,
            decoration: const InputDecoration(labelText: 'Yer (il / ilçe / mahalle)'),
          ),
          gap(),
          SegmentedButton<ProjectStatus>(
            segments: [for (final s in ProjectStatus.values) ButtonSegment(value: s, label: Text(s.label))],
            selected: {_status},
            showSelectedIcon: false,
            onSelectionChanged: (v) => setState(() => _status = v.first),
          ),
          gap(),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _pickDate(true),
                  icon: const Icon(Icons.event),
                  label: Text('Başlangıç: ${fmtDate(_start)}'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _pickDate(false),
                  icon: const Icon(Icons.event_available),
                  label: Text('Bitiş: ${fmtDate(_end)}'),
                ),
              ),
            ],
          ),
          gap(),
          DropdownButtonFormField<int?>(
            isExpanded: true,
            initialValue: _zone,
            decoration: const InputDecoration(labelText: 'Koordinat sistemi (ITRF96 3° dilim)'),
            items: [
              const DropdownMenuItem(value: null, child: Text('Belirtilmedi')),
              for (final z in [27, 30, 33, 36, 39, 42, 45])
                DropdownMenuItem(value: z, child: Text('ITRF96 / 3° TM, DOM $z')),
            ],
            onChanged: (v) => setState(() => _zone = v),
          ),
          gap(),
          TextField(
            controller: _desc,
            minLines: 3,
            maxLines: 8,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'Açıklama', alignLabelWithHint: true),
          ),
        ],
      ),
    );
  }
}
