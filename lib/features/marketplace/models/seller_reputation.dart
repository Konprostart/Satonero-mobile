/// Global, backend-verified reputation of a Marketplace seller.
///
/// This is NOT a local rating: the aggregate comes from the Marketplace backend
/// and every rating behind it is anchored to a completed Satonero Order. The
/// model carries only the public figures — never a rater's identity, never an
/// order id — so displaying it cannot leak who bought from or rated the seller.
class SellerReputation {
  /// The seller's public identity pubkey (the listing author).
  final String pubkey;

  /// Number of verified ratings.
  final int count;

  /// Average rating in the 1..5 range (0.0 when [count] is 0).
  final double average;

  /// Counts per rating value, index 0 = 1 star .. index 4 = 5 stars.
  final List<int> distribution;

  const SellerReputation({
    required this.pubkey,
    required this.count,
    required this.average,
    required this.distribution,
  });

  bool get hasRatings => count > 0;

  /// Average rounded to one decimal for display.
  String get averageLabel => average.toStringAsFixed(1);

  /// Parses the backend JSON (`{pubkey, count, average, distribution}`).
  /// Missing/invalid fields degrade to a zeroed reputation rather than throwing:
  /// a malformed payload must never crash the listing screen.
  factory SellerReputation.fromJson(Map<String, dynamic> json) {
    final pubkey = (json['pubkey'] ?? '').toString();
    final count = (json['count'] as num?)?.toInt() ?? 0;
    final average = (json['average'] as num?)?.toDouble() ?? 0.0;
    final dist = <int>[];
    final raw = json['distribution'];
    if (raw is List) {
      for (final v in raw) {
        dist.add((v as num?)?.toInt() ?? 0);
      }
    }
    while (dist.length < 5) {
      dist.add(0);
    }
    return SellerReputation(
      pubkey: pubkey,
      count: count,
      average: average,
      distribution: dist.sublist(0, 5),
    );
  }

  /// The empty reputation used when the backend reports no ratings or is
  /// unavailable. Never claims an average.
  static SellerReputation empty(String pubkey) => SellerReputation(
        pubkey: pubkey,
        count: 0,
        average: 0.0,
        distribution: const [0, 0, 0, 0, 0],
      );

  @override
  bool operator ==(Object other) =>
      other is SellerReputation &&
      other.pubkey == pubkey &&
      other.count == count &&
      other.average == average &&
      _listEquals(other.distribution, distribution);

  @override
  int get hashCode => Object.hash(pubkey, count, average, Object.hashAll(distribution));

  static bool _listEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

/// Validates a rating the user wants to give a seller (1..5).
/// Returns the rating when valid, or null when it is not.
int? validSellerRating(int rating) =>
    (rating >= 1 && rating <= 5) ? rating : null;
