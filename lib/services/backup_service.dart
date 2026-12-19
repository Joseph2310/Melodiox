import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import '../data/database/database_provider.dart';
import '../data/database/database_schema.dart';
import 'backup_file_saver.dart';

enum BackupStorageTarget { local, drive }

class BackupService {
  BackupService(
    this._databaseProvider, {
    BackupFileSaver fileSaver = const BackupFileSaver(),
  }) : _fileSaver = fileSaver;

  final DatabaseProvider _databaseProvider;
  final BackupFileSaver _fileSaver;

  static const _mediaRootName = 'melodiox_media';
  static const _databaseArchivePath = 'database/${DatabaseSchema.databaseName}';

  /// Exports a copy of the database.
  ///
  /// The database is copied to a temporary file and streamed to the chosen
  /// location, so its size never has to fit in memory.
  Future<String?> exportDatabase({
    BackupStorageTarget target = BackupStorageTarget.local,
  }) async {
    await _prepareDatabaseForBackup();
    final source = File(await _databaseProvider.databasePath);
    if (!await source.exists()) {
      return null;
    }

    final fileName = 'melodiox_backup_${_timestamp()}.db';
    final staging = await BackupFileSaver.createStagingDirectory();
    try {
      final snapshot = await source.copy(path.join(staging.path, fileName));
      return await _fileSaver.save(
        source: snapshot,
        fileName: fileName,
        mimeType: 'application/octet-stream',
        extension: 'db',
        dialogTitle: _saveDialogTitle('Database backup', target),
      );
    } finally {
      await BackupFileSaver.deleteQuietly(staging);
    }
  }

  Future<String?> restoreDatabase({
    BackupStorageTarget source = BackupStorageTarget.local,
  }) async {
    final result = await FilePicker.pickFiles(
      dialogTitle: _pickDialogTitle('database backup', source),
      type: FileType.custom,
      allowedExtensions: ['db', 'sqlite', 'sqlite3'],
    );
    final selectedPath = result?.files.single.path;
    if (selectedPath == null) {
      return null;
    }

    await _databaseProvider.close();
    final destination = File(await _databaseProvider.databasePath);
    await File(selectedPath).copy(destination.path);
    await _repairMediaPaths();
    return destination.path;
  }

  /// Exports the database plus every media file as one zip.
  ///
  /// The zip is written to a temporary file in a background isolate, one file
  /// at a time, then streamed to the chosen location. Media files are stored
  /// without recompression (they are already compressed formats), which keeps
  /// memory use flat however large the media library is.
  Future<String?> exportFullBackup({
    BackupStorageTarget target = BackupStorageTarget.local,
  }) async {
    await _prepareDatabaseForBackup();
    final databaseFile = File(await _databaseProvider.databasePath);
    if (!await databaseFile.exists()) {
      return null;
    }

    final fileName = 'melodiox_full_backup_${_timestamp()}.zip';
    final staging = await BackupFileSaver.createStagingDirectory();
    try {
      final snapshot = await databaseFile.copy(
        path.join(staging.path, DatabaseSchema.databaseName),
      );
      final zipPath = path.join(staging.path, fileName);
      final mediaRoot = await mediaRootDirectory();
      await _runWriteFullBackupZip(zipPath, snapshot.path, mediaRoot.path);
      await snapshot.delete();

      return await _fileSaver.save(
        source: File(zipPath),
        fileName: fileName,
        mimeType: 'application/zip',
        extension: 'zip',
        dialogTitle: _saveDialogTitle('Full backup', target),
      );
    } finally {
      await BackupFileSaver.deleteQuietly(staging);
    }
  }

