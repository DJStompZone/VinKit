import 'package:vinkit_app/services/vin_history_storage_stub.dart'
    if (dart.library.io) 'package:vinkit_app/services/vin_history_storage_io.dart'
    if (dart.library.js_interop) 'package:vinkit_app/services/vin_history_storage_web.dart';

/// Persistence contract for storing serialized VIN search history payloads.
abstract interface class VinHistoryStorage {
  /// Reads the persisted raw JSON string, or `null` if no history exists.
  Future<String?> readRawJson();

  /// Persists [rawJson] as the latest serialized history payload.
  Future<void> writeRawJson(String rawJson);

  /// Deletes any persisted history payload.
  Future<void> delete();
}

/// Volatile in-memory [VinHistoryStorage] used for unit tests and unsupported
/// environments.
class InMemoryVinHistoryStorage implements VinHistoryStorage {
  /// Creates an [InMemoryVinHistoryStorage] with optional [initialJson].
  InMemoryVinHistoryStorage({String? initialJson}) : _rawJson = initialJson;

  String? _rawJson;

  @override
  Future<String?> readRawJson() async => _rawJson;

  @override
  Future<void> writeRawJson(String rawJson) async {
    _rawJson = rawJson;
  }

  @override
  Future<void> delete() async {
    _rawJson = null;
  }
}

/// Creates the default [VinHistoryStorage] implementation for the active
/// platform (application support file on IO platforms, `localStorage` on web).
VinHistoryStorage createPlatformVinHistoryStorage() =>
    createVinHistoryStorageImpl();
