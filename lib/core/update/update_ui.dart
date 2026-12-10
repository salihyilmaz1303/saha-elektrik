import 'package:material_ui/material_ui.dart';

import '../ui/format.dart';
import '../ui/theme.dart';
import 'update_service.dart';

/// Açılışta sessiz denetim: yeni sürüm varsa sorar, hata olursa susar.
Future<void> checkForUpdateOnStart(BuildContext context) async {
  try {
    final rel = await UpdateService.instance.check();
    if (rel != null && context.mounted) await showUpdateDialog(context, rel);
  } catch (_) {}
}

/// Elle denetim (Hakkında penceresinden): sonucu her durumda bildirir.
Future<void> checkForUpdateManually(BuildContext context) async {
  final messenger = ScaffoldMessenger.of(context);
  messenger.showSnackBar(const SnackBar(content: Text('Güncelleme denetleniyor…'), duration: Duration(seconds: 1)));
  try {
    final rel = await UpdateService.instance.check();
    if (!context.mounted) return;
    if (rel == null) {
      messenger.showSnackBar(const SnackBar(content: Text('Uygulama güncel.')));
    } else {
      await showUpdateDialog(context, rel);
    }
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text('Denetlenemedi: $e')));
  }
}

Future<void> showUpdateDialog(BuildContext context, ReleaseInfo rel) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _UpdateDialog(rel: rel),
  );
}

class _UpdateDialog extends StatefulWidget {
  const _UpdateDialog({required this.rel});
  final ReleaseInfo rel;
  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog> {
  bool _busy = false;
  double? _progress;
  String? _error;

  Future<void> _go() async {
    setState(() {
      _busy = true;
      _error = null;
      _progress = null;
    });
    try {
      final svc = UpdateService.instance;
      final file = await svc.download(widget.rel, onProgress: (v) {
        if (mounted) setState(() => _progress = v);
      });
      final err = await svc.install(file);
      if (!mounted) return;
      if (err != null) {
        setState(() {
          _busy = false;
          _error = 'Kurulum açılamadı: $err';
        });
      } else {
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = '$e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.rel;
    return AlertDialog(
      backgroundColor: AppColors.surface,
      title: const Row(
        children: [
          Icon(Icons.system_update_rounded, color: AppColors.cyan),
          SizedBox(width: 10),
          Text('Güncelleme var'),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(r.name, style: const TextStyle(fontWeight: FontWeight.w700)),
          if (r.apkSize != null)
            Text('${fmt(r.apkSize! / 1048576, 1)} MB', style: const TextStyle(color: AppColors.textDim)),
          const SizedBox(height: 12),
          if (_busy) ...[
            LinearProgressIndicator(value: _progress, minHeight: 6, borderRadius: BorderRadius.circular(3)),
            const SizedBox(height: 6),
            Text(
              _progress == null ? 'İndiriliyor…' : 'İndiriliyor… %${(_progress! * 100).round()}',
              style: const TextStyle(color: AppColors.textDim, fontSize: 12.5),
            ),
          ] else
            const Text(
              'İndirip kurulum ekranını açar. Verileriniz (işler, notlar, noktalar) korunur. '
              'İlk seferde Android "bu kaynaktan yüklemeye izin ver" diye sorabilir.',
              style: TextStyle(color: AppColors.textDim, fontSize: 13),
            ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(_error!, style: const TextStyle(color: AppColors.red, fontSize: 12.5)),
          ],
        ],
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Sonra')),
        FilledButton.icon(
          onPressed: _busy ? null : _go,
          icon: const Icon(Icons.download_rounded),
          label: Text(_error == null ? 'Güncelle' : 'Tekrar dene'),
        ),
      ],
    );
  }
}

/// Sürüm bilgisi ve elle güncelleme denetimi.
Future<void> showAboutSheet(BuildContext context) async {
  final build = await UpdateService.instance.currentBuild();
  if (!context.mounted) return;
  await showModalBottomSheet<void>(
    context: context,
    backgroundColor: AppColors.surface,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Saha Elektrik', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
            Text('Sürüm v1.0.$build', style: const TextStyle(color: AppColors.textDim)),
            const SizedBox(height: 16),
            FilledButton.icon(
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              onPressed: () {
                Navigator.pop(ctx);
                checkForUpdateManually(context);
              },
              icon: const Icon(Icons.system_update_rounded),
              label: const Text('Güncellemeleri denetle'),
            ),
          ],
        ),
      ),
    ),
  );
}
