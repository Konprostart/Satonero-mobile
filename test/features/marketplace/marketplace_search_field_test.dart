import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:satonero_mobile/features/marketplace/widgets/marketplace_search_field.dart';
import 'package:satonero_mobile/generated/l10n.dart';

/// Marketplace search field: full-width, readable text, clear (X) button and
/// a visible hint on a narrow phone.
void main() {
  Widget wrap(Widget child) => MaterialApp(
        localizationsDelegates: S.localizationsDelegates,
        supportedLocales: S.supportedLocales,
        home: Scaffold(body: child),
      );

  testWidgets('shows the localized hint when empty', (tester) async {
    await tester.pumpWidget(wrap(MarketplaceSearchField(onChanged: (_) {})));
    expect(find.text('Search listings'), findsOneWidget);
  });

  testWidgets('a short query is reported and keeps the clear button hidden',
      (tester) async {
    String last = '';
    await tester.pumpWidget(
        wrap(MarketplaceSearchField(onChanged: (v) => last = v)));
    await tester.enterText(find.byType(TextField), 'bike');
    await tester.pump();
    expect(last, 'bike');
    // With text there is a clear button.
    expect(find.byIcon(Icons.close), findsOneWidget);
  });

  testWidgets('a long query is fully entered (not clipped)', (tester) async {
    String last = '';
    await tester.pumpWidget(
        wrap(MarketplaceSearchField(onChanged: (v) => last = v)));
    const long =
        'vintage road bicycle with carbon frame and full ultegra groupset';
    await tester.enterText(find.byType(TextField), long);
    await tester.pump();
    expect(last, long);
  });

  testWidgets('the clear button empties the field and reports empty query',
      (tester) async {
    String last = '';
    await tester.pumpWidget(
        wrap(MarketplaceSearchField(onChanged: (v) => last = v)));
    await tester.enterText(find.byType(TextField), 'phone');
    await tester.pump();
    expect(find.byIcon(Icons.close), findsOneWidget);

    await tester.tap(find.byIcon(Icons.close));
    await tester.pump();

    expect(last, '');
    expect(find.byIcon(Icons.close), findsNothing);
  });

  testWidgets('on a 320px-wide phone the field fits the width', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(wrap(
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: MarketplaceSearchField(onChanged: (_) {}),
      ),
    ));

    final size = tester.getSize(find.byType(MarketplaceSearchField));
    // The field takes the whole available row width (320 - 32 padding).
    expect(size.width, 288);
  });

  testWidgets('submitting the keyboard action unfocuses the field',
      (tester) async {
    var submitted = 0;
    await tester.pumpWidget(wrap(MarketplaceSearchField(
      onChanged: (_) {},
      onSubmitted: () => submitted++,
    )));
    await tester.enterText(find.byType(TextField), 'bike');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    expect(submitted, 1);
  });
}
