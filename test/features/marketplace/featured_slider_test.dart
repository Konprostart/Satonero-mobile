import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:satonero_mobile/features/marketplace/models/listing.dart';
import 'package:satonero_mobile/features/marketplace/widgets/featured_listings_slider.dart';
import 'package:satonero_mobile/generated/l10n.dart';

/// Featured (paid) listings carousel: hidden when empty, static for a single
/// promotion, infinite autoplay loop for several, pause on manual swipe,
/// timer disposed with the widget.
void main() {
  Listing listing(int i) => Listing(
        id: 'l-$i',
        title: 'Featured $i',
        description: 'Opis $i',
        category: 'Other',
        priceSats: 1000 * i,
      );

  Widget wrap(Widget child) => MaterialApp(
        localizationsDelegates: S.localizationsDelegates,
        supportedLocales: S.supportedLocales,
        home: Scaffold(body: child),
      );

  PageController controller(WidgetTester tester) =>
      tester.widget<PageView>(find.byType(PageView).first).controller!;

  testWidgets('renders nothing when there are no promotions', (tester) async {
    await tester.pumpWidget(wrap(
      const FeaturedListingsSlider(listings: []),
    ));
    await tester.pump();
    expect(find.byType(PageView), findsNothing);
    expect(find.byType(Text), findsNothing);
  });

  testWidgets('a single promotion is shown statically (no PageView, no timer)',
      (tester) async {
    await tester.pumpWidget(wrap(
      FeaturedListingsSlider(listings: [listing(1)]),
    ));
    await tester.pump();
    expect(find.byType(PageView), findsNothing);
    expect(find.text('Featured 1'), findsOneWidget);
    // No timer: pumping past the autoplay interval must not throw or change.
    await tester.pump(const Duration(seconds: 6));
    expect(find.text('Featured 1'), findsOneWidget);
  });

  testWidgets('several promotions: infinite PageView and 5s/800ms autoplay',
      (tester) async {
    final listings = [listing(1), listing(2), listing(3)];
    await tester.pumpWidget(wrap(FeaturedListingsSlider(listings: listings)));
    await tester.pump();

    final pv = tester.widget<PageView>(find.byType(PageView).first);
    // itemCount == null -> the delegate has no finite estimate (infinite loop).
    expect(pv.childrenDelegate.estimatedChildCount, isNull);

    final c = controller(tester);
    final start = c.page!.round();
    // Nothing moves before the 5 s autoplay interval.
    await tester.pump(const Duration(milliseconds: 4000));
    expect(c.page!.round(), start);

    // At 5 s the 800 ms transition starts and completes.
    await tester.pump(const Duration(milliseconds: 1000));
    await tester.pumpAndSettle();
    expect(c.page!.round(), start + 1);

    // The visible card is the next listing (no skip, no duplicate).
    final expected = listings[(start + 1) % listings.length];
    expect(find.text(expected.title), findsOneWidget);
  });

  testWidgets('manual swipe pauses autoplay and resumes after the scroll',
      (tester) async {
    final listings = [listing(1), listing(2), listing(3)];
    await tester.pumpWidget(wrap(FeaturedListingsSlider(listings: listings)));
    await tester.pump();

    final c = controller(tester);
    // Drag with a finger: the timer must be paused during the drag.
    final gesture = await tester.startGesture(tester.getCenter(find.byType(PageView)));
    await tester.pump(const Duration(milliseconds: 50));
    await gesture.moveBy(const Offset(-200, 0));
    await tester.pump(const Duration(milliseconds: 50));
    await gesture.up();
    await tester.pumpAndSettle();

    final afterSwipe = c.page!.round();
    expect(afterSwipe, isNot(0)); // moved

    // Autoplay resumes: after the 5 s interval the page advances by one again.
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(c.page!.round(), afterSwipe + 1);
  });

  testWidgets('disposing the slider cancels the timer', (tester) async {
    final listings = [listing(1), listing(2), listing(3)];
    await tester.pumpWidget(wrap(FeaturedListingsSlider(listings: listings)));
    await tester.pump();
    // Replace with an unrelated widget -> State.dispose runs.
    await tester.pumpWidget(wrap(const SizedBox.shrink()));
    await tester.pump(const Duration(seconds: 10));
    expect(find.byType(PageView), findsNothing);
  });

  testWidgets('the slider renders under the theme in both brightness modes',
      (tester) async {
    final listings = [listing(1), listing(2)];
    for (final brightness in [Brightness.dark, Brightness.light]) {
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(brightness: brightness),
        localizationsDelegates: S.localizationsDelegates,
        supportedLocales: S.supportedLocales,
        home: Scaffold(body: FeaturedListingsSlider(listings: listings)),
      ));
      await tester.pump();
      expect(find.byType(PageView), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });
}
