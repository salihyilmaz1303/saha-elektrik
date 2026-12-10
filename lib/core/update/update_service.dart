import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:open_filex/open_filex.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// GitHub Releases üzerinden uygulama içi güncelleme.
///
/// CI her main birleştirmesinde `v1.0.<derleme no>` etiketli sürüm ve APK
/// yayınlar; APK'nın kendi derleme numarası (versionCode) da aynı sayıdır.
/// Depo gizliyse derlemede `--dart-define=UPDATE_TOKEN=…` ile salt-okunur
/// bir anahtar gömülür; depo açıksa anahtar gerekmez.
class UpdateService {
  UpdateService._();
  static final UpdateService instance = UpdateService._();

  static const repo = 'salihyilmaz1303/saha-elektrik';
  static const _token = String.fromEnvironment('UPDATE_TOKEN');

  Map<String, String> get _headers => {
    'Accept': 'application/vnd.github+json',
    'X-GitHub-Api-Version': '2022-11-28',
    'User-Agent': 'saha-elektrik-app',
    if (_token.isNotEmpty) 'Authorization': 'Bearer $_token',
  };

  Future<int> currentBuild() async => int.tryParse((await PackageInfo.fromPlatform()).buildNumber) ?? 0;

  /// En son sürümü getirir. Ağ/erişim sorununda [UpdateException] atar.
  Future<ReleaseInfo> latest() async {
    final r = await http
        .get(Uri.parse('https://api.github.com/repos/$repo/releases/latest'), headers: _headers)
        .timeout(const Duration(seconds: 12));
    if (r.statusCode == 404) {
      throw UpdateException(
        _token.isEmpty
            ? 'Sürüm bilgisine ulaşılamadı (depo gizli ve güncelleme anahtarı tanımlı değil).'
            : 'Henüz yayınlanmış sürüm yok.',
      );
    }
    if (r.statusCode == 401 || r.statusCode == 403) {
      throw UpdateException('GitHub erişimi reddedildi (${r.statusCode}). Güncelleme anahtarı geçersiz olabilir.');
    }
    if (r.statusCode != 200) throw UpdateException('GitHub yanıtı: ${r.statusCode}');
    return ReleaseInfo.fromJson(jsonDecode(r.body) as Map<String, dynamic>);
  }

  /// Daha yeni sürüm varsa döndürür, yoksa null.
  Future<ReleaseInfo?> check() async {
    final rel = await latest();
    final cur = await currentBuild();
    return rel.build > cur && rel.apkUrl != null ? rel : null;
  }

  /// APK'yı indirir. [onProgress] 0..1 (boyut bilinmiyorsa null).
  Future<File> download(ReleaseInfo rel, {void Function(double? progress)? onProgress}) async {
    final client = http.Client();
    try {
      final req = http.Request('GET', Uri.parse(rel.apkUrl!))
        ..headers.addAll({..._headers, 'Accept': 'application/octet-stream'});
      final res = await client.send(req);
      if (res.statusCode != 200) throw UpdateException('İndirme başarısız: ${res.statusCode}');
      final total = res.contentLength ?? rel.apkSize;
      final dir = await getTemporaryDirectory();
      final file = File(p.join(dir.path, 'SahaElektrik-${rel.build}.apk'));
      final sink = file.openWrite();
      var got = 0;
      await for (final chunk in res.stream) {
        sink.add(chunk);
        got += chunk.length;
        onProgress?.call(total != null && total > 0 ? got / total : null);
      }
      await sink.close();
      return file;
    } finally {
      client.close();
    }
  }

  /// Android kurulum ekranını açar. İlk seferde Android "bilinmeyen
  /// uygulamaları yükle" iznini ister.
  Future<String?> install(File apk) async {
    final r = await OpenFilex.open(apk.path, type: 'application/vnd.android.package-archive');
    return r.type == ResultType.done ? null : r.message;
  }
}

class UpdateException implements Exception {
  UpdateException(this.message);
  final String message;
  @override
  String toString() => message;
}

class ReleaseInfo {
  const ReleaseInfo({required this.tag, required this.build, required this.name, this.notes = '', this.apkUrl, this.apkSize});
  final String tag, name, notes;
  final int build;

  /// API adresi (gizli depoda da anahtarla indirilebilir).
  final String? apkUrl;
  final int? apkSize;

  /// "v1.0.12" → 12
  static int buildFromTag(String tag) {
    final m = RegExp(r'(\d+)\s*$').firstMatch(tag);
    return m == null ? 0 : int.parse(m.group(1)!);
  }

  factory ReleaseInfo.fromJson(Map<String, dynamic> j) {
    final tag = (j['tag_name'] as String?) ?? '';
    Map<String, dynamic>? apk;
    for (final a in (j['assets'] as List? ?? const [])) {
      final m = a as Map<String, dynamic>;
      if ((m['name'] as String? ?? '').toLowerCase().endsWith('.apk')) apk = m;
    }
    return ReleaseInfo(
      tag: tag,
      build: buildFromTag(tag),
      name: (j['name'] as String?) ?? tag,
      notes: (j['body'] as String?) ?? '',
      apkUrl: apk?['url'] as String?,
      apkSize: apk?['size'] as int?,
    );
  }
}
