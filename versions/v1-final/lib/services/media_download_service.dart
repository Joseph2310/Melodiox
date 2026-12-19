import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as path;

import '../domain/entities/media_item.dart';

class MediaDownloadService {
  const MediaDownloadService();

  bool canDownload(MediaItem media) {
    return media.localPath != null && media.localPath!.trim().isNotEmpty;
  }

  Future<String?> save(MediaItem media,
      {String dialogTitle = 'Download media'}) async {
    final sourcePath = media.localPath?.trim();
    if (sourcePath == null || sourcePath.isEmpty) {
      throw const FileSystemException('Media file is missing.');
    }
    final source = File(sourcePath);
    if (!await source.exists()) {
      throw FileSystemException('Media file was not found.', sourcePath);
    }

    final extension = path.extension(source.path);
    final fileName = _fileName(media, extension, source.path);
    return FilePicker.saveFile(
      dialogTitle: dialogTitle,
      fileName: fileName,
      type: extension.isEmpty ? FileType.any : FileType.custom,
      allowedExtensions:
          extension.isEmpty ? null : [extension.replaceFirst('.', '')],
      bytes: Uint8List.fromList(await source.readAsBytes()),
    );
  }

  String _fileName(MediaItem media, String extension, String sourcePath) {
    final rawName = media.title.trim().isNotEmpty
        ? media.title.trim()
        : path.basenameWithoutExtension(sourcePath);
    final safeName = rawName
        .replaceAll(RegExp(r'[\\/:*?"<>|]+'), '_')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    final baseName = safeName.isEmpty ? 'melodiox_media' : safeName;
    if (extension.isEmpty ||
        baseName.toLowerCase().endsWith(extension.toLowerCase())) {
      return baseName;
    }
    return '$baseName$extension';
  }
}
