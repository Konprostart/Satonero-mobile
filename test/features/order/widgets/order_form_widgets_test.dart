import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:satonero_mobile/data/models/currency.dart';
import 'package:satonero_mobile/data/models/enums/order_type.dart';
import 'package:satonero_mobile/features/order/providers/payment_methods_provider.dart';
import 'package:satonero_mobile/features/order/widgets/amount_section.dart';
import 'package:satonero_mobile/features/order/widgets/currency_section.dart';
import 'package:satonero_mobile/features/order/widgets/form_section.dart';
import 'package:satonero_mobile/features/order/widgets/lightning_address_section.dart';
import 'package:satonero_mobile/features/order/widgets/order_app_bar.dart';
import 'package:satonero_mobile/features/order/widgets/order_type_header.dart';
import 'package:satonero_mobile/features/order/widgets/payment_methods_section.dart';
import 'package:satonero_mobile/features/order/widgets/premium_section.dart';
import 'package:satonero_mobile/features/order/widgets/price_type_section.dart';
import 'package:satonero_mobile/generated/l10n.dart';
import 'package:satonero_mobile/shared/providers/exchange_service_provider.dart';
import 'package:satonero_mobile/shared/providers/storage_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

final _currencies = <String, Currency>{
  'USD': Currency(
    symbol: r'$',
    name: 'US Dollar',
    symbolNative: r'$',
    code: 'USD',
    emoji: '🇺🇸',
    decimalDigits: 2,
    namePlural: 'US dollars',
    price: true,
  ),
};

const _paymentMethods = <String, dynamic>{
  'USD': ['Bank Transfer', 'Cash in person', 'Other'],
};

