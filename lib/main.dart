import 'package:flutter/services.dart';
import 'package:flutter_displaymode/flutter_displaymode.dart';
import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'core/db/app_database.dart';
import 'core/ui/widgets.dart';
import 'features/calc/data/pole_repository.dart';
import 'features/map/point_repository.dart';
import 'features/projects/project_repository.dart';
import 'features/projects/save_to_project.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Tam ekran (kenardan kenara) ve dikey kullanım.
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);

  // Ekranın desteklediği en yüksek yenileme hızı (S25 FE: 120 Hz).
  try {
    await FlutterDisplayMode.setHighRefreshRate();
  } catch (_) {}

  // Veritabanı ve direk kataloğu açılışta belleğe alınır.
  await AppDatabase.instance.open();
  await PoleRepository.instance.load();
  await PointRepository.instance.load();
  // İş silinince noktaları da silinir (veritabanında bağlı); listeyi tazele.
  ProjectRepository.instance.revision.addListener(PointRepository.instance.load);

  ResultPanel.saveHandler = saveResultToProject;

  runApp(const SahaApp());
}
