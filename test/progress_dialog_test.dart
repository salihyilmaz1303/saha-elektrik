import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saha_elektrik/features/cad/drawing_sheets.dart';

/// Uygulamadaki gibi: sekme içinde ayrı bir gezgin. Bekleme penceresi kök
/// gezginde açılır; iş bitince kapanmalı ve sekmenin sayfası yerinde kalmalı.
void main() {
  testWidgets('okuma penceresi sekme gezgininden açılınca da kapanır', (t) async {
    late BuildContext inner;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Navigator(
            onGenerateRoute: (_) => MaterialPageRoute(
              builder: (c) {
                inner = c;
                return const Text('harita');
              },
            ),
          ),
        ),
      ),
    );

    final done = withProgress(inner, 'DWG okunuyor', () async {
      await Future<void>.delayed(const Duration(seconds: 2));
      return 42;
    });
    await t.pump();
    expect(find.textContaining('DWG okunuyor'), findsOneWidget);
    await t.pump(const Duration(milliseconds: 1500));
    await t.pump(const Duration(seconds: 1));
    await t.pumpAndSettle();
    expect(await done, 42);
    expect(find.textContaining('DWG okunuyor'), findsNothing);
    expect(find.text('harita'), findsOneWidget);
  });

  testWidgets('hata olunca da pencere kapanır', (t) async {
    late BuildContext inner;
    await t.pumpWidget(
      MaterialApp(
        home: Navigator(
          onGenerateRoute: (_) => MaterialPageRoute(
            builder: (c) {
              inner = c;
              return const Text('harita');
            },
          ),
        ),
      ),
    );
    Object? err;
    withProgress<int>(inner, 'DWG okunuyor', () async => throw StateError('bozuk')).catchError((Object e) {
      err = e;
      return 0;
    });
    await t.pumpAndSettle();
    expect(err, isA<StateError>());
    expect(find.textContaining('okunuyor'), findsNothing);
    expect(find.text('harita'), findsOneWidget);
  });
}
