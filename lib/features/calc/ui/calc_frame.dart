import 'package:material_ui/material_ui.dart';

import '../../../core/ui/theme.dart';

/// Hesap merkezi: açılan hesap sayfalarını kapatmak için.
class CalcHubScope extends InheritedWidget {
  const CalcHubScope({super.key, required this.close, required super.child});
  final VoidCallback close;
  static CalcHubScope? maybeOf(BuildContext c) => c.dependOnInheritedWidgetOfExactType<CalcHubScope>();
  @override
  bool updateShouldNotify(CalcHubScope old) => false;
}

/// Tüm hesap sayfalarının ortak çerçevesi.
class CalcPageFrame extends StatelessWidget {
  const CalcPageFrame({super.key, required this.title, required this.children, this.subtitle, this.actions});
  final String title;
  final String? subtitle;
  final List<Widget> children;
  final List<Widget>? actions;

  @override
  Widget build(BuildContext context) {
    final hub = CalcHubScope.maybeOf(context);
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () => hub != null ? hub.close() : Navigator.of(context).maybePop(),
        ),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title),
            if (subtitle != null)
              Text(
                subtitle!,
                style: const TextStyle(fontSize: 12, color: AppColors.textDim, fontWeight: FontWeight.w400),
              ),
          ],
        ),
        actions: actions,
      ),
      body: GestureDetector(
        onTap: () => FocusScope.of(context).unfocus(),
        child: ListView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 120),
          children: children,
        ),
      ),
    );
  }
}

/// Hesabı çalıştırır; hata olursa mesajı döndürür.
({T? value, String? error}) tryCalc<T>(T Function() f) {
  try {
    return (value: f(), error: null);
  } on FormatException catch (e) {
    return (value: null, error: e.message);
  } on ArgumentError catch (e) {
    return (value: null, error: '${e.message}');
  } catch (e) {
    return (value: null, error: 'Hesaplanamadı: $e');
  }
}
