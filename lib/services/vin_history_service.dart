import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:vinkit_app/models/vin_history_entry.dart';
import 'package:vinkit_app/models/vin_lookup_result.dart';
import 'package:vinkit_app/services/vin_history_storage.dart';

/// Manages the persisted list of previously searched VINs in reverse
/// chronological order, supporting deduplication, removal, and full clearing.
class VinHistoryService extends ChangeNotifier {
  /// Creates a [VinHistoryService] backed by [storage].
  VinHistoryService({
    VinHistoryStorage? storage,
    this.maxEntries = defaultMaxEntries,
    List<VinHistoryEntry>? initialEntries,
  }) : _storage = storage ?? createPlatformVinHistoryStorage() {
    if (initialEntries != null) {
      _entries.addAll(initialEntries.take(maxEntries));
      _isLoaded = true;
    }
  }

  /// Default maximum number of VIN history entries retained locally.
  static const int defaultMaxEntries = 50;

  final VinHistoryStorage _storage;

  /// Maximum number of history entries retained before trimming the oldest.
  final int maxEntries;

  final List<VinHistoryEntry> _entries = <VinHistoryEntry>[];
  Future<void>? _inFlightLoad;
  bool _isLoaded = false;
  bool _disposed = false;

  /// Unmodifiable list of saved VIN searches ordered from newest to oldest.
  List<VinHistoryEntry> get entries =>
      List<VinHistoryEntry>.unmodifiable(_entries);

  /// Whether no VIN searches are currently stored in history.
  bool get isEmpty => _entries.isEmpty;

  /// Number of saved VIN searches currently in history.
  int get count => _entries.length;

  /// Whether persisted history has been loaded from storage.
  bool get isLoaded => _isLoaded;

  /// Loads persisted VIN history entries from [_storage] if not already loaded.
  Future<void> load() {
    if (_isLoaded || _disposed) {
      return Future<void>.value();
    }
    return _inFlightLoad ??= _performLoad();
  }

  Future<void> _performLoad() async {
    try {
      final rawJson = await _storage.readRawJson();
      if (_disposed) {
        return;
      }
      if (rawJson != null && rawJson.trim().isNotEmpty) {
        final decoded = jsonDecode(rawJson);
        if (decoded is List) {
          final parsed = <VinHistoryEntry>[];
          final seenVins = <String>{};
          for (final item in decoded) {
            if (item is Map) {
              final map = item.map(
                (key, value) => MapEntry(key.toString(), value),
              );
              final entry = VinHistoryEntry.fromJson(map);
              if (entry.storageKey.isNotEmpty && seenVins.add(entry.storageKey)) {
                parsed.add(entry);
              }
            }
          }
          parsed.sort((a, b) => b.searchedAt.compareTo(a.searchedAt));
          for (final existing in _entries) {
            if (seenVins.add(existing.storageKey)) {
              parsed.add(existing);
            }
          }
          parsed.sort((a, b) => b.searchedAt.compareTo(a.searchedAt));
          _entries
            ..clear()
            ..addAll(parsed.take(maxEntries));
        }
      }
    } catch (_) {}

    _isLoaded = true;
    _inFlightLoad = null;
    _notify();
  }

  /// Records a successful [VinLookupResult] at the top of search history,
  /// updating any prior entry for the same VIN.
  Future<void> recordLookup(
    VinLookupResult result, {
    DateTime? searchedAt,
  }) async {
    await recordEntry(
      VinHistoryEntry.fromLookupResult(result, searchedAt: searchedAt),
    );
  }

  /// Inserts or promotes [entry] to the front of search history and persists it.
  Future<void> recordEntry(VinHistoryEntry entry) async {
    if (_disposed || entry.storageKey.isEmpty) {
      return;
    }
    final normalizedEntry = VinHistoryEntry(
      vin: entry.vin.trim().toUpperCase(),
      plate: entry.plate?.trim().toUpperCase(),
      plateState: entry.plateState?.trim().toUpperCase(),
      searchedAt: entry.searchedAt.toUtc(),
      vehicleTitle: entry.vehicleTitle,
      engine: entry.engine,
      primaryOilSummary: entry.primaryOilSummary,
    );

    _entries.removeWhere(
      (existing) => existing.storageKey == normalizedEntry.storageKey,
    );
    _entries.insert(0, normalizedEntry);
    if (_entries.length > maxEntries) {
      _entries.removeRange(maxEntries, _entries.length);
    }
    _isLoaded = true;
    _notify();
    await _persist();
  }

  /// Removes a single saved entry matching [identifier] (either a VIN or a
  /// canonical [VinHistoryEntry.storageKey]) from history and persists.
  Future<bool> removeEntry(String identifier) async {
    if (_disposed) {
      return false;
    }
    final normalizedKey = identifier.trim().toUpperCase();
    final beforeCount = _entries.length;
    _entries.removeWhere(
      (entry) =>
          entry.storageKey == normalizedKey || entry.vin == normalizedKey,
    );
    if (_entries.length == beforeCount) {
      return false;
    }
    _notify();
    if (_entries.isEmpty) {
      await _storage.delete();
    } else {
      await _persist();
    }
    return true;
  }

  /// Removes all saved VIN search history entries and clears persisted storage.
  /// Returns the number of cleared entries.
  Future<int> clearHistory() async {
    if (_disposed) {
      return 0;
    }
    final removedCount = _entries.length;
    _entries.clear();
    _isLoaded = true;
    _notify();
    await _storage.delete();
    return removedCount;
  }

  Future<void> _persist() async {
    try {
      final encoded = jsonEncode(
        _entries.map((entry) => entry.toJson()).toList(growable: false),
      );
      await _storage.writeRawJson(encoded);
    } catch (_) {}
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
