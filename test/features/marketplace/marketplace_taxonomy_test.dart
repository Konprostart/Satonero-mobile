import 'package:flutter_test/flutter_test.dart';
import 'package:satonero_mobile/features/marketplace/models/listing.dart';
import 'package:satonero_mobile/features/marketplace/models/marketplace_categories.dart';

/// Marketplace taxonomy: new categories/subcategories, per-subcategory vehicle
/// forms, structured attributes round-trip and legacy compatibility.
void main() {
  group('taxonomy', () {
    test('Vehicles has the ten subcategories', () {
      final subs = marketplaceSubcategories('Vehicles');
      expect(subs, [
        'Cars',
        'Motorcycles',
        'Trucks',
        'Vans',
        'Buses',
        'Trailers',
        'Boats & Watercraft',
        'Construction Machinery',
        'Agricultural Machinery',
        'Vehicle Parts & Accessories',
      ]);
    });

    test('Cars form carries the detailed vehicle fields', () {
      final keys = marketplaceFields('Vehicles', subcategory: 'Cars')
          .map((f) => f.key)
          .toSet();
      for (final k in [
        'make', 'model', 'year', 'mileage', 'fuel_type', 'transmission',
        'color', 'engine_capacity', 'engine_power', 'body_type', 'drivetrain',
        'doors', 'seats', 'previous_owners', 'condition', 'service_history',
        'inspection', 'registration', 'accident_history', 'damage_info',
      ]) {
        expect(keys, contains(k), reason: 'Cars form missing $k');
      }
    });

    test('each vehicle subcategory has its own form', () {
      expect(
        marketplaceFields('Vehicles', subcategory: 'Motorcycles')
            .map((f) => f.key),
        containsAll(['engine_capacity', 'motorcycle_type']),
      );
      expect(
        marketplaceFields('Vehicles', subcategory: 'Trucks').map((f) => f.key),
        containsAll(['axle_configuration', 'max_load', 'gross_weight', 'cab_type']),
      );
      expect(
        marketplaceFields('Vehicles', subcategory: 'Vans').map((f) => f.key),
        containsAll(['cargo_capacity', 'seats']),
      );
      expect(
        marketplaceFields('Vehicles', subcategory: 'Boats & Watercraft')
            .map((f) => f.key),
        containsAll(['boat_type', 'length', 'engine_type', 'engine_hours',
            'hull_material', 'equipment']),
      );
      expect(
        marketplaceFields('Vehicles', subcategory: 'Construction Machinery')
            .map((f) => f.key),
        containsAll(['operating_hours', 'power', 'machine_type', 'equipment']),
      );
      expect(
        marketplaceFields('Vehicles', subcategory: 'Agricultural Machinery')
            .map((f) => f.key),
        containsAll(['operating_hours', 'power', 'machine_type']),
      );
      expect(
        marketplaceFields('Vehicles', subcategory: 'Vehicle Parts & Accessories')
            .map((f) => f.key),
        containsAll(['part_type', 'part_number']),
      );
    });

    test('fuel, transmission, body and drivetrain choices are complete', () {
      List<String> opts(String key) => marketplaceFields('Vehicles', subcategory: 'Cars')
          .firstWhere((f) => f.key == key)
          .options;
      expect(opts('fuel_type'), [
        'Petrol', 'Diesel', 'Hybrid', 'Plug-in Hybrid', 'Electric', 'LPG', 'Other',
      ]);
      expect(opts('transmission'), ['Manual', 'Automatic', 'Semi-automatic']);
      expect(opts('body_type'), [
        'Sedan', 'Hatchback', 'Estate', 'SUV', 'Coupe', 'Convertible', 'Pickup', 'Van',
      ]);
      expect(opts('drivetrain'), ['FWD', 'RWD', 'AWD', '4WD']);
    });

    test('Referral Codes is a separate category with its fields', () {
      expect(kMarketplaceCategories, contains('Referral Codes'));
      expect(kMarketplaceCategories, isNot(contains('P2P SMS OTP' ' x')));
      expect(kMarketplaceCategories, contains('P2P SMS OTP'));
      final keys = marketplaceFields('Referral Codes').map((f) => f.key).toList();
      expect(keys, containsAll(['platform', 'referral_code', 'referral_link',
          'reward', 'buyer_reward', 'seller_reward', 'terms', 'expiration']));
    });

    test('P2P SMS OTP has its own fields and no phone-number field', () {
      final keys = marketplaceFields('P2P SMS OTP').map((f) => f.key).toList();
      expect(keys, containsAll(['service_name', 'platform', 'availability',
          'terms', 'additional_info']));
      expect(keys, isNot(contains('phone')));
    });

    test('legacy Vehicles & Parts filter maps to Vehicles', () {
      expect(normalizeMainCategory('Vehicles & Parts'), 'Vehicles');
      expect(normalizeMainCategory('Vehicles'), 'Vehicles');
      // Legacy listings stay in the taxonomy so they remain editable.
      expect(kMarketplaceCategories, contains('Vehicles & Parts'));
    });
  });

  group('structured attributes round-trip', () {
    Listing build(String category, {String? subcategory, Map<String, String> attrs = const {}}) =>
        Listing.fromContentMap({
          'listingId': 'l-1',
          'title': 'Golf 4',
          'description': 'Opis',
          'category': category,
          if (subcategory != null) 'subcategory': subcategory,
          'priceSats': 250000,
          'attrs': attrs,
          'photos': ['https://cdn.example/a.jpg'],
        });

    test('car attributes are kept through content map and cache', () {
      final attrs = {
        'make': 'Volkswagen',
        'model': 'Golf 4',
        'year': '2002',
        'mileage': '245000',
        'fuel_type': 'Diesel',
        'transmission': 'Manual',
        'body_type': 'Hatchback',
        'drivetrain': 'FWD',
        'condition': 'Used - good',
        'damage_info': 'Scratch on the rear bumper, small rust on the left door.',
      };
      final l = build('Vehicles', subcategory: 'Cars', attrs: attrs);
      expect(l.category, 'Vehicles');
      expect(l.subcategory, 'Cars');
      expect(l.attributes, attrs);
      final back = Listing.fromCacheJson(l.toCacheJson());
      expect(back.attributes, attrs);
      expect(back.subcategory, 'Cars');
    });

    test('referral listing keeps its referral fields', () {
      final attrs = {
        'platform': 'Example Exchange',
        'referral_code': 'ABC123',
        'referral_link': 'https://example.com/r/ABC123',
        'reward': '10% fee discount',
        'buyer_reward': '10 EUR bonus',
        'seller_reward': '10 EUR',
        'terms': 'New accounts only',
        'expiration': '2027-01-31',
      };
      final l = build('Referral Codes', attrs: attrs);
      expect(l.attributes['referral_code'], 'ABC123');
      expect(l.attributes['expiration'], '2027-01-31');
    });

    test('old listing with legacy category still parses', () {
      final l = build('Vehicles & Parts', attrs: {'year': '2010', 'condition': 'Used'});
      expect(l.category, 'Vehicles & Parts');
      expect(l.attributes['year'], '2010');
      expect(normalizeMainCategory(l.category), 'Vehicles');
    });
  });
}
