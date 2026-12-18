import 'dart:io';

import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/ui/app_nav.dart';
import '../../core/ui/format.dart';
import '../../core/ui/theme.dart';
import '../../core/ui/widgets.dart';
import '../cad/drawing_repository.dart';
import '../cad/drawing_sheets.dart';
import 'models.dart';
import 'project_form_page.dart';
import 'project_repository.dart';
import 'projects_page.dart' show StatusPill;

class ProjectDetailPage extends StatefulWidget {
  const ProjectDetailPage({super.key, required this.projectId});
  final int projectId;
  @override
  State<ProjectDetailPage> createState() => _ProjectDetailPageState();
}

class _ProjectDetailPageState extends State<ProjectDetailPage> with SingleTickerProviderStateMixin {
  final repo = ProjectRepository.instance;
  late final TabController _tabs = TabController(length: 4, vsync: this);
  Project? _p;
  List<Note> _notes = [];
  List<Photo> _photos = [];
  List<Drawing> _drawings = [];

  @override
  void initState() {
    super.initState();
    repo.revision.addListener(_load);
    DrawingRepository.instance.revision.addListener(_load);
    _tabs.addListener(() => setState(() {}));
    _load();
  }

  @override
  void dispose() {
    repo.revision.removeListener(_load);
    DrawingRepository.instance.revision.removeListener(_load);
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final p = await repo.get(widget.projectId);
    final n = await repo.listNotes(widget.projectId);
    final ph = await repo.listPhotos(widget.projectId);
    final dr = await DrawingRepository.instance.list(widget.projectId);
    if (!mounted) return;
    setState(() {
      _p = p;
      _notes = n;
      _photos = ph;
      _drawings = dr;
    });
  }

