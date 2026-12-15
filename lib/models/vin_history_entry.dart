import 'package:vinkit_app/models/json_parsers.dart';
import 'package:vinkit_app/models/vin_lookup_result.dart';

/// Immutable record representing a previously searched VIN or license plate
/// and its key decoded vehicle summary for quick recall from search history.
class VinHistoryEntry {
  /// Creates a [VinHistoryEntry].
  const VinHistoryEntry({
    required this.vin,
    required this.searchedAt,
    this.plate,
    this.plateState,
    this.vehicleTitle = '',
    this.engine = '',
    this.primaryOilSummary = '',
  });

  /// Creates a [VinHistoryEntry] from a decoded [VinLookupResult].
  factory VinHistoryEntry.fromLookupResult(
    VinLookupResult result, {
    DateTime? searchedAt,
  }) {
    final oilParts = <String>[
      if (result.primaryOilViscosity != null) result.primaryOilViscosity!,
      if (result.primaryOilCapacityLabel != null)
        result.primaryOilCapacityLabel!,
    ];

    return VinHistoryEntry(
      vin: result.vin.trim().toUpperCase(),
      plate: result.isPlateLookup ? result.plate!.trim().toUpperCase() : null,
      plateState: result.isPlateLookup
          ? result.plateState?.trim().toUpperCase()
          : null,
      searchedAt: (searchedAt ?? DateTime.now()).toUtc(),
      vehicleTitle: result.vehicle.displayTitle,
      engine: result.vehicle.engine.trim(),
      primaryOilSummary: oilParts.join(' • '),
    );
  }

  /// Deserializes a [VinHistoryEntry] from a persisted JSON map.
  factory VinHistoryEntry.fromJson(Map<String, dynamic> json) {
    final rawVin = JsonParsers.readString(json, 'vin').toUpperCase();
    final rawPlate = JsonParsers.readString(json, 'plate').toUpperCase();
    final rawPlateState = JsonParsers.readString(
      json,
      'plate_state',
    ).toUpperCase();
    final rawTimestamp = JsonParsers.readString(json, 'searched_at');
    final parsedDate =
        DateTime.tryParse(rawTimestamp)?.toUtc() ??
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);

    return VinHistoryEntry(
      vin: rawVin,
      plate: rawPlate.isNotEmpty ? rawPlate : null,
      plateState: rawPlateState.isNotEmpty ? rawPlateState : null,
      searchedAt: parsedDate,
      vehicleTitle: JsonParsers.readString(json, 'vehicle_title'),
      engine: JsonParsers.readString(json, 'engine'),
      primaryOilSummary: JsonParsers.readString(json, 'primary_oil_summary'),
    );
  }

  /// Normalized 17-character VIN, or empty string for license plate searches.
  final String vin;

  /// Normalized license plate number when this entry was a plate search.
  final String? plate;

  /// Two-letter US state code when this entry was a plate search.
  final String? plateState;

  /// UTC timestamp of when this vehicle was most recently searched.
  final DateTime searchedAt;

  /// Human-readable vehicle title (for example, `2022 Ford Explorer ST`).
  final String vehicleTitle;

  /// Decoded engine description when available.
  final String engine;

  /// Concise primary motor oil viscosity and capacity summary when available.
  final String primaryOilSummary;

  /// Whether this history entry represents a license plate search.
  bool get isPlateEntry => plate != null && plate!.trim().isNotEmpty;

  /// Unique canonical key used for deduplication and single-entry removal.
  String get storageKey {
    if (isPlateEntry) {
      final stateCode = plateState?.trim().toUpperCase() ?? '';
      final plateNum = plate!.trim().toUpperCase();
      return 'PLATE:$stateCode:$plateNum';
    }
    return vin.trim().toUpperCase();
  }

  /// Display identifier shown in the history list (`MO • ABC123` or 17-char VIN).
  String get displayIdentifier {
    if (isPlateEntry) {
      final stateCode = plateState?.trim().toUpperCase() ?? '';
      final plateNum = plate!.trim().toUpperCase();
      return stateCode.isNotEmpty ? '$stateCode • $plateNum' : plateNum;
    }
    return vin;
  }

  /// Human-readable title with a fallback when vehicle metadata is unavailable.
  String get displayTitle =>
      vehicleTitle.trim().isNotEmpty ? vehicleTitle.trim() : 'Decoded Vehicle';

  /// Returns `true` when [query] matches this entry's VIN, plate, state, title,
  /// engine, or oil summary.
  bool matchesQuery(String query) {
    final trimmed = query.trim().toLowerCase();
    if (trimmed.isEmpty) {
      return true;
    }
    return vin.toLowerCase().contains(trimmed) ||
        (plate?.toLowerCase().contains(trimmed) ?? false) ||
        (plateState?.toLowerCase().contains(trimmed) ?? false) ||
        displayIdentifier.toLowerCase().contains(trimmed) ||
        vehicleTitle.toLowerCase().contains(trimmed) ||
        engine.toLowerCase().contains(trimmed) ||
        primaryOilSummary.toLowerCase().contains(trimmed);
  }

  /// Serializes this entry into a JSON-compatible map for local persistence.
  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'vin': vin,
      if (plate != null && plate!.isNotEmpty) 'plate': plate,
      if (plateState != null && plateState!.isNotEmpty)
        'plate_state': plateState,
      'searched_at': searchedAt.toUtc().toIso8601String(),
      'vehicle_title': vehicleTitle,
      'engine': engine,
      'primary_oil_summary': primaryOilSummary,
    };
  }
}
