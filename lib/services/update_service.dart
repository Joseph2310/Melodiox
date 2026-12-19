import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A GitHub Release newer than the installed build.
class AppUpdate {
  const AppUpdate({
    required this.version,
    required this.buildNumber,
    required this.downloadUrl,
    required this.releaseNotes,
    required this.releaseUrl,
    this.sizeBytes,
  });

  final String version;
  final int buildNumber;
  final String downloadUrl;
  final String releaseNotes;
  final String releaseUrl;
  final int? sizeBytes;
}

/// Thrown by [UpdateService.install] when Android needs the user to allow
/// installing apps from Melodiox first. The settings screen has already been
/// opened when this is thrown.
class InstallPermissionRequired implements Exception {
  const InstallPermissionRequired();
}

/// Checks the public GitHub repository for a newer release and downloads it
/// for Android's package installer.
///
/// Releases are GitHub Releases tagged `v<version>+<build>` (or without the
/// `v`) with the signed APK attached as an asset. An update is only offered
/// when its build number is higher than the installed one, so the app never
/// offers to go backwards. Android itself refuses any APK that isn't signed
/// with the same key as the installed app, and an in-place update keeps the
/// app's data.
class UpdateService {
  UpdateService({
    http.Client? httpClient,
    Future<Directory> Function()? temporaryDirectoryProvider,
    Future<PackageInfo> Function()? packageInfoProvider,
    Future<SharedPreferences> Function()? preferencesProvider,
    MethodChannel? installChannel,
  })  : _httpClient = httpClient ?? http.Client(),
        _temporaryDirectoryProvider =
            temporaryDirectoryProvider ?? getTemporaryDirectory,
        _packageInfoProvider = packageInfoProvider ?? PackageInfo.fromPlatform,
        _preferencesProvider =
            preferencesProvider ?? SharedPreferences.getInstance,
        _installChannel =
            installChannel ?? const MethodChannel('melodiox/app_update');

  static const String owner = 'Joseph2310';
  static const String repo = 'Melodiox';
  static const String releasesUrl = 'https://github.com/$owner/$repo/releases';
  static const Duration checkInterval = Duration(hours: 12);
  static const String _lastCheckKey = 'update.lastCheckAtMillis';
  static const String _dismissedBuildKey = 'update.dismissedBuild';
  static const String _downloadFolder = 'updates';
  static const String _downloadPrefix = 'melodiox-update-';

  static final Uri _latestReleaseUri = Uri.parse(
    'https://api.github.com/repos/$owner/$repo/releases/latest',
  );

  final http.Client _httpClient;
  final Future<Directory> Function() _temporaryDirectoryProvider;
  final Future<PackageInfo> Function() _packageInfoProvider;
  final Future<SharedPreferences> Function() _preferencesProvider;
  final MethodChannel _installChannel;

  /// Silent check used at app launch. Returns the latest release if it is
  /// newer than the running build and hasn't been dismissed with "Later";
  /// otherwise null. Runs at most once per [checkInterval] and never throws.
  Future<AppUpdate?> checkInBackground() async {
    try {
      final preferences = await _preferencesProvider();
      final lastCheck = preferences.getInt(_lastCheckKey);
      final now = DateTime.now().millisecondsSinceEpoch;
      if (lastCheck != null && now - lastCheck < checkInterval.inMilliseconds) {
        return null;
      }
      await preferences.setInt(_lastCheckKey, now);

      final update = await _fetchLatestRelease();
      if (update == null) {
        return null;
      }
      final dismissedBuild = preferences.getInt(_dismissedBuildKey) ?? 0;
      return update.buildNumber <= dismissedBuild ? null : update;
    } on Object {
      return null;
    }
  }

  /// Check the user asked for from Settings. Ignores the interval and any
  /// earlier "Later", and throws if GitHub can't be reached so the user gets
  /// a real answer instead of a false "up to date".
  Future<AppUpdate?> checkNow() async {
    final preferences = await _preferencesProvider();
    await preferences.setInt(
      _lastCheckKey,
      DateTime.now().millisecondsSinceEpoch,
    );
    return _fetchLatestRelease(throwOnError: true);
  }

  Future<void> markDismissed(int buildNumber) async {
    final preferences = await _preferencesProvider();
    await preferences.setInt(_dismissedBuildKey, buildNumber);
  }

  Future<PackageInfo> installedVersion() => _packageInfoProvider();

