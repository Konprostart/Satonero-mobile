import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:satonero_mobile/features/marketplace/models/listing.dart';
import 'package:satonero_mobile/features/marketplace/models/listing_promotion.dart';
import 'package:satonero_mobile/features/marketplace/providers/marketplace_providers.dart';
import 'package:satonero_mobile/features/marketplace/screens/promote_listing_screen.dart';
import 'package:satonero_mobile/features/marketplace/services/listing_service.dart';
import 'package:satonero_mobile/features/marketplace/services/promotion_service.dart';
import 'package:satonero_mobile/data/repositories/nwc_storage.dart';
import 'package:satonero_mobile/features/wallet/providers/nwc_provider.dart';
import 'package:satonero_mobile/services/nwc/nwc_models.dart';
import 'package:satonero_mobile/generated/l10n.dart';
import 'package:satonero_mobile/services/nostr_service.dart';

/// Promote-listing screen: durations and prices come from the backend, the
/// NWC wallet pays the invoice, and the promotion becomes active only after
/// the backend confirms the payment (never the moment the app pays).
void main() {
  final listing = Listing(
    id: 'l-1',
    title: 'Used bike',
    description: 'opis',
    category: 'Other',
    priceSats: 100000,
    sellerPubkey: 'a' * 64,
  );

  Widget host({
    List<PromotionPackage> packages = const [
      PromotionPackage(days: 1, priceSats: 1000),
      PromotionPackage(days: 7, priceSats: 5000),
      PromotionPackage(days: 30, priceSats: 15000),
    ],
    PromotionInvoice? invoice,
    List<ListingPromotion> promotions = const [],
    bool nwcConnected = true,
    bool payFails = false,
  }) {
    return ProviderScope(
      overrides: [
        currentUserPrivateKeyProvider.overrideWithValue('a' * 64),
        currentUserPublicKeyProvider.overrideWithValue('a' * 64),
        promotionPackagesProvider.overrideWith((ref) async => packages),
        promotionInvoiceProvider.overrideWithValue(invoice == null
            ? null
            : (Listing l, int days) async => invoice),
        // Ownership is proven before an invoice exists; these screen tests
        // exercise the payment flow, so they assume a registered listing.
        promotionOwnershipProvider.overrideWithValue((Listing l) async => true),
        promotionsProvider
            .overrideWith((ref) => _FakePromotions(promotions)),
        nwcProvider.overrideWith((ref) => _FakeNwc(ref, nwcConnected, payFails)),
      ],
      child: MaterialApp(
        localizationsDelegates: S.localizationsDelegates,
        supportedLocales: S.supportedLocales,
        home: PromoteListingScreen(listing: listing),
      ),
    );
  }

  testWidgets('shows the backend durations with their prices', (tester) async {
    await tester.pumpWidget(host());
    await tester.pumpAndSettle();

    expect(find.text('1 day'), findsOneWidget);
    expect(find.text('7 days'), findsOneWidget);
    expect(find.text('30 days'), findsOneWidget);
    // Default chosen duration is 7 days -> its server price is shown.
    expect(find.text('5000 sats'), findsOneWidget);
  });

  testWidgets('choosing a duration updates the price from the backend',
      (tester) async {
    await tester.pumpWidget(host());
    await tester.pumpAndSettle();

    await tester.tap(find.text('30 days'));
    await tester.pump();
    expect(find.text('15000 sats'), findsOneWidget);
  });

  testWidgets('payment starts the NWC payInvoice with the backend invoice',
      (tester) async {
    final inv = const PromotionInvoice(
      promotionId: 'p-1',
      invoice: 'lnbc1testinvoice',
      paymentHash: 'h-1',
      amountSats: 5000,
      durationDays: 7,
    );
    late _FakeNwc fake;
    await tester.pumpWidget(ProviderScope(
      overrides: [
        currentUserPrivateKeyProvider.overrideWithValue('a' * 64),
        currentUserPublicKeyProvider.overrideWithValue('a' * 64),
        promotionPackagesProvider.overrideWith((ref) async => const [
              PromotionPackage(days: 7, priceSats: 5000),
            ]),
        promotionInvoiceProvider.overrideWithValue((l, d) async => inv),
        promotionOwnershipProvider.overrideWithValue((Listing l) async => true),
        promotionsProvider.overrideWith((ref) => _FakePromotions(const [])),
        nwcProvider.overrideWith((ref) => fake = _FakeNwc(ref, true, false)),
      ],
      child: MaterialApp(
        localizationsDelegates: S.localizationsDelegates,
        supportedLocales: S.supportedLocales,
        home: PromoteListingScreen(listing: listing),
      ),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Continue to payment'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('lnbc1testinvoice'), findsOneWidget);

    await tester.tap(find.text('Pay with wallet'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(fake.paidInvoices, ['lnbc1testinvoice']);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('a failed NWC payment shows the failed state', (tester) async {
    final inv = const PromotionInvoice(
      promotionId: 'p-1',
      invoice: 'lnbc1testinvoice',
      paymentHash: 'h-1',
      amountSats: 5000,
      durationDays: 7,
    );
    await tester.pumpWidget(host(invoice: inv, payFails: true));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Continue to payment'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text('Pay with wallet'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('Payment failed or was not confirmed.'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('not connected NWC blocks the payment', (tester) async {
    final inv = const PromotionInvoice(
      promotionId: 'p-1',
      invoice: 'lnbc1testinvoice',
      paymentHash: 'h-1',
      amountSats: 5000,
      durationDays: 7,
    );
    late _FakeNwc fake;
    await tester.pumpWidget(ProviderScope(
      overrides: [
        currentUserPrivateKeyProvider.overrideWithValue('a' * 64),
        currentUserPublicKeyProvider.overrideWithValue('a' * 64),
        promotionPackagesProvider.overrideWith((ref) async => const [
              PromotionPackage(days: 7, priceSats: 5000),
            ]),
        promotionInvoiceProvider.overrideWithValue((l, d) async => inv),
        promotionOwnershipProvider.overrideWithValue((Listing l) async => true),
        promotionsProvider.overrideWith((ref) => _FakePromotions(const [])),
        nwcProvider.overrideWith((ref) => fake = _FakeNwc(ref, false, false)),
      ],
      child: MaterialApp(
        localizationsDelegates: S.localizationsDelegates,
        supportedLocales: S.supportedLocales,
        home: PromoteListingScreen(listing: listing),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue to payment'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text('Pay with wallet'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(fake.paidInvoices, isEmpty);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('the promotion is active only after the backend confirms it',
      (tester) async {
    final inv = const PromotionInvoice(
      promotionId: 'p-1',
      invoice: 'lnbc1testinvoice',
      paymentHash: 'h-1',
      amountSats: 5000,
      durationDays: 7,
    );
    // Before payment: the promotions feed has nothing for this promotion.
    await tester.pumpWidget(host(invoice: inv));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Continue to payment'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text('Pay with wallet'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    // Paid locally, but the backend has not confirmed: still waiting.
    expect(find.text('Promotion is active — your listing is now featured.'),
        findsNothing);
    expect(
        find.text('Waiting for payment confirmation from the node…'),
        findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('no invoice is created when ownership cannot be registered',
      (tester) async {
    var invoiceCalls = 0;
    await tester.pumpWidget(ProviderScope(
      overrides: [
        currentUserPrivateKeyProvider.overrideWithValue('a' * 64),
        currentUserPublicKeyProvider.overrideWithValue('a' * 64),
        promotionPackagesProvider.overrideWith((ref) async => const [
              PromotionPackage(days: 7, priceSats: 5000),
            ]),
        // The backend refuses ownership (another owner / not the author).
        promotionOwnershipProvider.overrideWithValue((Listing l) async => false),
        promotionInvoiceProvider.overrideWithValue((l, d) async {
          invoiceCalls++;
          return const PromotionInvoice(
            promotionId: 'p-1',
            invoice: 'lnbc1testinvoice',
            paymentHash: 'h-1',
            amountSats: 5000,
            durationDays: 7,
          );
        }),
        promotionsProvider.overrideWith((ref) => _FakePromotions(const [])),
        nwcProvider.overrideWith((ref) => _FakeNwc(ref, true, false)),
      ],
      child: MaterialApp(
        localizationsDelegates: S.localizationsDelegates,
        supportedLocales: S.supportedLocales,
        home: PromoteListingScreen(listing: listing),
      ),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Continue to payment'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    // The invoice factory was never called: the user cannot pay for a listing
    // the backend does not know the owner of.
    expect(invoiceCalls, 0);
    expect(find.textContaining('lnbc1testinvoice'), findsNothing);
    // The user sees the ownership-required message instead.
    expect(
      find.text(
          "This listing can't be promoted yet: ownership isn't confirmed for your key. Republish it with the current app version to register it."),
      findsOneWidget,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}

class _FakePromotions extends PromotionsNotifier {
  _FakePromotions(List<ListingPromotion> initial)
      : super(PromotionService(_NostrStub(), '')) {
    state = initial;
  }

  @override
  Future<void> refresh() async {}
}

class _NostrStub extends NostrService {}

class _FakeNwc extends NwcNotifier {
  _FakeNwc(Ref ref, bool connected, this.payFails)
      : super(
          ref,
          NwcStorage(secureStorage: const FlutterSecureStorage()),
        ) {
    if (connected) {
      state = state.copyWith(status: NwcStatus.connected);
    }
  }

  final bool payFails;
  final List<String> paidInvoices = [];

  @override
  Future<PayInvoiceResult> payInvoice(String invoice) async {
    paidInvoices.add(invoice);
    if (payFails) throw Exception('payment failed');
    return const PayInvoiceResult(preimage: 'test-preimage');
  }
}
