import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

/// Saves a file that already exists on disk to a location the user picks,
/// without loading the whole file into memory.
///
/// On Android the system "Save as" screen is opened through a native channel
/// and the file is streamed into the chosen document on a background thread,
/// so large databases and backups don't exhaust memory. Google Drive and other
/// providers appear in that same screen.
class BackupFileSaver {
  const BackupFileSaver();

  static const _channel = MethodChannel('melodiox/backup_files');

  /// Returns the saved location, or null if the user cancelled.
  Future<String?> save({
    required File source,
    required String fileName,
    required String mimeType,
    required String extension,
    String? dialogTitle,
  }) async {
    if (Platform.isAndroid) {
      return _channel.invokeMethod<String>('saveFile', {
        'sourcePath': source.path,
        'fileName': fileName,
        'mimeType': mimeType,
      });
    }

    if (Platform.isIOS) {
      // file_picker on iOS only accepts bytes for saving.
      return FilePicker.saveFile(
        dialogTitle: dialogTitle,
        fileName: fileName,
        type: FileType.custom,
        allowedExtensions: [extension],
        bytes: await source.readAsBytes(),
      );
    }

    // Desktop: the picker only returns a path; copy the file there.
    final destination = await FilePicker.saveFile(
      dialogTitle: dialogTitle,
      fileName: fileName,
      type: FileType.custom,
      allowedExtensions: [extension],
    );
    if (destination == null) {
      return null;
    }
    await source.copy(destination);
    return destination;
  }

  /// A fresh, empty working directory for staging files before saving.
  static Future<Directory> createStagingDirectory() async {
    final temp = await getTemporaryDirectory();
    final directory = Directory(
      path.join(
        temp.path,
        'melodiox_export_${DateTime.now().microsecondsSinceEpoch}',
      ),
    );
    await directory.create(recursive: true);
    return directory;
  }

  static Future<void> deleteQuietly(FileSystemEntity entity) async {
    try {
      if (await entity.exists()) {
        await entity.delete(recursive: true);
      }
    } catch (_) {
      // Temporary files are cleared by the OS eventually.
    }
  }
}
