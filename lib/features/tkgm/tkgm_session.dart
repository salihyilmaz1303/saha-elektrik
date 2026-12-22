import 'dart:async';
import 'dart:convert';

import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../core/ui/theme.dart';

/// TKGM Parsel Sorgu oturumu.
///
/// 22.12.2026'dan beri Parsel Sorgu e-Devlet girişi istiyor; servis
/// (megsiswebapi.v8.1) girişten sonra sitenin verdiği erişim anahtarıyla
/// (Bearer) yanıt veriyor. Uygulama, sitenin kendisini bir WebView'da açar;
/// kullanıcı e-Devlet girişini o sayfada kendisi yapar. TC kimlik no ve
/// şifre e-Devlet'in sayfasına girilir, uygulama okumaz ve saklamaz.
///
/// Parsel sorguları aynı WebView'da, sitenin kendi sayfası içinden
/// (aynı köken, aynı oturum) `fetch` ile yapılır; sonuç JavaScript kanalıyla
/// gelir. Oturum (çerezler, yerel depo) WebView'da kalır, uygulama kapanıp
/// açılınca da sürer; süresi dolunca kullanıcıdan yeniden giriş istenir.
class TkgmSession {
  TkgmSession._();
  static final TkgmSession instance = TkgmSession._();

  static const home = 'https://parselsorgu.tkgm.gov.tr/';
  static const api = 'https://cbsapi.tkgm.gov.tr/megsiswebapi.v8.1/api/';

  /// Oturum açık mı (sitede geçerli erişim anahtarı var).
  final ValueNotifier<bool> loggedIn = ValueNotifier(false);

  /// Giriş gerektiğinde (oturum yok/süresi doldu) true olur.
  final ValueNotifier<bool> needsLogin = ValueNotifier(false);

  WebViewController? _ctl;
  Completer<void>? _pageReady;
  int _seq = 0;
  final Map<int, Completer<({int status, String body})>> _pending = {};

  WebViewController get controller => _ctl ??= _create();

  WebViewController _create() {
    _pageReady = Completer<void>();
    final c = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(const Color(0xFFFFFFFF))
      ..addJavaScriptChannel('SahaTkgm', onMessageReceived: _onMessage)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageFinished: (url) {
            if (url.startsWith(home)) {
              final r = _pageReady;
              if (r != null && !r.isCompleted) r.complete();
              refreshState();
            }
          },
        ),
      )
      ..loadRequest(Uri.parse(home));
    return c;
  }

  void _onMessage(JavaScriptMessage m) {
    try {
      final j = jsonDecode(m.message) as Map<String, dynamic>;
      final id = j['id'] as int;
      _pending.remove(id)?.complete((status: (j['status'] as num).toInt(), body: '${j['body'] ?? ''}'));
    } catch (e) {
      debugPrint('TKGM kanal iletisi okunamadı: $e');
    }
  }

  /// Sitede geçerli anahtar var mı, bakar.
  Future<bool> refreshState() async {
    final c = _ctl;
    if (c == null) return false;
    try {
      final r = await c.runJavaScriptReturningResult(
        "(function(){var t=localStorage.getItem('accessToken');"
        "var e=Date.parse(localStorage.getItem('accessTokenExpiration')||'');"
        "return (t&&t.length>20&&(isNaN(e)||e>Date.now()+30000))?'1':'0';})()",
      );
      final ok = '$r'.contains('1');
      loggedIn.value = ok;
      if (ok) needsLogin.value = false;
      return ok;
    } catch (_) {
      return false;
    }
  }

  /// Sayfa yüklenene kadar bekler (en çok 25 sn).
  Future<void> _ensurePage() async {
    controller;
    await _pageReady!.future.timeout(const Duration(seconds: 25), onTimeout: () {});
  }

  /// `parsel/{enlem}/{boylam}/` sorgusu. Döner: HTTP durumu ve gövde.
  /// Oturum yoksa status 401.
  Future<({int status, String body})> queryPoint(LatLng at) async {
    await _ensurePage();
    if (!await refreshState()) {
      // Site anahtarı kendisi yenilemiş olabilir: sayfayı bir kez yenile.
      _pageReady = Completer<void>();
      await controller.reload();
      await _ensurePage();
      if (!await refreshState()) {
        needsLogin.value = true;
        return (status: 401, body: '');
      }
    }
    final id = ++_seq;
    final done = Completer<({int status, String body})>();
    _pending[id] = done;
    final url = '${api}parsel/${at.latitude.toStringAsFixed(6)}/${at.longitude.toStringAsFixed(6)}/';
    await controller.runJavaScript(
      "(function(){var t=localStorage.getItem('accessToken');"
      "fetch(${jsonEncode(url)},{headers:{'Authorization':'Bearer '+t,'Accept':'application/json'}})"
      ".then(function(r){return r.text().then(function(b){SahaTkgm.postMessage(JSON.stringify({id:$id,status:r.status,body:b}));});})"
      ".catch(function(e){SahaTkgm.postMessage(JSON.stringify({id:$id,status:0,body:String(e)}));});})();",
    );
    final r = await done.future.timeout(
      const Duration(seconds: 25),
      onTimeout: () {
        _pending.remove(id);
        return (status: 0, body: 'zaman aşımı');
      },
    );
    if (r.status == 401) {
      loggedIn.value = false;
      needsLogin.value = true;
    }
    return r;
  }

  /// Oturumu kapatır (sitedeki anahtar silinir).
  Future<void> logout() async {
    final c = _ctl;
    if (c == null) return;
    await c.runJavaScript("localStorage.removeItem('accessToken');localStorage.removeItem('accessTokenExpiration');");
    await WebViewCookieManager().clearCookies();
    loggedIn.value = false;
    _pageReady = Completer<void>();
    await c.loadRequest(Uri.parse(home));
  }
}

/// Küçük TKGM giriş penceresi: sitenin kendi sayfası. Giriş yapılınca
/// kendiliğinden kapanır.
Future<bool> showTkgmLogin(BuildContext context) async {
  final s = TkgmSession.instance;
  if (await s.refreshState()) return true;
  if (!context.mounted) return false;
  final ok = await Navigator.of(
    context,
    rootNavigator: true,
  ).push<bool>(MaterialPageRoute(fullscreenDialog: true, builder: (_) => const _LoginPage()));
  return ok ?? s.loggedIn.value;
}

class _LoginPage extends StatefulWidget {
  const _LoginPage();
  @override
  State<_LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<_LoginPage> {
  final _s = TkgmSession.instance;
  Timer? _poll;
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    // Giriş tamamlanınca (anahtar oluşunca) kapan.
    _poll = Timer.periodic(const Duration(seconds: 1), (_) async {
      if (_closing) return;
      if (await _s.refreshState() && mounted) {
        _closing = true;
        Navigator.of(context).pop(true);
      }
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: AppColors.bg,
    appBar: AppBar(
      title: const Text('TKGM girişi'),
      actions: [
        IconButton(tooltip: 'Yenile', icon: const Icon(Icons.refresh_rounded), onPressed: () => _s.controller.reload()),
      ],
      bottom: const PreferredSize(
        preferredSize: Size.fromHeight(34),
        child: Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 10),
          child: Text(
            'e-Devlet ile giriş yapın. Bilgileriniz yalnızca e-Devlet sayfasına girilir; uygulama okumaz, saklamaz.',
            style: TextStyle(fontSize: 11.5, color: AppColors.textDim),
          ),
        ),
      ),
    ),
    body: WebViewWidget(controller: _s.controller),
  );
}
