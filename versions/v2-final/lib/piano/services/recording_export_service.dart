import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import '../models/piano_recording.dart';

class RecordingExportService {
  Future<String?> exportKeyLog(PianoRecording recording) {
    return FilePicker.saveFile(
      dialogTitle: 'Save pressed-key log',
      fileName: '${_safeName(recording.title)}_keys.csv',
      type: FileType.custom,
      allowedExtensions: const <String>['csv'],
      bytes: Uint8List.fromList(utf8.encode(buildCsv(recording))),
    );
  }

  String buildCsv(PianoRecording recording) {
    final rows = <String>[
      'physical_key,sounding_key,instrument,start_ms,duration_ms,transpose_semitones,tuning_cents',
      for (final note in recording.notes)
        <Object>[
          note.physicalLabel,
          note.soundingLabel,
          note.instrument.label,
          note.startMilliseconds,
          note.durationMilliseconds,
          note.transposeSemitones,
          note.tuningCents,
        ].map((value) => _csv(value.toString())).join(','),
    ];
    return '${rows.join('\r\n')}\r\n';
  }

  static String _csv(String value) => '"${value.replaceAll('"', '""')}"';

  static String _safeName(String value) {
    final safe = value.trim().replaceAll(RegExp(r'[^a-zA-Z0-9_-]+'), '_');
    return safe.isEmpty ? 'piano_recording' : safe;
  }
}