  Future<String?> restoreFullBackup({
    BackupStorageTarget source = BackupStorageTarget.local,
  }) async {
    final result = await FilePicker.pickFiles(
      dialogTitle: _pickDialogTitle('full backup', source),
      type: FileType.custom,
      allowedExtensions: ['zip'],
    );
    final selectedPath = result?.files.single.path;
    if (selectedPath == null) {
      return null;
    }

    final databaseEntryName = await _runFindDatabaseEntry(selectedPath);
    if (databaseEntryName == null) {
      throw const FormatException('Full backup does not contain a database.');
    }

    final databasePath = await _databaseProvider.databasePath;
    final mediaRoot = await mediaRootDirectory();

    await _databaseProvider.close();
    await _runExtractFullBackup(
      selectedPath,
      databaseEntryName,
      databasePath,
      mediaRoot.path,
    );

    await _repairMediaPaths();
    return databasePath;
  }

  Future<String> defaultExportDirectory() async {
    final directory = await getApplicationDocumentsDirectory();
    return directory.path;
  }

  Future<Directory> mediaRootDirectory() async {
    final directory = await getApplicationDocumentsDirectory();
    return Directory(path.join(directory.path, _mediaRootName));
  }

  Future<void> _prepareDatabaseForBackup() async {
    final db = await _databaseProvider.database;
    await db.rawQuery('PRAGMA wal_checkpoint(FULL)');
  }

  static String _timestamp() => DateTime.now()
      .toIso8601String()
      .replaceAll(':', '-')
      .replaceAll('.', '-');

  // Each isolate entry point is built in a static method that only captures
  // its String arguments, so nothing unsendable is copied to the isolate.
  static Future<void> _runWriteFullBackupZip(
    String zipPath,
    String databasePath,
    String mediaRootPath,
  ) {
    return Isolate.run(
      () => writeFullBackupZip(zipPath, databasePath, mediaRootPath),
    );
  }

  static Future<String?> _runFindDatabaseEntry(String zipPath) {
    return Isolate.run(() => findDatabaseEntry(zipPath));
  }

  static Future<void> _runExtractFullBackup(
    String zipPath,
    String databaseEntryName,
    String databasePath,
    String mediaRootPath,
  ) {
    return Isolate.run(
      () => extractFullBackup(
        zipPath,
        databaseEntryName,
        databasePath,
        mediaRootPath,
      ),
    );
  }

  @visibleForTesting
  static void writeFullBackupZip(
    String zipPath,
    String databasePath,
    String mediaRootPath,
  ) {
    final output = OutputFileStream(zipPath);
    final encoder = ZipEncoder()..startEncode(output, level: 6);
    try {
      _addFileToZip(
        encoder,
        File(databasePath),
        _databaseArchivePath,
        CompressionType.deflate,
      );

      final mediaRoot = Directory(mediaRootPath);
      if (mediaRoot.existsSync()) {
        for (final entity
            in mediaRoot.listSync(recursive: true, followLinks: false)) {
          if (entity is! File) {
            continue;
          }
          final relativePath = path.relative(entity.path, from: mediaRootPath);
          final archivePath = path.posix.joinAll([
            _mediaRootName,
            ...path.split(relativePath),
          ]);
          _addFileToZip(encoder, entity, archivePath, CompressionType.none);
        }
      }
      encoder.endEncode();
    } finally {
      output.closeSync();
    }
  }

  static void _addFileToZip(
    ZipEncoder encoder,
    File file,
    String archivePath,
    CompressionType compression,
  ) {
    final archiveFile = ArchiveFile.stream(archivePath, InputFileStream(file.path))
      ..compression = compression
      ..lastModTime = file.lastModifiedSync().millisecondsSinceEpoch ~/ 1000;
    // add() streams the file in chunks and closes its input afterwards.
    encoder.add(archiveFile);
  }

  @visibleForTesting
  static String? findDatabaseEntry(String zipPath) {
    final input = InputFileStream(zipPath);
    try {
      final archive = ZipDecoder().decodeStream(input);
      return _databaseEntry(archive)?.name;
    } finally {
      input.closeSync();
    }
  }

