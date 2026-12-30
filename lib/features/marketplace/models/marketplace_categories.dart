/// Marketplace taxonomy: main categories, subcategories and the extra fields a
/// listing shows for each main category.
///
/// The taxonomy is a plain const list — extending it only means adding an
/// entry here. The same structure drives listing creation, the category
/// filter and the card/detail labels.
///
/// Canonical values: a listing stores the category, subcategory and attribute
/// *labels* exactly as written in this file (they go into the Nostr event
/// content as `category`, `subcategory`, `attrs`). Adding entries never
/// changes what older listings contain.
library;

/// Input kind of a category-specific field shown in the listing form.
enum MarketplaceFieldKind {
  /// Free text (short). The default.
  text,

  /// Free text with multiple lines (e.g. damage description).
  multiline,

  /// Numeric input.
  number,

  /// One option out of [MarketplaceField.options] (stored as the option text).
  choice,
}

/// One extra field requested for a category (short label + input key).
class MarketplaceField {
  final String key;
  final String label;
  final MarketplaceFieldKind kind;
  final List<String> options;

  const MarketplaceField(
    this.key,
    this.label, {
    this.kind = MarketplaceFieldKind.text,
    this.options = const [],
  });
}

/// A main category with its subcategories and the category-specific fields.
class MarketplaceCategory {
  final String label;
  final List<String> subcategories;
  final List<MarketplaceField> fields;

  /// Extra fields that only apply when a particular subcategory is selected.
  /// Keys are the exact subcategory labels from [subcategories].
  final Map<String, List<MarketplaceField>> subcategoryFields;

  const MarketplaceCategory({
    required this.label,
    this.subcategories = const [],
    this.fields = const [],
    this.subcategoryFields = const {},
  });
}

// ─── Shared option lists ─────────────────────────────────────────────────────

const List<String> _fuelTypes = [
  'Petrol',
  'Diesel',
  'Hybrid',
  'Plug-in Hybrid',
  'Electric',
  'LPG',
  'Other',
];

const List<String> _transmissions = [
  'Manual',
  'Automatic',
  'Semi-automatic',
];

const List<String> _bodyTypes = [
  'Sedan',
  'Hatchback',
  'Estate',
  'SUV',
  'Coupe',
  'Convertible',
  'Pickup',
  'Van',
];

const List<String> _drivetrains = ['FWD', 'RWD', 'AWD', '4WD'];

const List<String> _vehicleConditions = [
  'New',
  'Used - excellent',
  'Used - good',
  'Used - fair',
  'For parts',
];

// ─── Vehicle fields (reused by the relevant subcategories) ──────────────────

const List<MarketplaceField> _commonVehicleIdentity = [
  MarketplaceField('make', 'Make'),
  MarketplaceField('model', 'Model'),
  MarketplaceField('year', 'Year', kind: MarketplaceFieldKind.number),
  MarketplaceField('mileage', 'Mileage',
      kind: MarketplaceFieldKind.number),
];

const List<MarketplaceField> _commonVehicleSpecs = [
  MarketplaceField('fuel_type', 'Fuel Type',
      kind: MarketplaceFieldKind.choice, options: _fuelTypes),
  MarketplaceField('transmission', 'Transmission',
      kind: MarketplaceFieldKind.choice, options: _transmissions),
  MarketplaceField('color', 'Color'),
];

const List<MarketplaceField> _commonVehicleCondition = [
  MarketplaceField('condition', 'Vehicle Condition',
      kind: MarketplaceFieldKind.choice, options: _vehicleConditions),
  MarketplaceField('service_history', 'Service History'),
  MarketplaceField('damage_info', 'Damage Information',
      kind: MarketplaceFieldKind.multiline),
];

const List<MarketplaceField> _carFields = [
  ..._commonVehicleIdentity,
  ..._commonVehicleSpecs,
  MarketplaceField('engine_capacity', 'Engine Capacity'),
  MarketplaceField('engine_power', 'Engine Power'),
  MarketplaceField('body_type', 'Body Type',
      kind: MarketplaceFieldKind.choice, options: _bodyTypes),
  MarketplaceField('drivetrain', 'Drivetrain',
      kind: MarketplaceFieldKind.choice, options: _drivetrains),
  MarketplaceField('doors', 'Number of Doors',
      kind: MarketplaceFieldKind.number),
  MarketplaceField('seats', 'Number of Seats',
      kind: MarketplaceFieldKind.number),
  MarketplaceField('previous_owners', 'Number of Previous Owners',
      kind: MarketplaceFieldKind.number),
  ..._commonVehicleCondition,
  MarketplaceField('inspection', 'Inspection / Technical Inspection'),
  MarketplaceField('registration', 'Registration Status'),
  MarketplaceField('accident_history', 'Accident History'),
];

