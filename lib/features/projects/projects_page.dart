import 'package:material_ui/material_ui.dart';

import '../../core/ui/format.dart';
import '../../core/ui/theme.dart';
import '../../core/update/update_ui.dart';
import '../../core/ui/widgets.dart';
import 'models.dart';
import 'project_detail_page.dart';
import 'project_form_page.dart';
import 'project_repository.dart';

class ProjectsPage extends StatefulWidget {
  const ProjectsPage({super.key});
  @override
  State<ProjectsPage> createState() => _ProjectsPageState();
}

class _ProjectsPageState extends State<ProjectsPage> {
  final repo = ProjectRepository.instance;
  List<Project> _all = [];
  bool _loading = true;
  String _query = '';
  ProjectStatus? _filter;

  @override
  void initState() {
    super.initState();
    repo.revision.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    repo.revision.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    final list = await repo.list();
    if (!mounted) return;
    setState(() {
      _all = list;
      _loading = false;
    });
  }

  List<Project> get _visible {
    final q = _query.toLowerCase();
    return _all.where((p) {
      if (_filter != null && p.status != _filter) return false;
      if (q.isEmpty) return true;
      return '${p.name} ${p.code} ${p.client} ${p.location}'.toLowerCase().contains(q);
    }).toList();
  }

  Future<void> _create() async {
    final id = await Navigator.of(context).push<int>(MaterialPageRoute(builder: (_) => const ProjectFormPage()));
    if (id != null && mounted) {
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => ProjectDetailPage(projectId: id)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = _visible;
    final active = _all.where((p) => p.status == ProjectStatus.aktif).length;
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _create,
        icon: const Icon(Icons.add),
        label: const Text('Yeni iş'),
      ),
      body: CustomScrollView(
        slivers: [
          SliverAppBar(
            pinned: true,
            expandedHeight: 120,
            backgroundColor: AppColors.bg,
            actions: [
              IconButton(
                tooltip: 'Sürüm ve güncelleme',
                icon: const Icon(Icons.info_outline_rounded),
                onPressed: () => showAboutSheet(context),
              ),
            ],
            flexibleSpace: FlexibleSpaceBar(
              titlePadding: const EdgeInsetsDirectional.only(start: 20, bottom: 14),
              title: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Projeler', style: TextStyle(fontWeight: FontWeight.w800)),
                  Text(
                    '${_all.length} iş · $active aktif',
                    style: const TextStyle(fontSize: 11, color: AppColors.textDim, fontWeight: FontWeight.w500),
                  ),
                ],
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Column(
                children: [
                  TextField(
                    decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'İş adı, kod, yer ara…'),
                    onChanged: (v) => setState(() => _query = v),
                  ),
                  const SizedBox(height: 10),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        ChoiceChip(
                          label: const Text('Tümü'),
                          selected: _filter == null,
                          onSelected: (_) => setState(() => _filter = null),
                        ),
                        for (final s in ProjectStatus.values) ...[
                          const SizedBox(width: 8),
                          ChoiceChip(
                            label: Text(s.label),
                            selected: _filter == s,
                            onSelected: (_) => setState(() => _filter = s),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (_loading)
            const SliverFillRemaining(child: Center(child: CircularProgressIndicator()))
          else if (items.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.folder_open_rounded, size: 64, color: AppColors.cyan.withValues(alpha: 0.5)),
                    const SizedBox(height: 12),
                    Text(
                      _all.isEmpty ? 'Henüz iş yok.\n"Yeni iş" ile başlayın.' : 'Sonuç yok',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: AppColors.textDim),
                    ),
                  ],
                ),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 100),
              sliver: SliverList.separated(
                itemCount: items.length,
                separatorBuilder: (_, _) => const SizedBox(height: 10),
                itemBuilder: (_, i) => _ProjectTile(project: items[i]),
              ),
            ),
        ],
      ),
    );
  }
}

Color statusColor(ProjectStatus s) => switch (s) {
  ProjectStatus.aktif => AppColors.cyan,
  ProjectStatus.beklemede => AppColors.amber,
  ProjectStatus.tamamlandi => AppColors.lime,
};

class StatusPill extends StatelessWidget {
  const StatusPill(this.status, {super.key});
  final ProjectStatus status;
  @override
  Widget build(BuildContext context) {
    final c = statusColor(status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: c.withValues(alpha: 0.5)),
      ),
      child: Text(
        status.label,
        style: TextStyle(color: c, fontSize: 11, fontWeight: FontWeight.w700),
      ),
    );
  }
}

class _ProjectTile extends StatelessWidget {
  const _ProjectTile({required this.project});
  final Project project;
  @override
  Widget build(BuildContext context) {
    final p = project;
    return GlowCard(
      onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ProjectDetailPage(projectId: p.id!))),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  p.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                ),
              ),
              StatusPill(p.status),
            ],
          ),
          if (p.code.isNotEmpty || p.location.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text([p.code, p.location].where((e) => e.isNotEmpty).join(' · '), style: const TextStyle(color: AppColors.textDim)),
          ],
          const SizedBox(height: 10),
          Row(
            children: [
              _Meta(Icons.sticky_note_2_outlined, '${p.noteCount}'),
              const SizedBox(width: 14),
              _Meta(Icons.photo_outlined, '${p.photoCount}'),
              const Spacer(),
              Text(fmtDate(p.updatedAt), style: const TextStyle(color: AppColors.textDim, fontSize: 12)),
            ],
          ),
        ],
      ),
    );
  }
}

class _Meta extends StatelessWidget {
  const _Meta(this.icon, this.text);
  final IconData icon;
  final String text;
  @override
  Widget build(BuildContext context) => Row(
    children: [
      Icon(icon, size: 16, color: AppColors.textDim),
      const SizedBox(width: 4),
      Text(text, style: const TextStyle(color: AppColors.textDim, fontSize: 13)),
    ],
  );
}
