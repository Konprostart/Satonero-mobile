import 'package:flutter/widgets.dart';
import 'package:satonero_mobile/features/marketplace/models/marketplace_categories.dart';
import 'package:satonero_mobile/generated/l10n.dart';

/// Display-only localization for the Marketplace taxonomy.
///
/// Canonical values (category labels, subcategory labels, option values and
/// attribute keys) stay exactly as written in `marketplace_categories.dart` —
/// they are what listings store in the Nostr event. These helpers map those
/// canonical values to localized text for the UI only.
String marketplaceCategoryLabel(BuildContext context, String category) {
  final s = S.of(context)!;
  switch (category) {
    case 'Freelance & Professional Services':
      return s.marketCatFreelance;
    case 'Crypto & Bitcoin':
      return s.marketCatCrypto;
    case 'Digital Products & Content':
      return s.marketCatDigitalProducts;
    case 'Software, SaaS & Apps':
      return s.marketCatSoftware;
    case 'Code & Repositories':
      return s.marketCatCode;
    case 'Real Estate':
      return s.marketCatRealEstate;
    case 'Vehicles':
      return s.marketCatVehicles;
    case 'Vehicles & Parts':
      return s.marketCatVehiclesParts;
    case 'Rentals & Equipment':
      return s.marketCatRentals;
    case 'Electronics':
      return s.marketCatElectronics;
    case 'Fashion, Home & Collectibles':
      return s.marketCatFashion;
    case 'Digital Services':
      return s.marketCatDigitalServices;
    case 'Referral Codes':
      return s.marketCatReferralCodes;
    case 'P2P SMS OTP':
      return s.marketCatP2pSmsOtp;
    case 'Physical Goods':
      return s.marketCatPhysicalGoods;
    case 'Other':
      return s.marketCatOther;
    default:
      return category;
  }
}

String marketplaceSubcategoryLabel(BuildContext context, String subcategory) {
  final s = S.of(context)!;
  switch (subcategory) {
    // Vehicles
    case 'Cars':
      return s.marketSubCars;
    case 'Motorcycles':
      return s.marketSubMotorcycles;
    case 'Trucks':
      return s.marketSubTrucks;
    case 'Vans':
      return s.marketSubVans;
    case 'Buses':
      return s.marketSubBuses;
    case 'Trailers':
      return s.marketSubTrailers;
    case 'Boats & Watercraft':
      return s.marketSubBoats;
    case 'Construction Machinery':
      return s.marketSubConstructionMachinery;
    case 'Agricultural Machinery':
      return s.marketSubAgriculturalMachinery;
    case 'Vehicle Parts & Accessories':
      return s.marketSubVehicleParts;
    // Referral Codes / P2P SMS OTP
    case 'Crypto & Exchanges':
      return s.marketSubCryptoExchanges;
    case 'Banking & Payments':
      return s.marketSubBankingPayments;
    case 'Shopping & Cashback':
      return s.marketSubShoppingCashback;
    case 'Gaming & Apps':
      return s.marketSubGamingApps;
    case 'SMS Verification Service':
      return s.marketSubSmsVerification;
    case 'Bulk SMS':
      return s.marketSubBulkSms;
    case 'SMS Testing & Sandbox':
      return s.marketSubSmsTesting;
    default:
      return subcategory;
  }
}

