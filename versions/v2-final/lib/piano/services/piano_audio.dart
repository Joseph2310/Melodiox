import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';

import '../models/instrument.dart';

class PianoAudio {
  static const int maximumPolyphony = 32;
  static const double _grandPianoSampleGain = 0.45;

  final Set<AudioPlayer> _activePlayers = <AudioPlayer>{};
  final Map<int, _ActiveVoice> _voices = <int, _ActiveVoice>{};
  bool _isDisposed = false;

  static PianoSampleMapping mappingFor({
    required int midiNumber,
    int transposeSemitones = 0,
    int tuningCents = 0,
  }) {
    final baseMidi = midiNumber + transposeSemitones;
    final targetMidi = baseMidi + (tuningCents / 100.0);
    var nearest = _pianoSamples.first;
    var nearestDistance = (targetMidi - nearest.midiNumber).abs();
    for (final sample in _pianoSamples.skip(1)) {
      final distance = (targetMidi - sample.midiNumber).abs();
      if (distance < nearestDistance ||
          (distance == nearestDistance && sample.midiNumber == baseMidi)) {
        nearest = sample;
        nearestDistance = distance;
      }
    }
    final pitchFactor =
        math.pow(2, (targetMidi - nearest.midiNumber) / 12).toDouble();
    return PianoSampleMapping(
      assetPath: 'assets/audio/grand_piano/${nearest.fileName}',
      sourceMidi: nearest.midiNumber,
      targetMidi: targetMidi,
      pitchFactor: pitchFactor,
    );
  }

  static PianoSampleMapping mappingForInstrument({
    required PianoInstrument instrument,
    required int midiNumber,
    int transposeSemitones = 0,
    int tuningCents = 0,
  }) {
    return mappingFor(
      midiNumber: midiNumber,
      transposeSemitones: transposeSemitones,
      tuningCents: tuningCents,
    );
  }

  Future<void> playInstrument({
    required PianoInstrument instrument,
    required int midiNumber,
    required int transposeSemitones,
    required int tuningCents,
    double volume = 0.8,
  }) {
    final mapping = mappingForInstrument(
      instrument: instrument,
      midiNumber: midiNumber,
      transposeSemitones: transposeSemitones,
      tuningCents: tuningCents,
    );
    return _play(
      mapping.assetPath,
      volume: (volume * _grandPianoSampleGain).clamp(0.0, 1.0),
      pitchFactor: mapping.pitchFactor,
      voiceKey: midiNumber,
    );
  }

  Future<void> playPiano({
    required int midiNumber,
    required int transposeSemitones,
    required int tuningCents,
    double volume = 0.8,
  }) {
    return playInstrument(
      instrument: PianoInstrument.grandPiano,
      midiNumber: midiNumber,
      transposeSemitones: transposeSemitones,
      tuningCents: tuningCents,
      volume: volume,
    );
  }

  Future<void> playAsset(String assetPath, {double volume = 0.8}) {
    return _play(assetPath, volume: volume, voiceKey: null);
  }

  /// Releases one physical key with a short, natural grand-piano tail.
  void releaseVoice(int midiNumber) {
    final voice = _voices[midiNumber];
    if (voice == null) return;
    voice.released = true;
    if (voice.started) unawaited(_releaseWithEnvelope(voice));
  }

  void releaseAllVoices() {
    final voices = _voices.values.toList(growable: false);
    _voices.clear();
    for (final voice in voices) {
      voice.released = true;
      if (voice.started) unawaited(_releaseWithEnvelope(voice));
    }
  }

  Future<void> _play(
    String assetPath, {
    required double volume,
    required int? voiceKey,
    double pitchFactor = 1,
  }) async {
    if (_isDisposed) return;

    if (voiceKey != null) {
      final previousVoice = _voices.remove(voiceKey);
      if (previousVoice != null) {
        previousVoice.cancelled = true;
        if (previousVoice.started) {
          unawaited(
            _fadeAndRelease(
              previousVoice,
              delay: Duration.zero,
              fade: const Duration(milliseconds: 45),
            ),
          );
        }
      }
      if (_isDisposed) return;
    }

    if (_activePlayers.length >= maximumPolyphony) {
      await _release(_activePlayers.first);
    }
    final player = AudioPlayer();
    final voice =
        voiceKey == null ? null : _ActiveVoice(player: player, volume: volume);
    _activePlayers.add(player);
    if (voiceKey != null && voice != null) _voices[voiceKey] = voice;

    try {
      await player.setAsset(assetPath);
      if (_isDisposed || (voice?.cancelled ?? false)) {
        await _release(player);
        return;
      }
      await player.setVolume(volume);
      if ((pitchFactor - 1).abs() > 0.0001) {
        try {
          await player.setPitch(pitchFactor);
        } catch (error) {
          // Some browser audio backends do not expose independent pitch.
          debugPrint('Independent pitch is unavailable; using rate: $error');
          await player.setSpeed(pitchFactor);
        }
      }
      unawaited(player.play());
      if (voice != null) {
        voice.started = true;
        if (voice.released) unawaited(_releaseWithEnvelope(voice));
      }
      final duration = player.duration ?? const Duration(seconds: 6);
      final releaseAfter = Duration(
        milliseconds: math.min(duration.inMilliseconds + 250, 10000),
      );
      Timer(releaseAfter, () => unawaited(_release(player)));
    } catch (error) {
      debugPrint('Could not play $assetPath: $error');
      await _release(player);
    }
  }

