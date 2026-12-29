/// Marketplace taxonomy: main categories, subcategories and the extra fields a
/// listing shows for each main category.
///
/// The taxonomy is a plain const list — extending it only means adding an
/// entry here. The same structure drives listing creation, the category
/// filter and the card/detail labels.
library;

/// One extra field requested for a category (short label + input key).
class MarketplaceField {
  final String key;
  final String label;

  const MarketplaceField(this.key, this.label);
}

/// A main category with its subcategories and the category-specific fields.
class MarketplaceCategory {
  final String label;
  final List<String> subcategories;
  final List<MarketplaceField> fields;

  const MarketplaceCategory({
    required this.label,
    this.subcategories = const [],
    this.fields = const [],
  });
}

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

/// Extra fields for a main category label.
List<MarketplaceField> marketplaceFields(String label) =>
    marketplaceCategory(label)?.fields ?? const [];

/// Maps a legacy category label (listings published before the taxonomy was
/// introduced) onto the closest main category. Unknown labels are returned
/// unchanged so they still appear under the "Other" filter bucket.
const Map<String, String> kLegacyCategoryAliases = {
  'Services': 'Freelance & Professional Services',
  'Digital Goods': 'Digital Products & Content',
  'Collectibles': 'Fashion, Home & Collectibles',
  'eSIM': 'Digital Services',
  'Phone Numbers': 'Digital Services',
  'Vehicles': 'Vehicles & Parts',
};

String normalizeMainCategory(String label) =>
    kLegacyCategoryAliases[label] ?? label;
