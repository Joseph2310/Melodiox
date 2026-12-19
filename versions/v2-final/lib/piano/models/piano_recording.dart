import 'instrument.dart';
import 'piano_note.dart';

class PianoRecordedNote {
  const PianoRecordedNote({
    required this.physicalMidi,
    required this.soundingMidi,
    required this.tuningCents,
    required this.instrument,
    required this.startMilliseconds,
    required this.durationMilliseconds,
  });

  final int physicalMidi;
  final int soundingMidi;
  final int tuningCents;
  final PianoInstrument instrument;
  final int startMilliseconds;
  final int durationMilliseconds;

  String get physicalLabel => PianoNote(midiNumber: physicalMidi).label;
  String get soundingLabel => PianoNote(midiNumber: soundingMidi).label;
  int get transposeSemitones => soundingMidi - physicalMidi;
}

class PianoRecording {
  const PianoRecording({
    required this.id,
    required this.title,
    required this.createdAt,
    required this.durationMilliseconds,
    required this.rangeStartMidi,
    required this.rangeKeyCount,
    required this.notes,
  });

  final String id;
  final String title;
  final DateTime createdAt;
  final int durationMilliseconds;
  final int rangeStartMidi;
  final int rangeKeyCount;
  final List<PianoRecordedNote> notes;
}

class PendingPianoNote {
  const PendingPianoNote({
    required this.physicalMidi,
    required this.soundingMidi,
    required this.tuningCents,
    required this.instrument,
    required this.startMilliseconds,
  });

  final int physicalMidi;
  final int soundingMidi;
  final int tuningCents;
  final PianoInstrument instrument;
  final int startMilliseconds;

  PianoRecordedNote finishAt(int endMilliseconds) {
    return PianoRecordedNote(
      physicalMidi: physicalMidi,
      soundingMidi: soundingMidi,
      tuningCents: tuningCents,
      instrument: instrument,
      startMilliseconds: startMilliseconds,
      durationMilliseconds:
          (endMilliseconds - startMilliseconds).clamp(40, 600000).toInt(),
    );
  }
}
