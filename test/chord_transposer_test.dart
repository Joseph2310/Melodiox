import 'package:flutter_test/flutter_test.dart';
import 'package:personal_hymns_library/core/constants/default_chords.dart';
import 'package:personal_hymns_library/core/constants/default_scales.dart';
import 'package:personal_hymns_library/core/utils/chord_transposer.dart';
import 'package:personal_hymns_library/domain/entities/chord_tutorial.dart';
import 'package:personal_hymns_library/domain/entities/musical_scale.dart';
import 'package:personal_hymns_library/domain/entities/song_chord_item.dart';

void main() {
  test('transposes selected chords by source to target scale interval', () {
    final chords = _defaultChordTutorials();
    final results = ChordTransposer.transposeSelections(
      selections: [
        SongChordSelection(chord: _chord(chords, 'C', 'Major')),
        SongChordSelection(chord: _chord(chords, 'A', 'Minor')),
        SongChordSelection(chord: _chord(chords, 'B', 'Diminished')),
        SongChordSelection(chord: _chord(chords, 'Bb', 'Major')),
      ],
      sourceScale: _scale('C', 'Major'),
      targetScale: _scale('D', 'Major'),
      availableChords: chords,
    );

    expect(
      results.map((result) => result.converted?.displayName),
      ['D Major', 'B Minor', 'C# Diminished', 'C Major'],
    );
  });

  test('keeps the same inversion position when target chord supports it', () {
    final chords = _defaultChordTutorials();
    final results = ChordTransposer.transposeSelections(
      selections: [
        SongChordSelection(
          chord: _chord(chords, 'A', 'Minor'),
          inversionIndex: 1,
        ),
      ],
      sourceScale: _scale('C', 'Major'),
      targetScale: _scale('D', 'Major'),
      availableChords: chords,
    );

    final converted = results.single.converted;
    expect(converted?.displayName, 'B Minor - First inversion');
    expect(converted?.keys, 'D, F#, B');
    expect(results.single.inversionPreserved, isTrue);
  });

  test('does not convert unsupported chord types', () {
    final chords = _defaultChordTutorials();

    final results = ChordTransposer.transposeSelections(
      selections: [SongChordSelection(chord: _chord(chords, 'C', 'Major 7'))],
      sourceScale: _scale('C', 'Major'),
      targetScale: _scale('D', 'Major'),
      availableChords: chords,
    );

    expect(results.single.targetRoot, isNull);
    expect(results.single.converted, isNull);
  });

  test('formats signed scale distance in tones', () {
    final downOneTone = ChordTransposer.signedIntervalBetween(
      _scale('D', 'Minor'),
      _scale('C', 'Minor'),
    );
    final upHalfTone = ChordTransposer.signedIntervalBetween(
      _scale('C', 'Major'),
      _scale('C#', 'Major'),
    );

    expect(downOneTone, -2);
    expect(ChordTransposer.formatToneDistance(downOneTone!), '-1');
    expect(upHalfTone, 1);
    expect(ChordTransposer.formatToneDistance(upHalfTone!), '+1/2');
  });
}

List<ChordTutorial> _defaultChordTutorials() {
  final now = DateTime(2026);
  return [
    for (var i = 0; i < DefaultChordCatalog.definitions.length; i++)
      ChordTutorial(
        id: i + 1,
        name: DefaultChordCatalog.definitions[i].name,
        type: DefaultChordCatalog.definitions[i].type,
        keys: DefaultChordCatalog.definitions[i].keys,
        imagePath: DefaultChordCatalog.definitions[i].imagePath,
        inversions: [
          for (final inversion in DefaultChordCatalog.definitions[i].inversions)
            ChordInversion(
              name: inversion.name,
              keys: inversion.keys,
              imagePath: inversion.imagePath,
            ),
        ],
        createdAt: now,
        updatedAt: now,
      ),
  ];
}

ChordTutorial _chord(
  List<ChordTutorial> chords,
  String name,
  String type,
) {
  return chords.firstWhere(
    (chord) => chord.name == name && chord.type == type,
  );
}

MusicalScale _scale(String name, String type) {
  final definition = DefaultScaleCatalog.definitions.firstWhere(
    (scale) => scale.name == name && scale.type == type,
  );
  final now = DateTime(2026);
  return MusicalScale(
    id: '$name $type'.hashCode,
    name: definition.name,
    type: definition.type,
    keys: definition.keys,
    formula: definition.formula,
    imagePath: definition.imagePath,
    createdAt: now,
    updatedAt: now,
  );
}