const List<MarketplaceField> _motorcycleFields = [
  ..._commonVehicleIdentity,
  MarketplaceField('engine_capacity', 'Engine Capacity (cc)'),
  MarketplaceField('engine_power', 'Engine Power'),
  ..._commonVehicleSpecs,
  MarketplaceField('motorcycle_type', 'Motorcycle Type'),
  ..._commonVehicleCondition,
];

const List<MarketplaceField> _truckFields = [
  ..._commonVehicleIdentity,
  MarketplaceField('fuel_type', 'Fuel Type',
      kind: MarketplaceFieldKind.choice, options: _fuelTypes),
  MarketplaceField('transmission', 'Transmission',
      kind: MarketplaceFieldKind.choice, options: _transmissions),
  MarketplaceField('axle_configuration', 'Axle Configuration'),
  MarketplaceField('max_load', 'Maximum Load'),
  MarketplaceField('gross_weight', 'Gross Vehicle Weight'),
  MarketplaceField('cab_type', 'Cab Type'),
  MarketplaceField('condition', 'Condition',
      kind: MarketplaceFieldKind.choice, options: _vehicleConditions),
  MarketplaceField('service_history', 'Service History'),
  MarketplaceField('damage_info', 'Damage Information',
      kind: MarketplaceFieldKind.multiline),
];

const List<MarketplaceField> _vanFields = [
  ..._commonVehicleIdentity,
  MarketplaceField('fuel_type', 'Fuel Type',
      kind: MarketplaceFieldKind.choice, options: _fuelTypes),
  MarketplaceField('transmission', 'Transmission',
      kind: MarketplaceFieldKind.choice, options: _transmissions),
  MarketplaceField('cargo_capacity', 'Cargo Capacity'),
  MarketplaceField('seats', 'Seats', kind: MarketplaceFieldKind.number),
  MarketplaceField('condition', 'Condition',
      kind: MarketplaceFieldKind.choice, options: _vehicleConditions),
];

const List<MarketplaceField> _boatFields = [
  MarketplaceField('boat_type', 'Type of Boat'),
  MarketplaceField('make', 'Make'),
  MarketplaceField('model', 'Model'),
  MarketplaceField('year', 'Year', kind: MarketplaceFieldKind.number),
  MarketplaceField('length', 'Length'),
  MarketplaceField('engine_type', 'Engine Type'),
  MarketplaceField('engine_power', 'Engine Power'),
  MarketplaceField('engine_hours', 'Engine Hours',
      kind: MarketplaceFieldKind.number),
  MarketplaceField('hull_material', 'Hull Material'),
  MarketplaceField('condition', 'Condition',
      kind: MarketplaceFieldKind.choice, options: _vehicleConditions),
  MarketplaceField('equipment', 'Equipment', kind: MarketplaceFieldKind.multiline),
  MarketplaceField('damage_info', 'Damage Information',
      kind: MarketplaceFieldKind.multiline),
];

const List<MarketplaceField> _machineryFields = [
  MarketplaceField('make', 'Manufacturer'),
  MarketplaceField('model', 'Model'),
  MarketplaceField('year', 'Year', kind: MarketplaceFieldKind.number),
  MarketplaceField('operating_hours', 'Operating Hours',
      kind: MarketplaceFieldKind.number),
  MarketplaceField('power', 'Power'),
  MarketplaceField('machine_type', 'Machine Type'),
  MarketplaceField('condition', 'Condition',
      kind: MarketplaceFieldKind.choice, options: _vehicleConditions),
  MarketplaceField('equipment', 'Additional Equipment',
      kind: MarketplaceFieldKind.multiline),
];

const List<MarketplaceField> _vehiclePartFields = [
  MarketplaceField('part_type', 'Part Type'),
  MarketplaceField('compatible_make', 'Compatible Make'),
  MarketplaceField('compatible_model', 'Compatible Model'),
  MarketplaceField('part_number', 'Part Number'),
  MarketplaceField('condition', 'Condition',
      kind: MarketplaceFieldKind.choice, options: _vehicleConditions),
];

const List<MarketplaceField> _genericVehicleFields = [
  ..._commonVehicleIdentity,
  MarketplaceField('condition', 'Condition',
      kind: MarketplaceFieldKind.choice, options: _vehicleConditions),
];

// ─── Taxonomy ────────────────────────────────────────────────────────────────

