import 'package:flutter/material.dart';
import 'package:flutter/painting.dart' show NetworkImageLoadException;
import 'package:flutter_test/flutter_test.dart';
import 'package:satonero_mobile/features/marketplace/models/listing.dart';
import 'package:satonero_mobile/features/marketplace/widgets/listing_gallery.dart';

/// Marketplace gallery: up to 10 photos, legacy listings with fewer photos
/// still work, and the in-page slider opens a full-screen zoom viewer.
void main() {
  Listing listingWith(int photos) => Listing(
        id: 'l-1',
        title: 'Golf 4',
        description: 'Opis',
        category: 'Vehicles & Parts',
        priceSats: 100000,
        photoUrls: [for (var i = 0; i < photos; i++) 'https://cdn.example/$i.jpg'],
      );

  test('listing keeps up to 10 photos and truncates above the limit', () {
    expect(kMarketplaceMaxPhotos, 10);

    final ten = Listing.fromContentMap({
      'listingId': 'l-1',
      'title': 'Golf 4',
      'description': 'Opis',
      'category': 'Vehicles & Parts',
      'priceSats': 100000,
      'photos': [for (var i = 0; i < 10; i++) 'https://cdn.example/$i.jpg'],
    });
    expect(ten.photoUrls.length, 10);

    final twelve = Listing.fromContentMap({
      'listingId': 'l-1',
      'title': 'Golf 4',
      'description': 'Opis',
      'category': 'Vehicles & Parts',
      'priceSats': 100000,
      'photos': [for (var i = 0; i < 12; i++) 'https://cdn.example/$i.jpg'],
    });
    expect(twelve.photoUrls.length, kMarketplaceMaxPhotos);
  });

  test('legacy listings with 1-3 photos still parse', () {
    for (final n in [1, 2, 3]) {
      expect(listingWith(n).photoUrls.length, n);
      final parsed = Listing.fromContentMap(listingWith(n).toContentMap());
      expect(parsed.photoUrls.length, n);
    }
  });

  testWidgets('gallery page count follows the photos and opens the viewer',
      (tester) async {
    final listing = listingWith(10);
    // Network images cannot load in tests (HTTP 400); swallow those image
    // exceptions — errorBuilder keeps the widget tree intact.
    final previous = FlutterError.onError;
    FlutterError.onError = (details) {
      if (details.exception is! NetworkImageLoadException) {
        previous?.call(details);
      }
    };
    addTearDown(() => FlutterError.onError = previous);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: ListingGallery(photoUrls: listing.photoUrls)),
    ));
    await tester.pump();

    final pageView = tester.widget<PageView>(find.byType(PageView).first);
    expect(pageView.childrenDelegate.estimatedChildCount, 10);

    await tester.tap(find.byType(PageView).first);
    await tester.pumpAndSettle();
    expect(find.byType(InteractiveViewer), findsWidgets);
    expect(find.text('1/10'), findsOneWidget);
    expect(find.byIcon(Icons.close), findsOneWidget);
  });
}
