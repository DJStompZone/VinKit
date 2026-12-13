import 'dart:js_interop';

import 'package:vinkit_app/services/vin_history_storage.dart';

@JS('window.localStorage')
external _BrowserStorage? get _localStorage;

extension type _BrowserStorage._(JSObject _) implements JSObject {
  external JSString? getItem(JSString key);
  external void setItem(JSString key, JSString value);
  external void removeItem(JSString key);
}

/// Browser `localStorage`-backed [VinHistoryStorage] for Flutter Web builds.
class WebVinHistoryStorage implements VinHistoryStorage {
  /// Creates a [WebVinHistoryStorage] using [storageKey].
  const WebVinHistoryStorage({this.storageKey = 'vinkit_vin_history_v1'});

  /// Key under `window.localStorage` storing the serialized history array.
  final String storageKey;

  @override
  Future<String?> readRawJson() async {
    try {
      return _localStorage?.getItem(storageKey.toJS)?.toDart;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> writeRawJson(String rawJson) async {
    try {
      _localStorage?.setItem(storageKey.toJS, rawJson.toJS);
    } catch (_) {}
  }

  @override
  Future<void> delete() async {
    try {
      _localStorage?.removeItem(storageKey.toJS);
    } catch (_) {}
  }
}

/// Creates a [WebVinHistoryStorage] instance on web platforms.
VinHistoryStorage createVinHistoryStorageImpl() => const WebVinHistoryStorage();