const List<MarketplaceCategory> kMarketplaceTaxonomy = [
  MarketplaceCategory(
    label: 'Freelance & Professional Services',
    subcategories: [
      'Programming & Development',
      'Design & Creative',
      'Marketing & Growth',
      'Consulting & Strategy',
      'Writing & Translation',
      'Other Services',
    ],
    fields: [
      MarketplaceField('delivery', 'Delivery time'),
      MarketplaceField('includes', 'Includes'),
    ],
  ),
  MarketplaceCategory(
    label: 'Crypto & Bitcoin',
    subcategories: [
      'Hardware Wallets',
      'Mining Equipment',
      'Crypto Accessories',
      'Other',
    ],
    fields: [
      MarketplaceField('condition', 'Condition'),
      MarketplaceField('ships_from', 'Ships from'),
    ],
  ),
  MarketplaceCategory(
    label: 'Digital Products & Content',
    subcategories: [
      'eBooks & Courses',
      'Templates & Assets',
      'Photo, Video & Audio',
      'Game Accounts & Items',
      'Other',
    ],
    fields: [
      MarketplaceField('delivery', 'Delivery'),
      MarketplaceField('license', 'License'),
    ],
  ),
  MarketplaceCategory(
    label: 'Software, SaaS & Apps',
    subcategories: [
      'Licenses',
      'SaaS Accounts',
      'Mobile Apps',
      'Desktop Software',
      'Other',
    ],
    fields: [
      MarketplaceField('delivery', 'Delivery'),
      MarketplaceField('license', 'License'),
    ],
  ),
  MarketplaceCategory(
    label: 'Code & Repositories',
    subcategories: [
      'GitHub Repositories',
      'Source Code',
      'Development Tools',
      'Domains',
      'Other',
    ],
    fields: [
      MarketplaceField('repo', 'Repository / Demo URL'),
      MarketplaceField('license', 'License'),
    ],
  ),
  MarketplaceCategory(
    label: 'Real Estate',
    subcategories: [
      'Houses for Sale',
      'Apartments for Sale',
      'Land & Plots',
      'Commercial Space',
      'Rentals',
      'Other',
    ],
    fields: [
      MarketplaceField('size', 'Size / Area'),
      MarketplaceField('availability', 'Availability'),
    ],
  ),
  // Vehicles — divided into the ten vehicle classes, each with its own
  // detailed form (cars get the full specification set).
  MarketplaceCategory(
    label: 'Vehicles',
    subcategories: [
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
    ],
    fields: _genericVehicleFields,
    subcategoryFields: {
      'Cars': _carFields,
      'Motorcycles': _motorcycleFields,
      'Trucks': _truckFields,
      'Vans': _vanFields,
      'Buses': _genericVehicleFields,
      'Trailers': _genericVehicleFields,
      'Boats & Watercraft': _boatFields,
      'Construction Machinery': _machineryFields,
      'Agricultural Machinery': _machineryFields,
      'Vehicle Parts & Accessories': _vehiclePartFields,
    },
  ),
  MarketplaceCategory(
    label: 'Vehicles & Parts',
    subcategories: [
      'Cars',
      'Motorcycles',
      'Trucks & Vans',
      'Parts & Accessories',
      'Bicycles & Scooters',
      'Other',
    ],
    fields: [
      MarketplaceField('year', 'Year'),
      MarketplaceField('mileage', 'Mileage'),
      MarketplaceField('condition', 'Condition'),
    ],
  ),
  MarketplaceCategory(
    label: 'Rentals & Equipment',
    subcategories: [
      'Tools & Machinery',
      'Vehicles for Rent',
      'Spaces for Rent',
      'Cameras & Gear',
      'Other',
    ],
    fields: [
      MarketplaceField('rental_period', 'Rental period'),
      MarketplaceField('deposit', 'Deposit'),
    ],
  ),
  MarketplaceCategory(
    label: 'Electronics',
    subcategories: [
      'Phones & Tablets',
      'Computers & Laptops',
      'Audio & Video',
      'Gaming',
      'Smart Home',
      'Other',
    ],
    fields: [
      MarketplaceField('brand', 'Brand'),
      MarketplaceField('condition', 'Condition'),
    ],
  ),
  MarketplaceCategory(
    label: 'Fashion, Home & Collectibles',
    subcategories: [
      'Clothing & Shoes',
      'Furniture & Home',
      'Collectibles & Trading Cards',
      'Jewelry & Watches',
      'Art & Antiques',
      'Other',
    ],
    fields: [
      MarketplaceField('condition', 'Condition'),
      MarketplaceField('ships_from', 'Ships from'),
    ],
  ),
  MarketplaceCategory(
    label: 'Digital Services',
    subcategories: [
      'eSIM Plans',
      'Phone Numbers',
      'Accounts & Subscriptions',
      'Other',
    ],
    fields: [
      MarketplaceField('delivery', 'Delivery'),
      MarketplaceField('validity', 'Validity'),
    ],
  ),
  // Referral codes and links for platforms/services — a separate category.
  MarketplaceCategory(
    label: 'Referral Codes',
    subcategories: [
      'Crypto & Exchanges',
      'Banking & Payments',
      'Shopping & Cashback',
      'Gaming & Apps',
      'Other',
    ],
    fields: [
      MarketplaceField('platform', 'Platform / Service'),
      MarketplaceField('referral_code', 'Referral Code'),
      MarketplaceField('referral_link', 'Referral Link'),
      MarketplaceField('reward', 'Reward / Benefit'),
      MarketplaceField('buyer_reward', 'Buyer Reward'),
      MarketplaceField('seller_reward', 'Seller Reward'),
      MarketplaceField('terms', 'Terms and Conditions',
          kind: MarketplaceFieldKind.multiline),
      MarketplaceField('expiration', 'Expiration Date'),
    ],
  ),
  // P2P SMS OTP — offers for SMS services agreed privately over the existing
  // Marketplace chat. No phone numbers are published in the listing.
  MarketplaceCategory(
    label: 'P2P SMS OTP',
    subcategories: [
      'SMS Verification Service',
      'Bulk SMS',
      'SMS Testing & Sandbox',
      'Other',
    ],
    fields: [
      MarketplaceField('service_name', 'Service Name'),
      MarketplaceField('platform', 'Platform / Service'),
      MarketplaceField('availability', 'Availability'),
      MarketplaceField('terms', 'Terms of Service',
          kind: MarketplaceFieldKind.multiline),
      MarketplaceField('additional_info', 'Additional Information',
          kind: MarketplaceFieldKind.multiline),
    ],
  ),
  MarketplaceCategory(
    label: 'Physical Goods',
    subcategories: [
      'Other Physical Goods',
      'Tools & DIY',
      'Sports & Outdoor',
      'Kids & Toys',
    ],
    fields: [
      MarketplaceField('condition', 'Condition'),
      MarketplaceField('ships_from', 'Ships from'),
    ],
  ),
  MarketplaceCategory(
    label: 'Other',
    subcategories: [
      'Other Physical Goods',
      'Other Digital Goods',
      'Other Services',
    ],
  ),
];

