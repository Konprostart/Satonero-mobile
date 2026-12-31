import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:satonero_mobile/features/marketplace/screens/marketplace_category_picker_screen.dart';
import 'package:satonero_mobile/generated/l10n.dart';

/// Category picker navigation: the AppBar back arrow is always present, the
/// Android system Back pops the picker (returning null, i.e. "no change"), and
/// choosing a category returns it to the caller.
void main() {
  /// A tiny router: home screen with a button that pushes the picker and
  /// records the result; the picker is a normal GoRoute (like production).
  Widget host({required void Function(String?) onResult, String? selected}) {
    final router = GoRouter(
      initialLocation: '/home',
      routes: [
        GoRoute(
          path: '/home',
          builder: (ctx, __) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async {
                  final r = await ctx.push<String>(
                    '/listing/category',
                    extra: {'selected': selected},
                  );
                  onResult(r);
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
        GoRoute(
          path: '/listing/category',
          builder: (ctx, state) {
            final extra = state.extra;
            final sel = extra is Map && extra['selected'] is String
                ? extra['selected'] as String
                : null;
            return MarketplaceCategoryPickerScreen(selected: sel);
          },
        ),
      ],
    );
    return MaterialApp.router(
      routerConfig: router,
      localizationsDelegates: S.localizationsDelegates,
      supportedLocales: S.supportedLocales,
    );
  }

  testWidgets('the picker shows a back arrow', (tester) async {
    await tester.pumpWidget(host(onResult: (_) {}));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.byType(BackButton), findsOneWidget);
  });

  testWidgets('the AppBar back arrow pops the picker and returns null',
      (tester) async {
    String? result = 'unset';
    await tester.pumpWidget(host(onResult: (r) => result = r));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();

    expect(result, isNull); // left without choosing -> no change
    expect(find.byType(MarketplaceCategoryPickerScreen), findsNothing);
  });

  testWidgets('system Back pops the picker and returns null', (tester) async {
    String? result = 'unset';
    await tester.pumpWidget(host(onResult: (r) => result = r));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    // Simulate the Android system back button / back gesture.
    final handle = tester.ensureSemantics();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    handle.dispose();

    expect(result, isNull);
    expect(find.byType(MarketplaceCategoryPickerScreen), findsNothing);
  });

  testWidgets('choosing a category returns its label', (tester) async {
    String? result;
    await tester.pumpWidget(host(onResult: (r) => result = r));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    // Find any category list tile and tap it.
    final tile = find.byType(ListTile).first;
    expect(tile, findsOneWidget);
    await tester.tap(tile);
    await tester.pumpAndSettle();

    expect(result, isNotNull);
    expect(result!.isNotEmpty, isTrue);
  });
}
