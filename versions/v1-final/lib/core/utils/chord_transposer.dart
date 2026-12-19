import '../../domain/entities/chord_tutorial.dart';
import '../../domain/entities/musical_scale.dart';
import '../../domain/entities/song_chord_item.dart';
import '../constants/music_keys.dart';

class ChordTranspositionResult {
  const ChordTranspositionResult({
    required this.source,
    required this.targetRoot,
    required this.converted,
    required this.inversionPreserved,
  });

  final SongChordSelection source;
  final String? targetRoot;
  final SongChordSelection? converted;
  final bool inversionPreserved;

  bool get isConverted => converted != null;
  bool get usedRootFallback =>
      source.inversionIndex != null && converted != null && !inversionPreserved;
}

class ChordTransposer {
  const ChordTransposer._();

  static const supportedChordTypes = <String>[
    'Major',
    'Minor',
    'Diminished',
  ];

  static bool isSupportedChordType(String type) {
    return supportedChordTypes.any(
      (supportedType) => _normalize(supportedType) == _normalize(type),
    );
  }

  static List<ChordTranspositionResult> transposeSelections({
    required List<SongChordSelection> selections,
    required MusicalScale sourceScale,
    required MusicalScale targetScale,
    required List<ChordTutorial> availableChords,
  }) {
    final interval = intervalBetween(sourceScale, targetScale);
    if (interval == null) {
      return [
        for (final selection in selections)
          ChordTranspositionResult(
            source: selection,
            targetRoot: null,
            converted: null,
            inversionPreserved: false,
          ),
      ];
    }

    return [
      for (final selection in selections)
        _transposeSelection(
          selection: selection,
          interval: interval,
          targetScale: targetScale,
          availableChords: availableChords,
        ),
    ];
  }

  static int? intervalBetween(MusicalScale source, MusicalScale target) {
    final sourcePitch = pitchClass(source.name);
    final targetPitch = pitchClass(target.name);
    if (sourcePitch == null || targetPitch == null) {
      return null;
    }
    return (targetPitch - sourcePitch) % 12;
  }

  static int? signedIntervalBetween(MusicalScale source, MusicalScale target) {
    final interval = intervalBetween(source, target);
    if (interval == null) {
      return null;
    }
    return interval > 6 ? interval - 12 : interval;
  }

  static String formatToneDistance(int semitones) {
    if (semitones == 0) {
      return '0';
    }
    final sign = semitones > 0 ? '+' : '-';
    final absolute = semitones.abs();
    final whole = absolute ~/ 2;
    final hasHalf = absolute.isOdd;
    final value = switch ((whole, hasHalf)) {
      (0, true) => '1/2',
      (_, false) => whole.toString(),
      _ => '$whole 1/2',
    };
    return '$sign$value';
  }

  static int? pitchClass(String value) {
    final match = RegExp(r'^\s*([A-Ga-g])([#b]*)').firstMatch(value);
    if (match == null) {
      return null;
    }
    final letter = match.group(1)!.toUpperCase();
    final base = _naturalPitchClasses[letter];
    if (base == null) {
      return null;
    }
    var offset = 0;
    for (final rune in match.group(2)!.runes) {
      if (rune == '#'.codeUnitAt(0)) {
        offset++;
      } else if (rune == 'b'.codeUnitAt(0)) {
        offset--;
      }
    }
    return (base + offset) % 12;
  }

  static ChordTranspositionResult _transposeSelection({
    required SongChordSelection selection,
    required int interval,
    required MusicalScale targetScale,
    required List<ChordTutorial> availableChords,
  }) {
    final sourcePitch = pitchClass(selection.chord.name);
    if (sourcePitch == null || !isSupportedChordType(selection.chord.type)) {
      return ChordTranspositionResult(
        source: selection,
        targetRoot: null,
        converted: null,
        inversionPreserved: false,
      );
    }

    final targetPitch = (sourcePitch + interval) % 12;
    final targetChord = _findChord(
      targetPitch: targetPitch,
      sourceType: selection.chord.type,
      targetScale: targetScale,
      availableChords: availableChords,
    );
    if (targetChord == null) {
      return ChordTranspositionResult(
        source: selection,
        targetRoot: _preferredRootName(targetPitch, targetScale),
        converted: null,
        inversionPreserved: false,
      );
    }

    final requestedInversion = selection.inversionIndex;
    final convertedInversion = requestedInversion != null &&
            requestedInversion >= 0 &&
            requestedInversion < targetChord.inversions.length
        ? requestedInversion
        : null;

    return ChordTranspositionResult(
      source: selection,
      targetRoot: targetChord.name,
      converted: SongChordSelection(
        chord: targetChord,
        inversionIndex: convertedInversion,
      ),
      inversionPreserved: requestedInversion == null ||
          convertedInversion == requestedInversion,
    );
  }

