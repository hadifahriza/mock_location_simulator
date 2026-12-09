import '../entities/geo_point.dart';

/// A place returned by a search.
class PlaceSuggestion {
  /// Creates a suggestion.
  const PlaceSuggestion({
    required this.name,
    required this.description,
    required this.point,
  });

  /// Short name, for example "Monas".
  final String name;

  /// Full address or context line.
  final String description;

  /// Location of the place.
  final GeoPoint point;
}

/// Looks up places and addresses for the search bar.
abstract interface class PlaceSearchService {
  /// Returns up to a few suggestions for [query]. When [near] is given,
  /// results close to it are preferred.
  Future<List<PlaceSuggestion>> search(String query, {GeoPoint? near});
}