/// Localized label of one attribute field (falls back to the canonical label).
String marketplaceFieldLabel(BuildContext context, MarketplaceField field) {
  final s = S.of(context)!;
  switch (field.key) {
    case 'make':
      return s.marketAttrMake;
    case 'model':
      return s.marketAttrModel;
    case 'year':
      return s.marketAttrYear;
    case 'mileage':
      return s.marketAttrMileage;
    case 'fuel_type':
      return s.marketAttrFuelType;
    case 'transmission':
      return s.marketAttrTransmission;
    case 'color':
      return s.marketAttrColor;
    case 'engine_capacity':
      return s.marketAttrEngineCapacity;
    case 'engine_power':
      return s.marketAttrEnginePower;
    case 'body_type':
      return s.marketAttrBodyType;
    case 'drivetrain':
      return s.marketAttrDrivetrain;
    case 'doors':
      return s.marketAttrDoors;
    case 'seats':
      return s.marketAttrSeats;
    case 'previous_owners':
      return s.marketAttrPreviousOwners;
    case 'condition':
      return s.marketAttrCondition;
    case 'service_history':
      return s.marketAttrServiceHistory;
    case 'inspection':
      return s.marketAttrInspection;
    case 'registration':
      return s.marketAttrRegistration;
    case 'accident_history':
      return s.marketAttrAccidentHistory;
    case 'damage_info':
      return s.marketAttrDamageInfo;
    case 'motorcycle_type':
      return s.marketAttrMotorcycleType;
    case 'axle_configuration':
      return s.marketAttrAxleConfig;
    case 'max_load':
      return s.marketAttrMaxLoad;
    case 'gross_weight':
      return s.marketAttrGrossWeight;
    case 'cab_type':
      return s.marketAttrCabType;
    case 'cargo_capacity':
      return s.marketAttrCargoCapacity;
    case 'boat_type':
      return s.marketAttrBoatType;
    case 'length':
      return s.marketAttrLength;
    case 'engine_type':
      return s.marketAttrEngineType;
    case 'engine_hours':
      return s.marketAttrEngineHours;
    case 'hull_material':
      return s.marketAttrHullMaterial;
    case 'equipment':
      return s.marketAttrEquipment;
    case 'operating_hours':
      return s.marketAttrOperatingHours;
    case 'power':
      return s.marketAttrPower;
    case 'machine_type':
      return s.marketAttrMachineType;
    case 'part_type':
      return s.marketAttrPartType;
    case 'compatible_make':
      return s.marketAttrCompatibleMake;
    case 'compatible_model':
      return s.marketAttrCompatibleModel;
    case 'part_number':
      return s.marketAttrPartNumber;
    case 'platform':
      return s.marketAttrPlatform;
    case 'referral_code':
      return s.marketAttrReferralCode;
    case 'referral_link':
      return s.marketAttrReferralLink;
    case 'reward':
      return s.marketAttrReward;
    case 'buyer_reward':
      return s.marketAttrBuyerReward;
    case 'seller_reward':
      return s.marketAttrSellerReward;
    case 'terms':
      return s.marketAttrTerms;
    case 'expiration':
      return s.marketAttrExpiration;
    case 'service_name':
      return s.marketAttrServiceName;
    case 'availability':
      return s.marketAttrAvailability;
    case 'additional_info':
      return s.marketAttrAdditionalInfo;
    default:
      return field.label;
  }
}

/// Localized display of an option value stored in an attribute (e.g. the
/// fuel type 'Diesel'); falls back to the canonical value.
String marketplaceOptionLabel(BuildContext context, String option) {
  final s = S.of(context)!;
  switch (option) {
    case 'Petrol':
      return s.marketOptPetrol;
    case 'Diesel':
      return s.marketOptDiesel;
    case 'Hybrid':
      return s.marketOptHybrid;
    case 'Plug-in Hybrid':
      return s.marketOptPlugInHybrid;
    case 'Electric':
      return s.marketOptElectric;
    case 'LPG':
      return s.marketOptLpg;
    case 'Manual':
      return s.marketOptManual;
    case 'Automatic':
      return s.marketOptAutomatic;
    case 'Semi-automatic':
      return s.marketOptSemiAutomatic;
    case 'Sedan':
      return s.marketOptSedan;
    case 'Hatchback':
      return s.marketOptHatchback;
    case 'Estate':
      return s.marketOptEstate;
    case 'SUV':
      return s.marketOptSuv;
    case 'Coupe':
      return s.marketOptCoupe;
    case 'Convertible':
      return s.marketOptConvertible;
    case 'Pickup':
      return s.marketOptPickup;
    case 'Van':
      return s.marketOptVan;
    case 'New':
      return s.marketOptNew;
    case 'Used - excellent':
      return s.marketOptUsedExcellent;
    case 'Used - good':
      return s.marketOptUsedGood;
    case 'Used - fair':
      return s.marketOptUsedFair;
    case 'For parts':
      return s.marketOptForParts;
    default:
      return option;
  }
}

/// Looks up a field for a category+key (used by detail and filters).
MarketplaceField? findMarketplaceField(String category, String key) {
  final entry = marketplaceCategory(category);
  if (entry == null) return null;
  for (final f in entry.fields) {
    if (f.key == key) return f;
  }
  for (final list in entry.subcategoryFields.values) {
    for (final f in list) {
      if (f.key == key) return f;
    }
  }
  return null;
}
