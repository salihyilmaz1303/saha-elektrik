import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../core/ui/theme.dart';
import '../cad/drawing_repository.dart';
import '../cad/drawing_sheets.dart' show withProgress;
import '../cad/dwg_converter.dart';
import 'mesh_files.dart';
import 'scene3d.dart';
import 'scene_payload.dart';
import 'scene_reader.dart';

/// Dosyayı 3B görüntüleyicide açar. Koordinat gerekmez; yüksekliği olmayan
/// çizim düz plan olarak görünür. Okunamazsa hata fırlatır; okunursa sayfa
/// açılmadan [onReady] çağrılır.
Future<void> openViewer3d(
  BuildContext context, {
  required String file,
  required String title,
  Set<String> hidden = const {},
  Future<Object?> Function()? onReady,
}) async {
  final nav = Navigator.of(context, rootNavigator: true);
  final template = await rootBundle.loadString('assets/viewer3d.html');
  if (!context.mounted) return;
  final page = await withProgress(context, '3B görünüm hazırlanıyor', () => _prepare(file, title, hidden, template));
  await onReady?.call();
  await nav.push(
    MaterialPageRoute<void>(
      builder: (_) => Viewer3dPage(title: title, page: page),
    ),
  );
}

/// İşteki çizimi açar: özgün dosyadan (yükseklikler oradadır).
Future<void> openDrawing3d(BuildContext context, Drawing d) async {
  final src = d.sourcePath;
  final file = src != null && await File(src).exists() ? src : d.path;
  if (!context.mounted) return;
  await openViewer3d(context, file: file, title: d.name, hidden: d.hiddenLayers);
}

Future<String> _prepare(String file, String title, Set<String> hidden, String template) async {
  final dir = Directory(p.join((await getTemporaryDirectory()).path, 'view3d'));
  await dir.create(recursive: true);
  var path = file;
  if (p.extension(file).toLowerCase() == '.dwg') {
    path = await DwgConverter.read(file, p.join(dir.path, 'cizim'), threeD: true);
  }
  final ext = p.extension(path).toLowerCase();
  final out = p.join(dir.path, 'gorunum.html');
  await Isolate.run(() {
    final scene = readSceneFile(File(path).readAsBytesSync(), ext);
    File(out).writeAsStringSync(buildViewerHtml(template, scene, title: title, hidden: hidden));
  });
  return out;
}

/// Dosya türüne göre 3B sahne.
Scene3D readSceneFile(Uint8List bytes, String ext) => switch (ext) {
  '.stl' => readStl(bytes),
  '.obj' => readObj(bytes),
  '.dxf' || '.sdw' => readScene(bytes),
  _ => sceneFromDrawing(readCadBytes(bytes, ext)),
};

class Viewer3dPage extends StatefulWidget {
  const Viewer3dPage({super.key, required this.title, required this.page});
  final String title;

  /// Hazırlanmış görüntüleyici sayfası (telefondaki dosya).
  final String page;

  @override
  State<Viewer3dPage> createState() => _Viewer3dPageState();
}

class _Viewer3dPageState extends State<Viewer3dPage> {
  bool _ready = false;
  String? _error;
  late final WebViewController _web = WebViewController()
    ..setJavaScriptMode(JavaScriptMode.unrestricted)
    ..setBackgroundColor(AppColors.bg)
    ..setNavigationDelegate(
      NavigationDelegate(
        onPageFinished: (_) {
          if (mounted) setState(() => _ready = true);
        },
        onWebResourceError: (e) {
          if (mounted) setState(() => _error = e.description);
        },
        // Sayfa kendi içinde kalır.
        onNavigationRequest: (r) =>
            r.url.startsWith('file://') ? NavigationDecision.navigate : NavigationDecision.prevent,
      ),
    )
    ..loadFile(widget.page);

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: AppColors.bg,
    appBar: AppBar(
      title: Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 18)),
    ),
    body: _error != null
        ? Center(child: Text('3B görünüm açılamadı: $_error', textAlign: TextAlign.center))
        : Stack(
            children: [
              WebViewWidget(
                controller: _web,
                gestureRecognizers: {Factory<OneSequenceGestureRecognizer>(EagerGestureRecognizer.new)},
              ),
              if (!_ready) const Center(child: CircularProgressIndicator()),
            ],
          ),
  );
}
