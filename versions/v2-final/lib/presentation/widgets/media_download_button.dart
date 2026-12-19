import 'package:flutter/material.dart';

import '../../core/localization/app_localizations.dart';
import '../../domain/entities/media_item.dart';
import '../../services/media_download_service.dart';

class MediaDownloadButton extends StatefulWidget {
  const MediaDownloadButton({
    required this.media,
    this.tooltip = 'Download',
    super.key,
  });

  final MediaItem media;
  final String tooltip;

  @override
  State<MediaDownloadButton> createState() => _MediaDownloadButtonState();
}

class _MediaDownloadButtonState extends State<MediaDownloadButton> {
  static const _service = MediaDownloadService();
  var _saving = false;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: context.t(widget.tooltip),
      onPressed:
          _saving || !_service.canDownload(widget.media) ? null : _download,
      icon: _saving
          ? const SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.file_download_outlined),
    );
  }

  Future<void> _download() async {
    setState(() => _saving = true);
    try {
      final savedPath = await _service.save(
        widget.media,
        dialogTitle: context.t('Download media'),
      );
      if (!mounted) {
        return;
      }
      _showSnack(
        savedPath == null
            ? context.t('Download cancelled')
            : context.t('Media downloaded'),
      );
    } catch (error) {
      if (!mounted) {
        return;
      }
      _showSnack('${context.t('Download failed')}: $error');
    } finally {
      if (mounted) {
        setState(() => _saving = false);
      }
    }
  }

  void _showSnack(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }
}