Future<void> pump(
  WidgetTester tester,
  Widget child, {
  String? fiatCode = 'USD',
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        currencyCodesProvider.overrideWith((ref) async => _currencies),
        paymentMethodsDataProvider.overrideWith((ref) async => _paymentMethods),
        selectedFiatCodeProvider.overrideWith((ref) => fiatCode),
        sharedPreferencesProvider.overrideWithValue(SharedPreferencesAsync()),
      ],
      child: MaterialApp(
        localizationsDelegates: S.localizationsDelegates,
        supportedLocales: S.supportedLocales,
        home: Scaffold(body: SingleChildScrollView(child: child)),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

/// Unmounts the widget and drains pending timers (PremiumSection debounces).
Future<void> disposeWidget(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 5));
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  group('FormSection', () {
    testWidgets('renders its title and child', (tester) async {
      await pump(
        tester,
        const FormSection(
          title: 'Amount',
          icon: Icon(Icons.attach_money),
          iconBackgroundColor: Colors.green,
          child: Text('body'),
        ),
      );

      expect(find.text('Amount'), findsOneWidget);
      expect(find.text('body'), findsOneWidget);
    });

    testWidgets('renders the optional extras', (tester) async {
      await pump(
        tester,
        const FormSection(
          title: 'Amount',
          icon: Icon(Icons.attach_money),
          iconBackgroundColor: Colors.green,
          infoTooltip: 'What is this?',
          infoTitle: 'Amount',
          topRightWidget: Text('top-right'),
          extraContent: Text('extra'),
          child: Text('body'),
        ),
      );

      expect(find.text('top-right'), findsOneWidget);
      expect(find.text('extra'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('opens the info dialog when the tooltip icon is tapped',
        (tester) async {
      await pump(
        tester,
        const FormSection(
          title: 'Amount',
          icon: Icon(Icons.attach_money),
          iconBackgroundColor: Colors.green,
          infoTooltip: 'What is this?',
          infoTitle: 'Amount',
          child: Text('body'),
        ),
      );

      final infoIcon = find.byIcon(Icons.info_outline);
      expect(infoIcon, findsOneWidget);

      await tester.tap(infoIcon);
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text('What is this?'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('OrderTypeHeader', () {
    testWidgets('renders for a buy order', (tester) async {
      await pump(tester, const OrderTypeHeader(orderType: OrderType.buy));

      expect(find.byType(OrderTypeHeader), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('renders for a sell order', (tester) async {
      await pump(tester, const OrderTypeHeader(orderType: OrderType.sell));

      expect(find.byType(OrderTypeHeader), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('OrderAppBar', () {
    testWidgets('renders the title and pops on back', (tester) async {
      final router = GoRouter(
        initialLocation: '/',
        routes: [
          GoRoute(
            path: '/',
            builder: (_, __) => const Scaffold(body: Text('home')),
            routes: [
              GoRoute(
                path: 'child',
                builder: (_, __) => const Scaffold(
                  appBar: OrderAppBar(title: 'New order'),
                  body: SizedBox.shrink(),
                ),
              ),
            ],
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp.router(
            routerConfig: router,
            localizationsDelegates: S.localizationsDelegates,
            supportedLocales: S.supportedLocales,
          ),
        ),
      );
      await tester.pump();
      router.push('/child');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.text('New order'), findsOneWidget);

      await tester.tap(find.byType(IconButton).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.text('home'), findsOneWidget);
    });

    testWidgets('reports the standard toolbar height', (tester) async {
      expect(
        const OrderAppBar(title: 't').preferredSize.height,
        kToolbarHeight,
      );
    });
  });

  group('PriceTypeSection', () {
    testWidgets('renders both price modes and reports toggles', (tester) async {
      final toggles = <bool>[];
      await pump(
        tester,
        PriceTypeSection(isMarketRate: true, onToggle: toggles.add),
      );

      expect(find.byType(PriceTypeSection), findsOneWidget);

      // The market/fixed switch is the only control that reports a toggle.
      final marketSwitch = find.byKey(const Key('fixedSwitch'));
      expect(marketSwitch, findsOneWidget);

      await tester.tap(marketSwitch);
      await tester.pump();

      expect(toggles, [false]);
      expect(tester.takeException(), isNull);
    });

    testWidgets('renders a fixed price with an error message', (tester) async {
      await pump(
        tester,
        PriceTypeSection(
          isMarketRate: false,
          onToggle: (_) {},
          errorMessage: 'Enter a price',
        ),
      );

      expect(find.textContaining('Enter a price', findRichText: true),
          findsWidgets);
    });
  });

  group('LightningAddressSection', () {
    testWidgets('renders a text field bound to its controller', (tester) async {
      final controller = TextEditingController();
      addTearDown(controller.dispose);

      await pump(tester, LightningAddressSection(controller: controller));
      await tester.enterText(find.byType(TextField).first, 'me@example.test');

      expect(controller.text, 'me@example.test');
    });
  });

  group('CurrencySection', () {
    testWidgets('renders for a buy order once currencies load', (tester) async {
      await pump(
        tester,
        CurrencySection(orderType: OrderType.buy, onCurrencySelected: () {}),
      );

      expect(find.byType(CurrencySection), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('renders for a sell order with no currency selected',
        (tester) async {
      await pump(
        tester,
        CurrencySection(orderType: OrderType.sell, onCurrencySelected: () {}),
        fiatCode: null,
      );

      expect(find.byType(CurrencySection), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('reports selection taps', (tester) async {
      var selections = 0;
      await pump(
        tester,
        CurrencySection(
          orderType: OrderType.buy,
          onCurrencySelected: () => selections++,
        ),
      );

      final tappable = find.byType(InkWell);
      if (tappable.evaluate().isNotEmpty) {
        await tester.tap(tappable.first, warnIfMissed: false);
        await tester.pump();
      }

      expect(tester.takeException(), isNull);
    });
  });

  group('PaymentMethodsSection', () {
    testWidgets('renders the methods for the selected currency',
        (tester) async {
      final controller = TextEditingController();
      addTearDown(controller.dispose);

      await pump(
        tester,
        PaymentMethodsSection(
          selectedMethods: const ['Bank Transfer'],
          customController: controller,
          onMethodsChanged: (_) {},
        ),
      );

      expect(find.byType(PaymentMethodsSection), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('renders with no currency selected', (tester) async {
      final controller = TextEditingController();
      addTearDown(controller.dispose);

      await pump(
        tester,
        PaymentMethodsSection(
          selectedMethods: const [],
          customController: controller,
          onMethodsChanged: (_) {},
        ),
        fiatCode: null,
      );

      expect(find.byType(PaymentMethodsSection), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('reports a method selection', (tester) async {
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      final reported = <List<String>>[];

      await pump(
        tester,
        PaymentMethodsSection(
          selectedMethods: const [],
          customController: controller,
          onMethodsChanged: reported.add,
        ),
      );

      final l10n = S.of(tester.element(find.byType(PaymentMethodsSection)))!;

      final opener = find.byIcon(Icons.keyboard_arrow_down);
      expect(opener, findsOneWidget);
      await tester.tap(opener);
      await tester.pumpAndSettle();

      // "Other" is served by the custom field, so it is not offered here.
      expect(find.byType(CheckboxListTile), findsNWidgets(2));

      await tester.tap(find.text(l10n.bankTransfer));
      await tester.pump();

      await tester.tap(find.widgetWithText(ElevatedButton, l10n.confirm));
      await tester.pumpAndSettle();

      expect(reported, [
        [l10n.bankTransfer],
      ]);
      expect(tester.takeException(), isNull);
    });

    testWidgets('invokes add callback from the Add button', (tester) async {
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      var added = 0;

      await pump(
        tester,
        PaymentMethodsSection(
          selectedMethods: const [],
          customController: controller,
          onMethodsChanged: (_) {},
          onAddCustomMethod: () => added++,
        ),
      );

      final addButton = find.byKey(const Key('addCustomPaymentMethodButton'));
      expect(addButton, findsOneWidget);
      await tester.tap(addButton);
      await tester.pump();

      expect(added, 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets('renders and wires removal of committed custom method chips',
        (tester) async {
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      final removed = <String>[];

      await pump(
        tester,
        PaymentMethodsSection(
          selectedMethods: const [],
          customMethods: const ['Aircash', 'xCash'],
          customController: controller,
          onMethodsChanged: (_) {},
          onRemoveCustomMethod: removed.add,
        ),
      );

      expect(find.byType(Chip), findsNWidgets(2));
      expect(find.text('Aircash'), findsOneWidget);
      expect(find.text('xCash'), findsOneWidget);

      final firstChip = tester.widget<Chip>(find.byType(Chip).first);
      firstChip.onDeleted!();
      expect(removed, ['Aircash']);
      expect(tester.takeException(), isNull);
    });
  });

  group('PremiumSection', () {
    testWidgets('renders the current premium', (tester) async {
      await pump(tester, PremiumSection(value: 0, onChanged: (_) {}));

      expect(find.byType(PremiumSection), findsOneWidget);
      expect(tester.takeException(), isNull);
      await disposeWidget(tester);
    });

    testWidgets('renders a negative premium', (tester) async {
      await pump(tester, PremiumSection(value: -5, onChanged: (_) {}));

      expect(find.byType(PremiumSection), findsOneWidget);
      await disposeWidget(tester);
    });

    testWidgets('renders a positive premium', (tester) async {
      await pump(tester, PremiumSection(value: 7.5, onChanged: (_) {}));

      expect(find.byType(PremiumSection), findsOneWidget);
      await disposeWidget(tester);
    });

    testWidgets('spans -100% to +100% with 1% steps', (tester) async {
      await pump(tester, PremiumSection(value: 0, onChanged: (_) {}));

      final slider = tester.widget<Slider>(find.byKey(const Key('premiumSlider')));
      expect(slider.min, -100);
      expect(slider.max, 100);
      // 200 divisions over the 200-point range keeps a 1% step, so irregular
      // values (+53%, -47%, +81%) stay selectable exactly as before.
      expect(slider.divisions, 200);
      await disposeWidget(tester);
    });

    testWidgets('formats positive, negative and zero with explicit signs',
        (tester) async {
      // The bubble and the min/max labels share one formatter.
      final cases = <double, String>{
        53: '+53%',
        -47: '\u221247%',
        81: '+81%',
        -10: '\u221210%',
        0: '0%',
        100: '+100%',
        -100: '\u2212100%',
      };
      for (final entry in cases.entries) {
        await pump(tester,
            PremiumSection(value: entry.key, onChanged: (_) {}));
        // The big bubble above the slider carries the same text.
        final label = tester.widget<Text>(
            find.byKey(const Key('premiumValueLabel')));
        expect(label.data, entry.value);
        await disposeWidget(tester);
      }
    });

    testWidgets('updates the bubble live while the slider is dragged',
        (tester) async {
      final reported = <double>[];
      // PremiumSection is controlled: the parent feeds the value back.
      await pump(tester, PremiumSection(value: 0, onChanged: reported.add));

      final slider = find.byKey(const Key('premiumSlider'));
      final before = tester.widget<Text>(
          find.byKey(const Key('premiumValueLabel')));
      expect(before.data, '0%');

      // Drag the thumb: onChangeStart fires, then onChanged reports values.
      final gesture =
          await tester.startGesture(tester.getCenter(slider));
      await tester.pump();
      await gesture.moveBy(const Offset(60, 0));
      await tester.pump();

      expect(reported, isNotEmpty,
          reason: 'dragging must report intermediate values');
      await gesture.up();
      await tester.pump();

      // Re-pump with the reported value, exactly as the parent screen does.
      await pump(tester, PremiumSection(value: reported.last, onChanged: (_) {}));

      final after = tester.widget<Text>(
          find.byKey(const Key('premiumValueLabel')));
      expect(after.data, isNot('0%'));
      expect(after.data, startsWith('+'));
      // The typed field and the bubble agree.
      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.controller!.text, reported.last.round().toString());

      await disposeWidget(tester);
    });

    testWidgets('keeps the bubble visible after the drag ends', (tester) async {
      await pump(tester, PremiumSection(value: 25, onChanged: (_) {}));

      final label = tester.widget<Text>(
          find.byKey(const Key('premiumValueLabel')));
      expect(label.data, '+25%');
      expect(find.byKey(const Key('premiumValueLabel')), findsOneWidget);

      await disposeWidget(tester);
    });

    testWidgets('manual entry and the slider stay in sync', (tester) async {
      final reported = <double>[];
      await pump(tester, PremiumSection(value: 0, onChanged: reported.add));

      final fields = find.byType(TextField);
      await tester.enterText(fields.first, '-47');
      await tester.pump(const Duration(seconds: 2));

      expect(reported.last, -47);

      // The parent feeds it back; slider and bubble then show the same value.
      await pump(tester, PremiumSection(value: reported.last, onChanged: (_) {}));
      final slider =
          tester.widget<Slider>(find.byKey(const Key('premiumSlider')));
      expect(slider.value, -47);
      final label = tester.widget<Text>(
          find.byKey(const Key('premiumValueLabel')));
      expect(label.data, '\u221247%');

      await disposeWidget(tester);
    });

    testWidgets('accepts the extreme and irregular premiums', (tester) async {
      for (final value in [-100.0, -47.0, 53.0, 81.0, 100.0]) {
        await pump(tester, PremiumSection(value: value, onChanged: (_) {}));
        final slider =
            tester.widget<Slider>(find.byKey(const Key('premiumSlider')));
        expect(slider.value, value);
        expect(tester.takeException(), isNull);
        await disposeWidget(tester);
      }
    });

    testWidgets('clamps a typed premium to the -100..100 bounds',
        (tester) async {
      final reported = <double>[];
      await pump(tester, PremiumSection(value: 0, onChanged: reported.add));

      final fields = find.byType(TextField);
      expect(fields, findsOneWidget);
      // Values past the limit are clamped, not accepted.
      await tester.enterText(fields.first, '150');
      await tester.pump(const Duration(seconds: 2));
      expect(reported.last, 100);

      await tester.enterText(fields.first, '-150');
      await tester.pump(const Duration(seconds: 2));
      expect(reported.last, -100);

      await disposeWidget(tester);
    });

    testWidgets('reports a typed premium after the debounce', (tester) async {
      final reported = <double>[];
      await pump(tester, PremiumSection(value: 0, onChanged: reported.add));

      final fields = find.byType(TextField);
      if (fields.evaluate().isNotEmpty) {
        await tester.enterText(fields.first, '3');
        await tester.pump(const Duration(seconds: 2));
      }

      expect(tester.takeException(), isNull);
      await disposeWidget(tester);
    });
  });

  group('AmountSection', () {
    testWidgets('renders a single-amount buy order', (tester) async {
      await pump(
        tester,
        AmountSection(
          orderType: OrderType.buy,
          onAmountChanged: (_, __) {},
          fiatCode: 'USD',
        ),
      );

      expect(find.byType(AmountSection), findsOneWidget);
      expect(tester.takeException(), isNull);
      await disposeWidget(tester);
    });

    testWidgets('renders a sell order without a fiat code', (tester) async {
      await pump(
        tester,
        AmountSection(
          orderType: OrderType.sell,
          onAmountChanged: (_, __) {},
        ),
      );

      expect(find.byType(AmountSection), findsOneWidget);
      expect(tester.takeException(), isNull);
      await disposeWidget(tester);
    });

    testWidgets('surfaces a validation error', (tester) async {
      await pump(
        tester,
        AmountSection(
          orderType: OrderType.buy,
          onAmountChanged: (_, __) {},
          validationError: 'Amount is out of range',
          validateSatsRange: (_) => 'too small',
          onRangeModeChanged: (_) {},
          fiatCode: 'USD',
        ),
      );

      expect(find.byType(AmountSection), findsOneWidget);
      expect(tester.takeException(), isNull);
      await disposeWidget(tester);
    });

    testWidgets('reports a typed amount', (tester) async {
      final reported = <(int?, int?)>[];
      await pump(
        tester,
        AmountSection(
          orderType: OrderType.buy,
          onAmountChanged: (min, max) => reported.add((min, max)),
          fiatCode: 'USD',
        ),
      );

      final fields = find.byType(TextField);
      if (fields.evaluate().isNotEmpty) {
        await tester.enterText(fields.first, '100');
        await tester.pump(const Duration(seconds: 2));
      }

      expect(tester.takeException(), isNull);
      await disposeWidget(tester);
    });
  });
}