/// Main category labels (used by dropdowns and filters).
final List<String> kMarketplaceCategories =
    kMarketplaceTaxonomy.map((c) => c.label).toList(growable: false);

/// Returns the taxonomy entry for a main category label (or null).
MarketplaceCategory? marketplaceCategory(String label) {
  for (final c in kMarketplaceTaxonomy) {
    if (c.label == label) return c;
  }
  return null;
}

/// Subcategories for a main category label.
List<String> marketplaceSubcategories(String label) =>
    marketplaceCategory(label)?.subcategories ?? const [];

/// Extra fields for a main category label, or for a specific subcategory when
/// that subcategory has its own detailed form (e.g. Cars → full car form).
List<MarketplaceField> marketplaceFields(String label, {String? subcategory}) {
  final category = marketplaceCategory(label);
  if (category == null) return const [];
  if (subcategory != null) {
    final sub = category.subcategoryFields[subcategory];
    if (sub != null) return sub;
  }
  return category.fields;
}

/// Keys of the fields a listing of [category]/[subcategory] can carry: the
/// form fields plus the fields of any other subcategory of the same category
/// (so editing an old listing never shows an unknown attribute as raw text).
Set<String> marketplaceAttributeKeys(String category, {String? subcategory}) {
  final entry = marketplaceCategory(category);
  final keys = <String>{};
  if (entry == null) return keys;
  for (final f in entry.fields) {
    keys.add(f.key);
  }
  for (final list in entry.subcategoryFields.values) {
    for (final f in list) {
      keys.add(f.key);
    }
  }
  return keys;
}

/// Human label for an attribute key inside a category (falls back to key).
String marketplaceAttributeLabel(String category, String key) {
  final entry = marketplaceCategory(category);
  if (entry != null) {
    for (final f in entry.fields) {
      if (f.key == key) return f.label;
    }
    for (final list in entry.subcategoryFields.values) {
      for (final f in list) {
        if (f.key == key) return f.label;
      }
    }
  }
  return key;
}

/// Maps a legacy category label (listings published before the taxonomy was
/// introduced) onto the closest main category. Unknown labels are returned
/// unchanged so they still appear under the "Other" filter bucket.
const Map<String, String> kLegacyCategoryAliases = {
  'Services': 'Freelance & Professional Services',
  'Digital Goods': 'Digital Products & Content',
  'Collectibles': 'Fashion, Home & Collectibles',
  'eSIM': 'Digital Services',
  'Phone Numbers': 'Digital Services',
  // Listings published under the old combined category are grouped with the
  // new Vehicles category; they keep their stored label and stay editable.
  'Vehicles & Parts': 'Vehicles',
  'Vehicles': 'Vehicles',
};

String normalizeMainCategory(String label) =>
    kLegacyCategoryAliases[label] ?? label;