  Future<AppUpdate?> _fetchLatestRelease({bool throwOnError = false}) async {
    try {
      final response = await _httpClient.get(
        _latestReleaseUri,
        headers: const {'Accept': 'application/vnd.github+json'},
      ).timeout(const Duration(seconds: 10));
      if (response.statusCode == 404) {
        // No release has been published yet.
        return null;
      }
      if (response.statusCode != 200) {
        throw HttpException('GitHub responded with ${response.statusCode}.');
      }

      final body = jsonDecode(response.body);
      if (body is! Map<String, Object?>) {
        return null;
      }
      final tag = body['tag_name'];
      if (tag is! String) {
        return null;
      }
      final remoteBuild = buildNumberFromTag(tag);
      if (remoteBuild == null) {
        return null;
      }

      final info = await _packageInfoProvider();
      final localBuild = int.tryParse(info.buildNumber) ?? 0;
      if (remoteBuild <= localBuild) {
        return null;
      }

      final assets = body['assets'];
      if (assets is! List) {
        return null;
      }
      Map<String, Object?>? apkAsset;
      for (final asset in assets) {
        if (asset is Map<String, Object?> &&
            (asset['name'] as String? ?? '').toLowerCase().endsWith('.apk')) {
          apkAsset = asset;
          break;
        }
      }
      final downloadUrl = apkAsset?['browser_download_url'];
      if (downloadUrl is! String) {
        return null;
      }

      return AppUpdate(
        version: versionFromTag(tag),
        buildNumber: remoteBuild,
        downloadUrl: downloadUrl,
        releaseNotes: (body['body'] as String? ?? '').trim(),
        releaseUrl: body['html_url'] as String? ?? releasesUrl,
        sizeBytes: apkAsset?['size'] as int?,
      );
    } on Object {
      if (throwOnError) {
        rethrow;
      }
      return null;
    }
  }

  /// Streams [update]'s APK to a private cache file and returns it. Throws
  /// on any failure, including an incomplete download.
  ///
  /// Older downloads are deleted first. The returned file is left in place
  /// because the system installer may still be reading it; the next call
  /// cleans it up.
  Future<File> download(
    AppUpdate update, {
    void Function(int received, int? total)? onProgress,
  }) async {
    final directory = await _downloadDirectory();
    await _deleteOldDownloads(directory);

    final response = await _httpClient.send(
      http.Request('GET', Uri.parse(update.downloadUrl)),
    );
    if (response.statusCode != 200) {
      throw HttpException('Download failed with status ${response.statusCode}.');
    }
    final total = response.contentLength ?? update.sizeBytes;
    final file = File(
      path.join(directory.path, '$_downloadPrefix${update.buildNumber}.apk'),
    );
    final sink = file.openWrite();
    var received = 0;
    try {
      await for (final chunk in response.stream) {
        received += chunk.length;
        sink.add(chunk);
        onProgress?.call(received, total);
      }
    } finally {
      await sink.close();
    }

    final expected = update.sizeBytes ?? response.contentLength;
    if (expected != null && received != expected) {
      await file.delete();
      throw const HttpException('The download was incomplete. Try again.');
    }
    return file;
  }

  /// Hands the downloaded APK to Android's installer, which shows its own
  /// confirmation screen.
  Future<void> install(File apk) async {
    try {
      await _installChannel.invokeMethod<void>('installApk', {
        'path': apk.path,
      });
    } on PlatformException catch (error) {
      if (error.code == 'INSTALL_PERMISSION_REQUIRED') {
        throw const InstallPermissionRequired();
      }
      rethrow;
    }
  }

  Future<Directory> _downloadDirectory() async {
    // Must match the cache-path in android/app/src/main/res/xml/update_paths.xml.
    final temp = await _temporaryDirectoryProvider();
    final directory = Directory(path.join(temp.path, _downloadFolder));
    await directory.create(recursive: true);
    return directory;
  }

  Future<void> _deleteOldDownloads(Directory directory) async {
    await for (final entry in directory.list()) {
      final name = path.basename(entry.path);
      if (entry is File &&
          name.startsWith(_downloadPrefix) &&
          name.endsWith('.apk')) {
        await entry.delete();
      }
    }
  }

  void dispose() => _httpClient.close();

  static int? buildNumberFromTag(String tag) {
    final normalized = tag.startsWith('v') ? tag.substring(1) : tag;
    final parts = normalized.split('+');
    if (parts.length != 2) {
      return null;
    }
    return int.tryParse(parts[1]);
  }

  static String versionFromTag(String tag) {
    final normalized = tag.startsWith('v') ? tag.substring(1) : tag;
    return normalized.split('+').first;
  }
}