  @visibleForTesting
  static void extractFullBackup(
    String zipPath,
    String databaseEntryName,
    String databasePath,
    String mediaRootPath,
  ) {
    final input = InputFileStream(zipPath);
    try {
      final archive = ZipDecoder().decodeStream(input);
      final databaseEntry = archive.files.firstWhere(
        (entry) => entry.name == databaseEntryName,
      );

      final databaseDestination = File(databasePath);
      databaseDestination.parent.createSync(recursive: true);
      _writeEntryToFile(databaseEntry, databaseDestination.path);

      final mediaRoot = Directory(mediaRootPath);
      if (mediaRoot.existsSync()) {
        mediaRoot.deleteSync(recursive: true);
      }
      mediaRoot.createSync(recursive: true);

      for (final entry in archive.files) {
        if (!entry.isFile) {
          continue;
        }
        final archivePath = _safeArchivePath(entry.name);
        if (archivePath == null ||
            !archivePath.startsWith('$_mediaRootName/')) {
          continue;
        }
        final relativePath = archivePath.substring(_mediaRootName.length + 1);
        if (relativePath.trim().isEmpty) {
          continue;
        }
        final destination = File(
          path.joinAll([mediaRootPath, ...relativePath.split('/')]),
        );
        destination.parent.createSync(recursive: true);
        _writeEntryToFile(entry, destination.path);
      }
    } finally {
      input.closeSync();
    }
  }

  static void _writeEntryToFile(ArchiveFile entry, String destinationPath) {
    final output = OutputFileStream(destinationPath);
    try {
      // Decompresses straight into the file instead of into memory.
      entry.writeContent(output);
    } finally {
      output.closeSync();
    }
  }

  static ArchiveFile? _databaseEntry(Archive archive) {
    for (final entry in archive.files) {
      final archivePath = _safeArchivePath(entry.name);
      if (entry.isFile && archivePath == _databaseArchivePath) {
        return entry;
      }
    }
    for (final entry in archive.files) {
      final archivePath = _safeArchivePath(entry.name);
      if (entry.isFile &&
          archivePath != null &&
          ['.db', '.sqlite', '.sqlite3']
              .contains(path.extension(archivePath))) {
        return entry;
      }
    }
    return null;
  }

  static String? _safeArchivePath(String value) {
    final normalized = path.posix.normalize(value.replaceAll('\\', '/'));
    if (normalized == '.' ||
        normalized == '..' ||
        normalized.startsWith('../') ||
        normalized.contains('/../') ||
        path.posix.isAbsolute(normalized)) {
      return null;
    }
    return normalized;
  }

  Future<void> _repairMediaPaths() async {
    final documentsDirectory = await getApplicationDocumentsDirectory();
    final db = await _databaseProvider.database;
    await _repairTableMediaPaths(
      db,
      table: 'media',
      pathColumn: 'localPath',
      documentsPath: documentsDirectory.path,
    );
    await _repairTableMediaPaths(
      db,
      table: 'song_chord_item_images',
      pathColumn: 'localPath',
      documentsPath: documentsDirectory.path,
    );
    await _repairTableMediaPaths(
      db,
      table: 'note_images',
      pathColumn: 'localPath',
      documentsPath: documentsDirectory.path,
    );
    await _repairTableMediaPaths(
      db,
      table: 'musical_scales',
      pathColumn: 'imagePath',
      documentsPath: documentsDirectory.path,
    );
    await _repairTableMediaPaths(
      db,
      table: 'musical_scales',
      pathColumn: 'videoPath',
      documentsPath: documentsDirectory.path,
    );
    await _repairTableMediaPaths(
      db,
      table: 'chord_tutorials',
      pathColumn: 'imagePath',
      documentsPath: documentsDirectory.path,
    );
    await _repairTableMediaPaths(
      db,
      table: 'chord_tutorials',
      pathColumn: 'videoPath',
      documentsPath: documentsDirectory.path,
    );
    await _repairJsonMediaPaths(
      db,
      table: 'chord_tutorials',
      jsonColumn: 'inversions',
      documentsPath: documentsDirectory.path,
    );
    await _repairTableMediaPaths(
      db,
      table: 'circle_tutorials',
      pathColumn: 'imagePath',
      documentsPath: documentsDirectory.path,
    );
    await _repairTableMediaPaths(
      db,
      table: 'circle_tutorials',
      pathColumn: 'videoPath',
      documentsPath: documentsDirectory.path,
    );
  }

