import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:personal_hymns_library/data/database/database_schema.dart';
import 'package:personal_hymns_library/services/backup_service.dart';

void main() {
  late Directory temp;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('melodiox_backup_test');
  });

  tearDown(() async {
    if (await temp.exists()) {
      await temp.delete(recursive: true);
    }
  });

  Uint8List randomBytes(int length, int seed) {
    final random = Random(seed);
    return Uint8List.fromList(
      List<int>.generate(length, (_) => random.nextInt(256)),
    );
  }

  test('full backup zip round-trips the database and media files', () async {
    final databaseBytes = randomBytes(300 * 1024, 1);
    final videoBytes = randomBytes(3 * 1024 * 1024 + 17, 2);
    final imageBytes = randomBytes(40 * 1024, 3);

    final databaseFile = File(path.join(temp.path, 'source.db'))
      ..writeAsBytesSync(databaseBytes);
    final mediaRoot = Directory(path.join(temp.path, 'media_src'));
    File(path.join(mediaRoot.path, 'videos', 'clip.mp4'))
      ..createSync(recursive: true)
      ..writeAsBytesSync(videoBytes);
    File(path.join(mediaRoot.path, 'images', 'nested', 'photo.jpg'))
      ..createSync(recursive: true)
      ..writeAsBytesSync(imageBytes);

    final zipPath = path.join(temp.path, 'backup.zip');
    BackupService.writeFullBackupZip(
      zipPath,
      databaseFile.path,
      mediaRoot.path,
    );

    final databaseEntry = BackupService.findDatabaseEntry(zipPath);
    expect(databaseEntry, 'database/${DatabaseSchema.databaseName}');

    final restoredDatabase = path.join(temp.path, 'restored', 'app.db');
    final restoredMedia = Directory(path.join(temp.path, 'media_dst'));
    File(path.join(restoredMedia.path, 'stale.txt'))
      ..createSync(recursive: true)
      ..writeAsStringSync('old');

    BackupService.extractFullBackup(
      zipPath,
      databaseEntry!,
      restoredDatabase,
      restoredMedia.path,
    );

    expect(File(restoredDatabase).readAsBytesSync(), databaseBytes);
    expect(
      File(path.join(restoredMedia.path, 'videos', 'clip.mp4'))
          .readAsBytesSync(),
      videoBytes,
    );
    expect(
      File(path.join(restoredMedia.path, 'images', 'nested', 'photo.jpg'))
          .readAsBytesSync(),
      imageBytes,
    );
    expect(File(path.join(restoredMedia.path, 'stale.txt')).existsSync(),
        isFalse);
  });

  test('restores backups made by the previous in-memory exporter', () async {
    final databaseBytes = randomBytes(50 * 1024, 4);
    final audioBytes = randomBytes(20 * 1024, 5);
    final archive = Archive()
      ..addFile(ArchiveFile.bytes(
          'database/${DatabaseSchema.databaseName}', databaseBytes))
      ..addFile(ArchiveFile.bytes('melodiox_media/audio/a.mp3', audioBytes));
    final zipPath = path.join(temp.path, 'old.zip');
    File(zipPath).writeAsBytesSync(ZipEncoder().encodeBytes(archive));

    final entry = BackupService.findDatabaseEntry(zipPath);
    expect(entry, isNotNull);

    final restoredDatabase = path.join(temp.path, 'app.db');
    final restoredMedia = path.join(temp.path, 'media');
    BackupService.extractFullBackup(
      zipPath,
      entry!,
      restoredDatabase,
      restoredMedia,
    );

    expect(File(restoredDatabase).readAsBytesSync(), databaseBytes);
    expect(
      File(path.join(restoredMedia, 'audio', 'a.mp3')).readAsBytesSync(),
      audioBytes,
    );
  });

  test('zip without a database is rejected', () async {
    final archive = Archive()
      ..addFile(ArchiveFile.bytes('melodiox_media/a.mp3', [1, 2, 3]));
    final zipPath = path.join(temp.path, 'no_db.zip');
    File(zipPath).writeAsBytesSync(ZipEncoder().encodeBytes(archive));

    expect(BackupService.findDatabaseEntry(zipPath), isNull);
  });
}
