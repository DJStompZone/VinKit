import 'package:vinkit_app/services/vin_history_storage.dart';

/// Fallback [VinHistoryStorage] factory for platforms without IO or JS interop.
VinHistoryStorage createVinHistoryStorageImpl() => InMemoryVinHistoryStorage();
