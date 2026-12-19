class PianoNote {
  const PianoNote({required this.midiNumber});

  static const List<String> _names = <String>[
    'C',
    'C#',
    'D',
    'D#',
    'E',
    'F',
    'F#',
    'G',
    'G#',
    'A',
    'A#',
    'B',
  ];

  final int midiNumber;

  String get name => _names[midiNumber % 12];
  int get octave => (midiNumber ~/ 12) - 1;
  bool get isBlack => name.contains('#');
  String get label => '$name$octave';

  static List<PianoNote> range({
    required int startMidi,
    required int octaveCount,
  }) {
    return List<PianoNote>.generate(
      octaveCount * 12,
      (index) => PianoNote(midiNumber: startMidi + index),
    );
  }
}
