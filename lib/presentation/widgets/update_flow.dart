import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/localization/app_localizations.dart';
import '../../services/backup_file_saver.dart';
import '../../services/update_service.dart';

enum _UpdateChoice { later, save, update }

/// Checks GitHub for a newer release and offers it. Shared by the silent
/// launch check in AppShell and the "Check for updates" tile in Settings.
///
/// With [manual] true the check ignores the interval and earlier "Later"
/// choices, and always tells the user the result, including errors.
Future<void> checkAndPresentUpdate(
  BuildContext context,
  UpdateService updateService, {
  bool manual = false,
}) async {
  AppUpdate? update;
  if (manual) {
    try {
      update = await updateService.checkNow();
    } on Object catch (error) {
      if (context.mounted) {
        _showSnack(
          context,
          '${context.t("Couldn't check for updates")}: $error',
        );
      }
      return;
    }
  } else {
    update = await updateService.checkInBackground();
  }
  if (!context.mounted) {
    return;
  }
  if (update == null) {
    if (manual) {
      _showSnack(context, context.t("You're using the latest version"));
    }
    return;
  }

  final choice = await showDialog<_UpdateChoice>(
    context: context,
    builder: (context) => _UpdateAvailableDialog(update: update!),
  );
  if (!context.mounted) {
    return;
  }
  switch (choice) {
    case _UpdateChoice.update:
      await _downloadAndInstall(context, updateService, update);
    case _UpdateChoice.save:
      await _downloadAndSave(context, updateService, update);
    case _UpdateChoice.later || null:
      if (!manual) {
        unawaited(updateService.markDismissed(update.buildNumber));
      }
  }
}

class _UpdateAvailableDialog extends StatelessWidget {
  const _UpdateAvailableDialog({required this.update});

  final AppUpdate update;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      icon: const Icon(Icons.system_update),
      title: Text(context.t('Update available')),
      content: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              context.t('Melodiox {version} is available.', {
                'version': update.version,
              }),
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            if (update.releaseNotes.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(update.releaseNotes),
            ],
            const SizedBox(height: 12),
            Text(
              context.t(
                'Your songs and data are kept when updating. Making a database backup first is still recommended.',
              ),
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(_UpdateChoice.later),
          child: Text(context.t('Later')),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(_UpdateChoice.save),
          child: Text(context.t('Save APK')),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_UpdateChoice.update),
          child: Text(context.t('Update')),
        ),
      ],
    );
  }
}

Future<void> _downloadAndInstall(
  BuildContext context,
  UpdateService updateService,
  AppUpdate update,
) async {
  final file = await _downloadWithProgress(context, updateService, update);
  if (file == null || !context.mounted) {
    return;
  }
  await _install(context, updateService, file);
}

/// Downloads the APK, lets the user pick where to keep a copy (Downloads,
/// Google Drive, a USB drive, ...), then offers to install it. The copy is
/// streamed from the downloaded file, so it never has to fit in memory.
Future<void> _downloadAndSave(
  BuildContext context,
  UpdateService updateService,
  AppUpdate update,
) async {
  final file = await _downloadWithProgress(context, updateService, update);
  if (file == null || !context.mounted) {
    return;
  }

  final String? savedTo;
  try {
    savedTo = await const BackupFileSaver().save(
      source: file,
      fileName: 'melodiox-${update.version}+${update.buildNumber}.apk',
      mimeType: 'application/vnd.android.package-archive',
      extension: 'apk',
      dialogTitle: context.t('Save APK'),
    );
  } on Object catch (error) {
    if (context.mounted) {
      _showSnack(context, '${context.t('Save failed')}: $error');
    }
    return;
  }
  if (!context.mounted) {
    return;
  }
  if (savedTo == null) {
    _showSnack(context, context.t('Save cancelled'));
    return;
  }

  final installNow = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      icon: const Icon(Icons.download_done),
      title: Text(context.t('Update saved')),
      content: Text(context.t('The APK was saved. Install it now?')),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(context.t('Not now')),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(context.t('Install')),
        ),
      ],
    ),
  );
  if (installNow == true && context.mounted) {
    await _install(context, updateService, file);
  }
}

Future<File?> _downloadWithProgress(
  BuildContext context,
  UpdateService updateService,
  AppUpdate update,
) async {
  final progress = ValueNotifier<double?>(null);
  final navigator = Navigator.of(context, rootNavigator: true);
  unawaited(
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => PopScope(
        canPop: false,
        child: AlertDialog(
          title: Text(context.t('Downloading update')),
          content: ValueListenableBuilder<double?>(
            valueListenable: progress,
            builder: (context, value, _) => Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                LinearProgressIndicator(value: value),
                if (value != null) ...[
                  const SizedBox(height: 8),
                  Text('${(value * 100).round()}%'),
                ],
              ],
            ),
          ),
        ),
      ),
    ),
  );
  try {
    final file = await updateService.download(
      update,
      onProgress: (received, total) {
        if (total != null && total > 0) {
          progress.value = received / total;
        }
      },
    );
    navigator.pop();
    return file;
  } on Object catch (error) {
    navigator.pop();
    if (context.mounted) {
      _showSnack(context, '${context.t('Update download failed')}: $error');
    }
    return null;
  } finally {
    progress.dispose();
  }
}

Future<void> _install(
  BuildContext context,
  UpdateService updateService,
  File file,
) async {
  try {
    await updateService.install(file);
  } on InstallPermissionRequired {
    if (!context.mounted) {
      return;
    }
    // Android opened its "Install unknown apps" screen. Let the user come
    // back and continue with the file that is already downloaded.
    final retry = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.t('Allow installing updates')),
        content: Text(
          context.t(
            'Allow Melodiox to install apps in the screen that opened, then come back and tap Install.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(context.t('Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(context.t('Install')),
          ),
        ],
      ),
    );
    if (retry == true && context.mounted) {
      await _install(context, updateService, file);
    }
  } on Object catch (error) {
    if (context.mounted) {
      _showSnack(context, '${context.t('Update install failed')}: $error');
    }
  }
}

void _showSnack(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}
