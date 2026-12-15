import 'package:vinkit_app/models/vin_lookup_result.dart';

/// Abstraction for license plate lookup backends so the UI and controller
/// remain decoupled from a specific HTTP provider or transport.
abstract interface class PlateLookupService {
  /// Fetches decoded vehicle, oil, and fluid specifications for [plate] and
  /// US [state] code.
  Future<VinLookupResult> lookupPlate({
    required String plate,
    required String state,
  });

  /// Releases any underlying HTTP or transport resources.
  void dispose();
}