  Future<void> _repairTableMediaPaths(
    DatabaseExecutor db, {
    required String table,
    required String pathColumn,
    required String documentsPath,
  }) async {
    if (!await _tableHasColumn(db, table, pathColumn)) {
      return;
    }
    final rows = await db.query(
      table,
      columns: ['id', pathColumn],
      where: '$pathColumn IS NOT NULL',
    );
    for (final row in rows) {
      final id = row['id'] as int?;
      final localPath = row[pathColumn] as String?;
      if (id == null || localPath == null) {
        continue;
      }
      final repairedPath = _repairedMediaPath(localPath, documentsPath);
      if (repairedPath == null) {
        continue;
      }
      if (repairedPath == localPath) {
        continue;
      }
      await db.update(
        table,
        {pathColumn: repairedPath},
        where: 'id = ?',
        whereArgs: [id],
      );
    }
  }

  Future<void> _repairJsonMediaPaths(
    DatabaseExecutor db, {
    required String table,
    required String jsonColumn,
    required String documentsPath,
  }) async {
    if (!await _tableHasColumn(db, table, jsonColumn)) {
      return;
    }
    final rows = await db.query(
      table,
      columns: ['id', jsonColumn],
      where: '$jsonColumn IS NOT NULL',
    );
    for (final row in rows) {
      final id = row['id'] as int?;
      final payload = row[jsonColumn] as String?;
      if (id == null || payload == null || payload.trim().isEmpty) {
        continue;
      }

      Object? decoded;
      try {
        decoded = jsonDecode(payload);
      } catch (_) {
        continue;
      }
      if (decoded is! List) {
        continue;
      }

      var changed = false;
      final repaired = <Object?>[];
      for (final item in decoded) {
        if (item is! Map) {
          repaired.add(item);
          continue;
        }

        final next = Map<String, Object?>.from(item);
        for (final key in const ['imagePath', 'videoPath']) {
          final value = next[key];
          if (value is! String) {
            continue;
          }
          final repairedPath = _repairedMediaPath(value, documentsPath);
          if (repairedPath == null || repairedPath == value) {
            continue;
          }
          next[key] = repairedPath;
          changed = true;
        }
        repaired.add(next);
      }

      if (!changed) {
        continue;
      }
      await db.update(
        table,
        {jsonColumn: jsonEncode(repaired)},
        where: 'id = ?',
        whereArgs: [id],
      );
    }
  }

  String? _repairedMediaPath(String localPath, String documentsPath) {
    final normalized = localPath.replaceAll('\\', '/');
    final markerIndex = normalized.indexOf(_mediaRootName);
    if (markerIndex < 0) {
      return null;
    }
    final relativePath = normalized.substring(markerIndex);
    return path.joinAll([documentsPath, ...relativePath.split('/')]);
  }

  Future<bool> _tableHasColumn(
    DatabaseExecutor db,
    String table,
    String column,
  ) async {
    final tables = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table' AND name = ?",
      [table],
    );
    if (tables.isEmpty) {
      return false;
    }
    final columns = await db.rawQuery('PRAGMA table_info($table)');
    return columns.any((item) => item['name'] == column);
  }

  String _saveDialogTitle(String action, BackupStorageTarget target) {
    return switch (target) {
      BackupStorageTarget.local => action,
      BackupStorageTarget.drive => '$action - choose Google Drive',
    };
  }

  String _pickDialogTitle(String action, BackupStorageTarget source) {
    return switch (source) {
      BackupStorageTarget.local => 'Select $action',
      BackupStorageTarget.drive => 'Select $action from Google Drive',
    };
  }
}
