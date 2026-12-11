class NeighborQuote {
  const NeighborQuote({
    required this.id,
    required this.rating,
    required this.comment,
    required this.name,
    required this.societyName,
  });

  final String id;
  final int rating;
  final String comment;
  final String name;
  final String societyName;

  factory NeighborQuote.fromJson(Map<String, dynamic> json) {
    return NeighborQuote(
      id: json['id']?.toString() ?? '',
      rating: (json['rating'] as num?)?.round() ?? 0,
      comment: json['comment']?.toString().trim() ?? '',
      name: json['name']?.toString().trim().isNotEmpty == true
          ? json['name'].toString().trim()
          : 'Neighbor',
      societyName: json['societyName']?.toString().trim() ?? '',
    );
  }
}

class NeighborQuotes {
  const NeighborQuotes({
    required this.visible,
    required this.cityKey,
    required this.cityLabel,
    this.ratingAverage,
    required this.reviewCount,
    required this.quotedCount,
    required this.quotes,
  });

  final bool visible;
  final String cityKey;
  final String cityLabel;
  final double? ratingAverage;
  final int reviewCount;
  final int quotedCount;
  final List<NeighborQuote> quotes;

  bool get shouldShow => visible && quotes.isNotEmpty;

  factory NeighborQuotes.fromJson(Map<String, dynamic> json) {
    final raw = json['quotes'];
    final quotes = <NeighborQuote>[];
    if (raw is List) {
      for (final row in raw) {
        if (row is Map) {
          quotes.add(NeighborQuote.fromJson(Map<String, dynamic>.from(row)));
        }
      }
    }
    final visible = json['visible'] == true && quotes.isNotEmpty;
    return NeighborQuotes(
      visible: visible,
      cityKey: json['cityKey']?.toString() ?? '',
      cityLabel: json['cityLabel']?.toString() ?? '',
      ratingAverage: (json['ratingAverage'] as num?)?.toDouble(),
      reviewCount: (json['reviewCount'] as num?)?.round() ?? 0,
      quotedCount: (json['quotedCount'] as num?)?.round() ?? 0,
      quotes: visible ? quotes : const [],
    );
  }
}