  static ChordTutorial? _findChord({
    required int targetPitch,
    required String sourceType,
    required MusicalScale targetScale,
    required List<ChordTutorial> availableChords,
  }) {
    final normalizedType = _normalize(sourceType);
    final matches = availableChords.where((chord) {
      return _normalize(chord.type) == normalizedType &&
          pitchClass(chord.name) == targetPitch;
    }).toList(growable: false);
    if (matches.isEmpty) {
      return null;
    }

    final preferredNames = _preferredRootNames(targetPitch, targetScale);
    for (final name in preferredNames) {
      final normalizedName = _normalize(name);
      for (final chord in matches) {
        if (_normalize(chord.name) == normalizedName) {
          return chord;
        }
      }
    }

    final sortedMatches = [...matches]..sort(_compareChords);
    return sortedMatches.first;
  }

  static String? _preferredRootName(int targetPitch, MusicalScale targetScale) {
    final names = _preferredRootNames(targetPitch, targetScale);
    return names.isEmpty ? null : names.first;
  }

  static List<String> _preferredRootNames(
    int targetPitch,
    MusicalScale targetScale,
  ) {
    final preferred = <String>[];
    void add(String? name) {
      if (name == null || pitchClass(name) != targetPitch) {
        return;
      }
      if (!preferred.any((item) => _normalize(item) == _normalize(name))) {
        preferred.add(name);
      }
    }

    for (final note in _notesInScale(targetScale)) {
      add(note);
    }
    add(targetScale.name);

    final preferFlats = _preferFlats(targetScale);
    add(preferFlats ? _flatNames[targetPitch] : _sharpNames[targetPitch]);
    add(preferFlats ? _sharpNames[targetPitch] : _flatNames[targetPitch]);

    for (final key in MusicKeys.values) {
      add(key);
    }
    return preferred;
  }

  static List<String> _notesInScale(MusicalScale scale) {
    return RegExp(r'[A-Ga-g][#b]*')
        .allMatches(scale.keys)
        .map((match) => match.group(0)!)
        .toList(growable: false);
  }

  static bool _preferFlats(MusicalScale scale) {
    if (scale.name.contains('b')) {
      return true;
    }
    if (scale.name.contains('#')) {
      return false;
    }
    final notes = _notesInScale(scale);
    final flatCount = notes.where((note) => note.contains('b')).length;
    final sharpCount = notes.where((note) => note.contains('#')).length;
    if (flatCount != sharpCount) {
      return flatCount > sharpCount;
    }
    return false;
  }

  static int _compareChords(ChordTutorial left, ChordTutorial right) {
    final leftOrder = _musicKeyOrder(left.name);
    final rightOrder = _musicKeyOrder(right.name);
    if (leftOrder != rightOrder) {
      return leftOrder.compareTo(rightOrder);
    }
    return left.displayName.toLowerCase().compareTo(
          right.displayName.toLowerCase(),
        );
  }

  static int _musicKeyOrder(String value) {
    final normalized = _normalize(value);
    for (var index = 0; index < MusicKeys.values.length; index++) {
      if (_normalize(MusicKeys.values[index]) == normalized) {
        return index;
      }
    }
    return MusicKeys.values.length;
  }

  static String _normalize(String value) => value.trim().toLowerCase();

  static const _naturalPitchClasses = <String, int>{
    'C': 0,
    'D': 2,
    'E': 4,
    'F': 5,
    'G': 7,
    'A': 9,
    'B': 11,
  };

  static const _sharpNames = <int, String>{
    0: 'C',
    1: 'C#',
    2: 'D',
    3: 'D#',
    4: 'E',
    5: 'F',
    6: 'F#',
    7: 'G',
    8: 'G#',
    9: 'A',
    10: 'A#',
    11: 'B',
  };

  static const _flatNames = <int, String>{
    0: 'C',
    1: 'Db',
    2: 'D',
    3: 'Eb',
    4: 'E',
    5: 'F',
    6: 'Gb',
    7: 'G',
    8: 'Ab',
    9: 'A',
    10: 'Bb',
    11: 'B',
  };
}
