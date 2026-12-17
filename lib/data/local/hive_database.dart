import 'dart:io';

import 'package:hive_ce/hive.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../core/constants/app_constants.dart';
import '../../core/constants/storage_keys.dart';
import '../../core/error/app_exception.dart';
import '../../core/logging/app_logger.dart';
import 'hive_json_store.dart';
import 'json_key_value_store.dart';
import 'local_database.dart';

/// Durable, on-device database built on Hive CE.
///
/// One box per aggregate keeps documents small and lets a future migration
/// version individual collections independently.
class HiveDatabase implements LocalDatabase {
  HiveDatabase({AppLogger? logger}) : _logger = logger ?? AppLogger();

  final AppLogger _logger;
  final Map<String, Box<dynamic>> _boxes = <String, Box<dynamic>>{};
  bool _isOpen = false;

  @override
  String get backendName => 'Hive CE (${_boxes.length} boxes)';

  /// Opens (or creates) the database directory and all boxes.
  ///
  /// [directoryOverride] exists for tests and desktop tooling; the app always
  /// uses the documents directory, which is backed up by the OS.
  @override
  Future<void> open({String? directoryOverride}) async {
    if (_isOpen) {
      return;
    }

    try {
      final root = directoryOverride ??
          p.join(
            (await getApplicationDocumentsDirectory()).path,
            AppConstants.storageDirectory,
          );

      await Directory(root).create(recursive: true);
      Hive.init(root);

      for (final boxName in HiveBoxes.all) {
        _boxes[boxName] = await Hive.openBox<dynamic>(boxName);
      }
      _isOpen = true;
      _logger.info('Database ready at "$root" (${_boxes.length} boxes).');
    } on Object catch (error, stackTrace) {
      _logger.error('Failed to open the local database.', error, stackTrace);
      throw StorageException(
        'The local database could not be opened.',
        cause: error,
        stackTrace: stackTrace,
      );
    }
  }

  @override
  JsonKeyValueStore store(String boxName) {
    final box = _boxes[boxName];
    if (box == null) {
      throw StorageException(
        'Box "$boxName" is not open. Did you call HiveDatabase.open()?',
      );
    }
    return HiveJsonStore(box);
  }

  @override
  Future<void> clearAll() async {
    for (final entry in _boxes.entries) {
      await entry.value.clear();
      _logger.debug('Cleared box "${entry.key}".');
    }
  }

  @override
  Future<void> close() async {
    if (!_isOpen) {
      return;
    }
    await Hive.close();
    _boxes.clear();
    _isOpen = false;
    _logger.info('Database closed.');
  }
}