  Future<void> _editNote([Note? note]) async {
    final c = TextEditingController(text: note?.text ?? '');
    final text = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      showDragHandle: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, MediaQuery.of(ctx).viewInsets.bottom + 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(note == null ? 'Yeni not' : 'Notu düzenle', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            const SizedBox(height: 12),
            TextField(
              controller: c,
              autofocus: true,
              minLines: 4,
              maxLines: 12,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(hintText: 'Bugün ne yapıldı, ne eksik, kime ne söylendi…'),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: () => Navigator.pop(ctx, c.text.trim()),
              icon: const Icon(Icons.check),
              label: const Text('Kaydet'),
            ),
          ],
        ),
      ),
    );
    if (text == null || text.isEmpty) return;
    if (note == null) {
      await repo.saveNote(Note(projectId: widget.projectId, text: text));
    } else {
      note.text = text;
      await repo.saveNote(note);
    }
  }

  Future<void> _addPhoto(ImageSource src) async {
    final picker = ImagePicker();
    if (src == ImageSource.gallery) {
      final files = await picker.pickMultiImage(imageQuality: 85, maxWidth: 2560);
      for (final f in files) {
        await repo.addPhoto(widget.projectId, f.path);
      }
    } else {
      final f = await picker.pickImage(source: src, imageQuality: 85, maxWidth: 2560);
      if (f != null) await repo.addPhoto(widget.projectId, f.path);
    }
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('İş silinsin mi?'),
        content: const Text('Tüm notlar ve fotoğraflar da silinir. Bu işlem geri alınamaz.'),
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
      await repo.delete(widget.projectId);
      if (mounted) Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = _p;
    if (p == null) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    return Scaffold(
      appBar: AppBar(
        title: Text(p.name, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: 'Haritada aç',
            icon: const Icon(Icons.map_outlined),
            onPressed: () => AppNav.showProjectOnMap(widget.projectId),
          ),
          IconButton(
            tooltip: 'Düzenle',
            icon: const Icon(Icons.edit_outlined),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ProjectFormPage(project: p))),
          ),
          IconButton(tooltip: 'Sil', icon: const Icon(Icons.delete_outline), onPressed: _delete),
        ],
        bottom: TabBar(
          controller: _tabs,
          indicatorColor: AppColors.cyan,
          labelColor: AppColors.cyan,
          unselectedLabelColor: AppColors.textDim,
          tabs: [
            Tab(text: 'Notlar (${_notes.length})'),
            Tab(text: 'Fotoğraf (${_photos.length})'),
            Tab(text: 'Çizim (${_drawings.length})'),
            const Tab(text: 'Bilgi'),
          ],
        ),
      ),
      floatingActionButton: switch (_tabs.index) {
        0 => FloatingActionButton.extended(onPressed: () => _editNote(), icon: const Icon(Icons.add), label: const Text('Not')),
        1 => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            FloatingActionButton.small(
              heroTag: 'gal',
              onPressed: () => _addPhoto(ImageSource.gallery),
              child: const Icon(Icons.photo_library_outlined),
            ),
            const SizedBox(width: 10),
            FloatingActionButton.extended(
              heroTag: 'cam',
              onPressed: () => _addPhoto(ImageSource.camera),
              icon: const Icon(Icons.photo_camera_outlined),
              label: const Text('Çek'),
            ),
          ],
        ),
        2 => FloatingActionButton.extended(
          heroTag: 'dwg',
          onPressed: () => importDrawingFlow(context, projectId: widget.projectId),
          icon: const Icon(Icons.upload_file_rounded),
          label: const Text('Çizim ekle'),
        ),
        _ => null,
      },
      body: TabBarView(
        controller: _tabs,
        children: [_notesView(), _photosView(), _drawingsView(), _infoView(p)],
      ),
    );
  }

  Widget _notesView() {
    if (_notes.isEmpty) {
      return const Center(
        child: Text('Henüz not yok', style: TextStyle(color: AppColors.textDim)),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
      itemCount: _notes.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (_, i) {
        final n = _notes[i];
        final calc = n.kind == 'hesap';
        return Dismissible(
          key: ValueKey(n.id),
          direction: DismissDirection.endToStart,
          background: Container(
            alignment: Alignment.centerRight,
            padding: const EdgeInsets.only(right: 20),
            decoration: BoxDecoration(color: AppColors.red.withValues(alpha: 0.2), borderRadius: BorderRadius.circular(20)),
            child: const Icon(Icons.delete_outline, color: AppColors.red),
          ),
          onDismissed: (_) => repo.deleteNote(n),
          child: GlowCard(
            onTap: () => _editNote(n),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      calc ? Icons.calculate_outlined : Icons.sticky_note_2_outlined,
                      size: 16,
                      color: calc ? AppColors.violet : AppColors.cyan,
                    ),
                    const SizedBox(width: 6),
                    Text(fmtDateTime(n.createdAt), style: const TextStyle(color: AppColors.textDim, fontSize: 12)),
                  ],
                ),
                const SizedBox(height: 8),
                SelectableText(n.text, style: TextStyle(fontFamily: calc ? 'monospace' : null, height: 1.35)),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _photosView() {
    if (_photos.isEmpty) {
      return const Center(
        child: Text('Henüz fotoğraf yok', style: TextStyle(color: AppColors.textDim)),
      );
    }
    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 100),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, mainAxisSpacing: 6, crossAxisSpacing: 6),
      itemCount: _photos.length,
      itemBuilder: (_, i) {
        final ph = _photos[i];
        return GestureDetector(
          onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => _PhotoViewer(photo: ph))),
          child: Hero(
            tag: 'photo-${ph.id}',
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Image.file(File(ph.path), fit: BoxFit.cover, cacheWidth: 400, gaplessPlayback: true),
            ),
          ),
        );
      },
    );
  }

  Widget _drawingsView() {
    if (_drawings.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(32),
          child: Text(
            'Henüz çizim yok.\nDWG, DXF, NetCAD NCZ çizimi ya da NCN nokta dosyası ekleyin; haritada gerçek konumunda görünür. '
            'WhatsApp veya Dosyalar\'dan "Birlikte aç → Saha Elektrik" ile de gelebilir.',
            textAlign: TextAlign.center,
            style: TextStyle(color: AppColors.textDim, height: 1.4),
          ),
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 100),
      children: [for (final d in _drawings) DrawingTile(drawing: d)],
    );
  }

  Widget _infoView(Project p) {
    Widget row(String k, String v) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 130,
            child: Text(k, style: const TextStyle(color: AppColors.textDim)),
          ),
          Expanded(child: Text(v.isEmpty ? '—' : v)),
        ],
      ),
    );
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        GlowCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Align(alignment: Alignment.centerLeft, child: StatusPill(p.status)),
              const SizedBox(height: 8),
              row('İş no', p.code),
              row('İşveren', p.client),
              row('Yer', p.location),
              row('Başlangıç', fmtDate(p.startDate)),
              row('Bitiş', fmtDate(p.endDate)),
              row('Koordinat', p.tmZone == null ? '' : 'ITRF96 3° TM, DOM ${p.tmZone}'),
              row('Oluşturma', fmtDateTime(p.createdAt)),
              row('Son değişiklik', fmtDateTime(p.updatedAt)),
            ],
          ),
        ),
        if (p.description.isNotEmpty) ...[const SectionTitle('Açıklama'), GlowCard(child: SelectableText(p.description))],
      ],
    );
  }
}

class _PhotoViewer extends StatelessWidget {
  const _PhotoViewer({required this.photo});
  final Photo photo;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        title: Text(fmtDateTime(photo.createdAt), style: const TextStyle(fontSize: 16)),
        actions: [
          IconButton(
            icon: const Icon(Icons.delete_outline),
            onPressed: () async {
              await ProjectRepository.instance.deletePhoto(photo);
              if (context.mounted) Navigator.pop(context);
            },
          ),
        ],
      ),
      body: Center(
        child: Hero(
          tag: 'photo-${photo.id}',
          child: InteractiveViewer(maxScale: 6, child: Image.file(File(photo.path))),
        ),
      ),
    );
  }
}
