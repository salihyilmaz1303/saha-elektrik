import 'package:material_ui/material_ui.dart';

import '../../core/ui/theme.dart';
import 'models.dart';
import 'project_repository.dart';

/// Hesap sonucunu seçilen işe not olarak ekler.
Future<void> saveResultToProject(BuildContext context, String text) async {
  final repo = ProjectRepository.instance;
  final projects = await repo.list();
  if (!context.mounted) return;
  if (projects.isEmpty) {
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Önce Projeler sekmesinden bir iş oluşturun.')));
    return;
  }
  final chosen = await showModalBottomSheet<Project>(
    context: context,
    backgroundColor: AppColors.surface,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text('Hangi işe eklensin?', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          ),
          for (final p in projects)
            ListTile(
              leading: const Icon(Icons.folder_outlined, color: AppColors.cyan),
              title: Text(p.name),
              subtitle: p.code.isEmpty ? null : Text(p.code),
              onTap: () => Navigator.pop(ctx, p),
            ),
        ],
      ),
    ),
  );
  if (chosen == null) return;
  await repo.saveNote(Note(projectId: chosen.id!, text: text.trim(), kind: 'hesap'));
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('"${chosen.name}" işine eklendi')));
  }
}
