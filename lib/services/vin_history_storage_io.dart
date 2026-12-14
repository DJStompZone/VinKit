import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:vinkit_app/services/vin_history_storage.dart';

/// File-backed [VinHistoryStorage] persisting VIN history in the platform's
/// application support directory across Android, iOS, macOS, Windows, and Linux.
class FileVinHistoryStorage implements VinHistoryStorage {
  /// Creates a [FileVinHistoryStorage] with an optional custom [fileName].
  FileVinHistoryStorage({this.fileName = 'vinkit_vin_history.json'});

  /// Target file name inside the application support directory.
  final String fileName;

  Future<File?> _resolveFile() async {
    try {
      final directory = await getApplicationSupportDirectory();
      if (!await directory.exists()) {
        await directory.create(recursive: true);
      }
      return File('${directory.path}${Platform.pathSeparator}$fileName');
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    } on FileSystemException {
      return null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<String?> readRawJson() async {
    final file = await _resolveFile();
    if (file == null) {
      return null;
    }
    try {
      if (!await file.exists()) {
        return null;
      }
      return await file.readAsString();
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> writeRawJson(String rawJson) async {
    final file = await _resolveFile();
    if (file == null) {
      return;
    }
    try {
      await file.writeAsString(rawJson, flush: true);
    } catch (_) {}
  }

  @override
  Future<void> delete() async {
    final file = await _resolveFile();
    if (file == null) {
      return;
    }
    try {
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {}
  }
}

/// Creates a [FileVinHistoryStorage] instance on native IO platforms.
VinHistoryStorage createVinHistoryStorageImpl() => FileVinHistoryStorage();