  Future<void> _releaseWithEnvelope(_ActiveVoice voice) {
    return _fadeAndRelease(
      voice,
      delay: const Duration(milliseconds: 760),
      fade: const Duration(milliseconds: 260),
    );
  }

  Future<void> _fadeAndRelease(
    _ActiveVoice voice, {
    required Duration delay,
    required Duration fade,
  }) async {
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    if (!_activePlayers.contains(voice.player)) return;
    const steps = 6;
    final stepDelay = Duration(
      microseconds: math.max(1, fade.inMicroseconds ~/ steps),
    );
    for (var step = 1; step <= steps; step++) {
      if (!_activePlayers.contains(voice.player)) return;
      try {
        await voice.player.setVolume(voice.volume * (1 - (step / steps)));
      } catch (_) {
        return;
      }
      await Future<void>.delayed(stepDelay);
    }
    await _release(voice.player);
  }

  Future<void> _release(AudioPlayer player) async {
    if (!_activePlayers.remove(player)) return;
    _voices.removeWhere((_, voice) => identical(voice.player, player));
    await player.dispose();
  }

  Future<void> dispose() async {
    _isDisposed = true;
    final players = _activePlayers.toList(growable: false);
    _activePlayers.clear();
    _voices.clear();
    await Future.wait(players.map((player) => player.dispose()));
  }
}

class _ActiveVoice {
  _ActiveVoice({required this.player, required this.volume});

  final AudioPlayer player;
  final double volume;
  bool started = false;
  bool released = false;
  bool cancelled = false;
}

class PianoSampleMapping {
  const PianoSampleMapping({
    required this.assetPath,
    required this.sourceMidi,
    required this.targetMidi,
    required this.pitchFactor,
  });

  final String assetPath;
  final int sourceMidi;
  final double targetMidi;
  final double pitchFactor;
}

class _PianoSample {
  const _PianoSample(this.midiNumber, this.fileName);

  final int midiNumber;
  final String fileName;
}

const List<_PianoSample> _pianoSamples = <_PianoSample>[
  _PianoSample(23, 'm23.m4a'),
  _PianoSample(27, 'm27.m4a'),
  _PianoSample(29, 'm29.m4a'),
  _PianoSample(31, 'm31.m4a'),
  _PianoSample(33, 'm33.m4a'),
  _PianoSample(35, 'm35.m4a'),
  _PianoSample(37, 'm37.m4a'),
  _PianoSample(38, 'm38.m4a'),
  _PianoSample(40, 'm40.m4a'),
  _PianoSample(41, 'm41.m4a'),
  _PianoSample(43, 'm43.m4a'),
  _PianoSample(45, 'm45.m4a'),
  _PianoSample(47, 'm47.m4a'),
  _PianoSample(48, 'm48.m4a'),
  _PianoSample(50, 'm50.m4a'),
  _PianoSample(52, 'm52.m4a'),
  _PianoSample(53, 'm53.m4a'),
  _PianoSample(55, 'm55.m4a'),
  _PianoSample(56, 'm56.m4a'),
  _PianoSample(57, 'm57.m4a'),
  _PianoSample(58, 'm58.m4a'),
  _PianoSample(59, 'm59.m4a'),
  _PianoSample(60, 'm60.m4a'),
  _PianoSample(62, 'm62.m4a'),
  _PianoSample(64, 'm64.m4a'),
  _PianoSample(65, 'm65.m4a'),
  _PianoSample(67, 'm67.m4a'),
  _PianoSample(69, 'm69.m4a'),
  _PianoSample(71, 'm71.m4a'),
  _PianoSample(72, 'm72.m4a'),
  _PianoSample(74, 'm74.m4a'),
  _PianoSample(76, 'm76.m4a'),
  _PianoSample(77, 'm77.m4a'),
  _PianoSample(79, 'm79.m4a'),
  _PianoSample(80, 'm80.m4a'),
  _PianoSample(81, 'm81.m4a'),
  _PianoSample(82, 'm82.m4a'),
  _PianoSample(83, 'm83.m4a'),
  _PianoSample(85, 'm85.m4a'),
  _PianoSample(86, 'm86.m4a'),
  _PianoSample(87, 'm87.m4a'),
  _PianoSample(88, 'm88.m4a'),
  _PianoSample(89, 'm89.m4a'),
  _PianoSample(90, 'm90.m4a'),
  _PianoSample(91, 'm91.m4a'),
  _PianoSample(92, 'm92.m4a'),
  _PianoSample(93, 'm93.m4a'),
  _PianoSample(94, 'm94.m4a'),
  _PianoSample(95, 'm95.m4a'),
  _PianoSample(96, 'm96.m4a'),
  _PianoSample(97, 'm97.m4a'),
  _PianoSample(98, 'm98.m4a'),
  _PianoSample(99, 'm99.m4a'),
  _PianoSample(100, 'm100.m4a'),
  _PianoSample(101, 'm101.m4a'),
  _PianoSample(102, 'm102.m4a'),
  _PianoSample(103, 'm103.m4a'),
  _PianoSample(104, 'm104.m4a'),
  _PianoSample(105, 'm105.m4a'),
  _PianoSample(106, 'm106.m4a'),
  _PianoSample(107, 'm107.m4a'),
  _PianoSample(108, 'm108.m4a'),
];
