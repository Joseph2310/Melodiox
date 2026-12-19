import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../piano/models/instrument.dart';
import '../../piano/models/piano_note.dart';
import '../../piano/models/piano_recording.dart';
import '../../piano/services/piano_audio.dart';
import '../../piano/services/recording_export_service.dart';
import '../../piano/widgets/piano_keyboard.dart';

class PianoScreen extends StatefulWidget {
  const PianoScreen({super.key});

  @override
  State<PianoScreen> createState() => _PianoScreenState();
}

class _PianoScreenState extends State<PianoScreen> {
  static const int minimumMidi = 36; // C2
  static const int maximumMidiExclusive = 96; // C7
  static const _exitConfirmationWindow = Duration(milliseconds: 1400);
  static const _ink = Color(0xFF0B1020);
  static const _panel = Color(0xFF151C32);
  static const _mint = Color(0xFF65E6C4);

  final _scaffoldKey = GlobalKey<ScaffoldState>();
  final _audio = PianoAudio();
  final _recordingExport = RecordingExportService();
  final _playedOctaves = <int>{};
  final _activeNotes = <int>{};
  final _quarterTonePitchClasses = <int>{};
  final _recordings = <PianoRecording>[];
  final _recordedNotes = <PianoRecordedNote>[];
  final _pendingRecordedNotes = <int, PendingPianoNote>{};
  final _playbackTimers = <Timer>[];
  final _playbackActiveNotes = <int>{};
  final _playingRecordingId = ValueNotifier<String?>(null);

  Timer? _metronomeTimer;
  Stopwatch? _recordingClock;
  int _nextTakeNumber = 1;
  int _visibleKeyCount = 22;
  int _startMidi = 55;
  int _recordingRangeStartMidi = 55;
  int _recordingRangeKeyCount = 22;
  int _transpose = 0;
  int _quarterToneCents = -50;
  int _bpm = 100;
  int _beat = 0;
  double _volume = 0.8;
  static const PianoInstrument _instrument = PianoInstrument.grandPiano;
  DateTime? _lastExitAttemptAt;
  bool _confirmedExit = false;
  bool _quarterToneSelectionMode = false;
  bool _showLabels = true;
  bool _showMetronome = true;
  bool _metronomeRunning = false;
  bool _pianoOnly = false;

  bool get _isRecording => _recordingClock?.isRunning ?? false;

  int get _maximumStartMidi => maximumMidiExclusive - _visibleKeyCount;

  List<PianoNote> get _notes => List<PianoNote>.generate(
        _visibleKeyCount,
        (index) => PianoNote(midiNumber: _startMidi + index),
      );

  List<PianoNote> get _fullRangeNotes => List<PianoNote>.generate(
        maximumMidiExclusive - minimumMidi,
        (index) => PianoNote(midiNumber: minimumMidi + index),
      );

  @override
  void initState() {
    super.initState();
    unawaited(_enterPianoMode());
  }

  @override
  void dispose() {
    _metronomeTimer?.cancel();
    _recordingClock?.stop();
    for (final timer in _playbackTimers) {
      timer.cancel();
    }
    _playingRecordingId.dispose();
    unawaited(_audio.dispose());
    unawaited(_leavePianoMode());
    super.dispose();
  }

  Future<void> _enterPianoMode() {
    return SystemChrome.setPreferredOrientations(const <DeviceOrientation>[
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
  }

  Future<void> _leavePianoMode() {
    return SystemChrome.setPreferredOrientations(const <DeviceOrientation>[
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
    ]);
  }

  void _handleBackAttempt() {
    final now = DateTime.now();
    final lastAttempt = _lastExitAttemptAt;
    if (lastAttempt != null &&
        now.difference(lastAttempt) <= _exitConfirmationWindow) {
      setState(() => _confirmedExit = true);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.of(context).pop();
      });
      return;
    }
    _lastExitAttemptAt = now;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(
            content: Text('Swipe or press back again to exit piano.')),
      );
  }

  ThemeData _pianoTheme() {
    final colorScheme = ColorScheme.fromSeed(
      seedColor: _mint,
      brightness: Brightness.dark,
      surface: _panel,
    );
    return ThemeData(
      colorScheme: colorScheme,
      scaffoldBackgroundColor: _ink,
      fontFamily: 'sans-serif',
      sliderTheme: const SliderThemeData(
        trackHeight: 3,
        thumbShape: RoundSliderThumbShape(enabledThumbRadius: 7),
      ),
      cardTheme: CardThemeData(
        color: _panel,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: const BorderSide(color: Color(0xFF26304E)),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: const Color(0xFF0F1629),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide.none,
        ),
      ),
    );
  }

  void _handleKeyDown(PianoNote note) {
    if (_activeNotes.contains(note.midiNumber)) return;
    final pitchClass = note.midiNumber % 12;
    var quarterTuned = _quarterTonePitchClasses.contains(pitchClass);
    if (_quarterToneSelectionMode) {
      setState(() {
        if (quarterTuned) {
          _quarterTonePitchClasses.remove(pitchClass);
          quarterTuned = false;
        } else {
          _quarterTonePitchClasses.add(pitchClass);
          quarterTuned = true;
        }
      });
    }
    _playNote(note, quarterTuned: quarterTuned);
  }

  void _handleKeyUp(PianoNote note) {
    if (_activeNotes.contains(note.midiNumber)) {
      setState(() => _activeNotes.remove(note.midiNumber));
    }
    final clock = _recordingClock;
    final pending = _pendingRecordedNotes.remove(note.midiNumber);
    if (clock != null && pending != null) {
      _recordedNotes.add(pending.finishAt(clock.elapsedMilliseconds));
    }
    _audio.releaseVoice(note.midiNumber);
  }

  void _playNote(PianoNote note, {required bool quarterTuned}) {
    final soundingMidi = note.midiNumber + _transpose;
    setState(() {
      _playedOctaves.add((soundingMidi ~/ 12) - 1);
      _activeNotes.add(note.midiNumber);
    });
    final clock = _recordingClock;
    if (clock != null && clock.isRunning) {
      _pendingRecordedNotes[note.midiNumber] = PendingPianoNote(
        physicalMidi: note.midiNumber,
        soundingMidi: soundingMidi,
        tuningCents: quarterTuned ? _quarterToneCents : 0,
        instrument: _instrument,
        startMilliseconds: clock.elapsedMilliseconds,
      );
    }
    unawaited(
      _audio.playInstrument(
        instrument: _instrument,
        midiNumber: note.midiNumber,
        transposeSemitones: _transpose,
        tuningCents: quarterTuned ? _quarterToneCents : 0,
        volume: _volume,
      ),
    );
  }

  void _toggleRecording() {
    if (_isRecording) {
      _stopRecording();
    } else {
      _startRecording();
    }
  }

  void _startRecording() {
    _stopPlayback();
    _recordedNotes.clear();
    _pendingRecordedNotes.clear();
    _recordingRangeStartMidi = _startMidi;
    _recordingRangeKeyCount = _visibleKeyCount;
    _recordingClock = Stopwatch()..start();
    setState(() {});
  }

  void _stopRecording() {
    final clock = _recordingClock;
    if (clock == null) return;
    clock.stop();
    final duration = clock.elapsedMilliseconds;
    for (final pending in _pendingRecordedNotes.values) {
      _recordedNotes.add(pending.finishAt(duration));
    }
    _pendingRecordedNotes.clear();
    _recordedNotes.sort(
      (a, b) => a.startMilliseconds.compareTo(b.startMilliseconds),
    );
    _recordingClock = null;

    final saved = _recordedNotes.isNotEmpty;
    if (saved) {
      var capturedDuration = duration;
      for (final note in _recordedNotes) {
        final noteEnd = note.startMilliseconds + note.durationMilliseconds;
        if (noteEnd > capturedDuration) capturedDuration = noteEnd;
      }
      final now = DateTime.now();
      _recordings.insert(
        0,
        PianoRecording(
          id: now.microsecondsSinceEpoch.toString(),
          title: 'Take ${_nextTakeNumber++}',
          createdAt: now,
          durationMilliseconds: capturedDuration,
          rangeStartMidi: _recordingRangeStartMidi,
          rangeKeyCount: _recordingRangeKeyCount,
          notes: List<PianoRecordedNote>.unmodifiable(_recordedNotes),
        ),
      );
    }
    _recordedNotes.clear();
    setState(() {});
    if (mounted) {
      final message = saved
          ? 'Recording saved temporarily in this session.'
          : 'Nothing was played, so no take was saved.';
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  void _playRecording(PianoRecording recording) {
    if (_playingRecordingId.value == recording.id) {
      _stopPlayback();
      return;
    }
    _stopPlayback();
    setState(() {
      _visibleKeyCount = recording.rangeKeyCount.clamp(8, 48);
      _startMidi = recording.rangeStartMidi.clamp(
        minimumMidi,
        maximumMidiExclusive - _visibleKeyCount,
      );
    });
    _playingRecordingId.value = recording.id;

    for (final event in recording.notes) {
      _playbackTimers.add(
        Timer(Duration(milliseconds: event.startMilliseconds), () {
          if (!mounted || _playingRecordingId.value != recording.id) return;
          setState(() {
            _activeNotes.add(event.physicalMidi);
            _playbackActiveNotes.add(event.physicalMidi);
            _playedOctaves.add((event.soundingMidi ~/ 12) - 1);
          });
          unawaited(
            _audio.playInstrument(
              instrument: event.instrument,
              midiNumber: event.physicalMidi,
              transposeSemitones: event.transposeSemitones,
              tuningCents: event.tuningCents,
              volume: _volume,
            ),
          );
        }),
      );
      _playbackTimers.add(
        Timer(
          Duration(
            milliseconds: event.startMilliseconds + event.durationMilliseconds,
          ),
          () {
            if (!mounted || _playingRecordingId.value != recording.id) return;
            _audio.releaseVoice(event.physicalMidi);
            setState(() {
              _activeNotes.remove(event.physicalMidi);
              _playbackActiveNotes.remove(event.physicalMidi);
            });
          },
        ),
      );
    }
    _playbackTimers.add(
      Timer(Duration(milliseconds: recording.durationMilliseconds + 120), () {
        if (_playingRecordingId.value == recording.id) _stopPlayback();
      }),
    );
  }

  void _stopPlayback() {
    for (final timer in _playbackTimers) {
      timer.cancel();
    }
    _playbackTimers.clear();
    if (mounted && _playbackActiveNotes.isNotEmpty) {
      setState(() => _activeNotes.removeAll(_playbackActiveNotes));
    }
    _playbackActiveNotes.clear();
    _audio.releaseAllVoices();
    _playingRecordingId.value = null;
  }

  Future<void> _exportKeys(PianoRecording recording) async {
    try {
      final path = await _recordingExport.exportKeyLog(recording);
      if (!mounted || path == null) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Key log saved.')));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not save the file: $error')),
      );
    }
  }

  Future<void> _openRecordings() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: const Color(0xFF0B1020),
      builder: (_) {
        return StatefulBuilder(
          builder: (sheetBodyContext, setSheetState) {
            return ValueListenableBuilder<String?>(
              valueListenable: _playingRecordingId,
              builder: (context, playingId, _) {
                return _RecordingsSheet(
                  recordings: _recordings,
                  playingRecordingId: playingId,
                  onPlay: (recording) {
                    Navigator.of(sheetBodyContext).pop();
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (mounted) _playRecording(recording);
                    });
                  },
                  onExportKeys: (recording) {
                    unawaited(_exportKeys(recording));
                  },
                  onDelete: (recording) {
                    if (_playingRecordingId.value == recording.id) {
                      _stopPlayback();
                    }
                    setState(() {
                      _recordings.removeWhere(
                        (item) => item.id == recording.id,
                      );
                    });
                    setSheetState(() {});
                  },
                );
              },
            );
          },
        );
      },
    );
  }

  void _setVisibleKeyCount(int value) {
    setState(() {
      _visibleKeyCount = value.clamp(8, 48);
      if (_startMidi > _maximumStartMidi) _startMidi = _maximumStartMidi;
    });
  }

  void _updateTranspose(int value) {
    setState(() => _transpose = value.clamp(-12, 12));
  }

  void _toggleMetronome() {
    if (_metronomeRunning) {
      _metronomeTimer?.cancel();
      setState(() {
        _metronomeRunning = false;
        _beat = 0;
      });
      return;
    }
    setState(() => _metronomeRunning = true);
    _playBeat();
    _scheduleMetronome();
  }

  void _scheduleMetronome() {
    _metronomeTimer?.cancel();
    _metronomeTimer = Timer.periodic(
      Duration(milliseconds: (60000 / _bpm).round()),
      (_) => _playBeat(),
    );
  }

  void _playBeat() {
    if (!mounted || !_metronomeRunning) return;
    setState(() => _beat = (_beat % 4) + 1);
    final asset = _beat == 1
        ? 'assets/audio/metronome/accent.wav'
        : 'assets/audio/metronome/click.wav';
    unawaited(
      _audio.playAsset(asset, volume: (_volume * 0.75).clamp(0.0, 1.0)),
    );
  }

  void _updateBpm(int value) {
    setState(() => _bpm = value.clamp(40, 220));
    if (_metronomeRunning) _scheduleMetronome();
  }

  @override
  Widget build(BuildContext context) {
    final notes = _notes;
    final rangeLabel = '${notes.first.label} – ${notes.last.label}';
    final playedOctaves = _playedOctaves.toList()..sort();
    final quarterPitchClasses = _quarterTonePitchClasses.toList()..sort();

    return Theme(
      data: _pianoTheme(),
      child: PopScope(
        canPop: _confirmedExit,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _handleBackAttempt();
        },
        child: Scaffold(
          key: _scaffoldKey,
          endDrawer: _SettingsDrawer(
            visibleKeyCount: _visibleKeyCount,
            rangeLabel: rangeLabel,
            showLabels: _showLabels,
            showMetronome: _showMetronome,
            pianoOnly: _pianoOnly,
            volume: _volume,
            transpose: _transpose,
            quarterToneCents: _quarterToneCents,
            quarterTonePitchClasses: quarterPitchClasses,
            playedOctaves: playedOctaves,
            onVisibleKeyCountChanged: _setVisibleKeyCount,
            onLabelsChanged: (value) => setState(() => _showLabels = value),
            onMetronomeVisibilityChanged: (value) {
              setState(() => _showMetronome = value);
            },
            onPianoOnlyChanged: (value) => setState(() => _pianoOnly = value),
            onVolumeChanged: (value) => setState(() => _volume = value),
            onTransposeChanged: _updateTranspose,
            onQuarterToneCentsChanged: (value) {
              setState(() => _quarterToneCents = value);
            },
            onClearQuarterTones: () {
              setState(() => _quarterTonePitchClasses.clear());
            },
            onResetDetection: () {
              setState(() => _playedOctaves.clear());
            },
          ),
          body: SafeArea(
            child: Stack(
              children: <Widget>[
                Column(
                  children: <Widget>[
                    if (!_pianoOnly)
                      _PerformanceToolbar(
                        rangeLabel: rangeLabel,
                        transpose: _transpose,
                        quarterToneCents: _quarterToneCents,
                        quarterToneCount: _quarterTonePitchClasses.length,
                        quarterToneSelectionMode: _quarterToneSelectionMode,
                        showMetronome: _showMetronome,
                        bpm: _bpm,
                        beat: _beat,
                        metronomeRunning: _metronomeRunning,
                        isRecording: _isRecording,
                        recordingCount: _recordings.length,
                        onTransposeDecrease: () =>
                            _updateTranspose(_transpose - 1),
                        onTransposeIncrease: () =>
                            _updateTranspose(_transpose + 1),
                        onQuarterToneToggle: () {
                          setState(() {
                            _quarterToneSelectionMode =
                                !_quarterToneSelectionMode;
                          });
                        },
                        onClearQuarterTones: () {
                          setState(() => _quarterTonePitchClasses.clear());
                        },
                        onMetronomeToggle: _toggleMetronome,
                        onBpmDecrease: () => _updateBpm(_bpm - 1),
                        onBpmIncrease: () => _updateBpm(_bpm + 1),
                        onRecordToggle: _toggleRecording,
                        onOpenRecordings: _openRecordings,
                        onPianoOnly: () => setState(() => _pianoOnly = true),
                        onOpenSettings: () {
                          _scaffoldKey.currentState?.openEndDrawer();
                        },
                      ),
                    if (!_pianoOnly && _quarterToneSelectionMode)
                      _QuarterToneBanner(
                        cents: _quarterToneCents,
                        selectedCount: _quarterTonePitchClasses.length,
                        onDone: () {
                          setState(() => _quarterToneSelectionMode = false);
                        },
                      ),
                    Expanded(
                      child: _KeyboardStage(
                        notes: notes,
                        fullRangeNotes: _fullRangeNotes,
                        rangeStartMidi: _startMidi,
                        rangeKeyCount: _visibleKeyCount,
                        activeNotes: _activeNotes,
                        quarterTonePitchClasses: _quarterTonePitchClasses,
                        quarterToneSelectionMode: _quarterToneSelectionMode,
                        quarterToneCents: _quarterToneCents,
                        showLabels: _showLabels,
                        pianoOnly: _pianoOnly,
                        rangeLabel: rangeLabel,
                        instrumentLabel: _instrument.label,
                        onNotePressed: _handleKeyDown,
                        onNoteReleased: _handleKeyUp,
                        onRangeStartChanged: (value) {
                          setState(() => _startMidi = value);
                        },
                      ),
                    ),
                  ],
                ),
                if (_pianoOnly)
                  PositionedDirectional(
                    top: 8,
                    end: 8,
                    child: Material(
                      color: const Color(0xD90B1020),
                      borderRadius: BorderRadius.circular(14),
                      child: IconButton(
                        key: const ValueKey('exit-piano-only'),
                        onPressed: () => setState(() => _pianoOnly = false),
                        tooltip: 'Exit piano-only mode',
                        icon: const Icon(Icons.fullscreen_exit_rounded),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PerformanceToolbar extends StatelessWidget {
  const _PerformanceToolbar({
    required this.rangeLabel,
    required this.transpose,
    required this.quarterToneCents,
    required this.quarterToneCount,
    required this.quarterToneSelectionMode,
    required this.showMetronome,
    required this.bpm,
    required this.beat,
    required this.metronomeRunning,
    required this.isRecording,
    required this.recordingCount,
    required this.onTransposeDecrease,
    required this.onTransposeIncrease,
    required this.onQuarterToneToggle,
    required this.onClearQuarterTones,
    required this.onMetronomeToggle,
    required this.onBpmDecrease,
    required this.onBpmIncrease,
    required this.onRecordToggle,
    required this.onOpenRecordings,
    required this.onPianoOnly,
    required this.onOpenSettings,
  });

  final String rangeLabel;
  final int transpose;
  final int quarterToneCents;
  final int quarterToneCount;
  final bool quarterToneSelectionMode;
  final bool showMetronome;
  final int bpm;
  final int beat;
  final bool metronomeRunning;
  final bool isRecording;
  final int recordingCount;
  final VoidCallback onTransposeDecrease;
  final VoidCallback onTransposeIncrease;
  final VoidCallback onQuarterToneToggle;
  final VoidCallback onClearQuarterTones;
  final VoidCallback onMetronomeToggle;
  final VoidCallback onBpmDecrease;
  final VoidCallback onBpmIncrease;
  final VoidCallback onRecordToggle;
  final VoidCallback onOpenRecordings;
  final VoidCallback onPianoOnly;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 64,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 7, 4, 7),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final showTitle = constraints.maxWidth >= 720;
            return Row(
              children: <Widget>[
                ClipRRect(
                  borderRadius: BorderRadius.circular(13),
                  child: Image.asset(
                    'assets/app_icon/pianola_logo_256.png',
                    key: const ValueKey('pianola-logo'),
                    fit: BoxFit.cover,
                    filterQuality: FilterQuality.medium,
                    width: 42,
                    height: 42,
                  ),
                ),
                if (showTitle) ...<Widget>[
                  const SizedBox(width: 9),
                  SizedBox(
                    width: 104,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        const Text(
                          'PIANOLA',
                          style: TextStyle(
                            fontSize: 14,
                            height: 1,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 0.8,
                          ),
                        ),
                        Text(
                          rangeLabel,
                          key: const ValueKey('visible-note-range'),
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Color(0xFFAAB3CE),
                            fontSize: 9,
                            height: 1,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(width: 8),
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: <Widget>[
                        _TransposeControl(
                          value: transpose,
                          onDecrease: onTransposeDecrease,
                          onIncrease: onTransposeIncrease,
                        ),
                        const SizedBox(width: 8),
                        _QuarterToneControl(
                          cents: quarterToneCents,
                          count: quarterToneCount,
                          selectionMode: quarterToneSelectionMode,
                          onToggle: onQuarterToneToggle,
                          onClear: onClearQuarterTones,
                        ),
                        if (showMetronome) ...<Widget>[
                          const SizedBox(width: 8),
                          _MetronomeControl(
                            bpm: bpm,
                            beat: beat,
                            isRunning: metronomeRunning,
                            onToggle: onMetronomeToggle,
                            onDecrease: onBpmDecrease,
                            onIncrease: onBpmIncrease,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 7),
                _ToolbarGroup(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      TextButton.icon(
                        key: const ValueKey('record-button'),
                        onPressed: onRecordToggle,
                        style: TextButton.styleFrom(
                          foregroundColor: isRecording
                              ? const Color(0xFFFF7A7A)
                              : const Color(0xFFF1F3F8),
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          minimumSize: const Size(0, 42),
                        ),
                        icon: Icon(
                          isRecording
                              ? Icons.stop_circle_outlined
                              : Icons.radio_button_checked_rounded,
                          size: 20,
                        ),
                        label: Text(
                          isRecording ? 'STOP' : 'REC',
                          style: const TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                      const _ToolbarDivider(),
                      Badge(
                        isLabelVisible: recordingCount > 0,
                        label: Text('$recordingCount'),
                        child: IconButton(
                          key: const ValueKey('recordings-button'),
                          onPressed: onOpenRecordings,
                          tooltip: 'Saved recordings',
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(Icons.library_music_rounded),
                        ),
                      ),
                      const _ToolbarDivider(),
                      IconButton(
                        key: const ValueKey('piano-only-button'),
                        onPressed: onPianoOnly,
                        tooltip: 'Piano only',
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.fullscreen_rounded),
                      ),
                      const _ToolbarDivider(),
                      IconButton(
                        key: const ValueKey('settings-button'),
                        onPressed: onOpenSettings,
                        tooltip: 'Pianola settings',
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.tune_rounded),
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _ToolbarDivider extends StatelessWidget {
  const _ToolbarDivider();

  @override
  Widget build(BuildContext context) =>
      Container(width: 1, height: 22, color: const Color(0xFF303A58));
}

class _TransposeControl extends StatelessWidget {
  const _TransposeControl({
    required this.value,
    required this.onDecrease,
    required this.onIncrease,
  });

  final int value;
  final VoidCallback onDecrease;
  final VoidCallback onIncrease;

  @override
  Widget build(BuildContext context) {
    return _ToolbarGroup(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          const Padding(
            padding: EdgeInsets.only(left: 9),
            child: Text(
              'TRANSPOSE',
              style: TextStyle(
                color: Color(0xFF8F9AB8),
                fontSize: 8,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
          _SmallIconButton(
            key: const ValueKey('decrease-transpose'),
            icon: Icons.remove_rounded,
            tooltip: 'Transpose down',
            onPressed: value > -12 ? onDecrease : null,
          ),
          SizedBox(
            width: 32,
            child: Text(
              value > 0 ? '+$value' : '$value',
              key: const ValueKey('transpose-value'),
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Color(0xFFFFA85F),
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
          _SmallIconButton(
            key: const ValueKey('increase-transpose'),
            icon: Icons.add_rounded,
            tooltip: 'Transpose up',
            onPressed: value < 12 ? onIncrease : null,
          ),
        ],
      ),
    );
  }
}

class _QuarterToneControl extends StatelessWidget {
  const _QuarterToneControl({
    required this.cents,
    required this.count,
    required this.selectionMode,
    required this.onToggle,
    required this.onClear,
  });

  final int cents;
  final int count;
  final bool selectionMode;
  final VoidCallback onToggle;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    return _ToolbarGroup(
      highlighted: selectionMode,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          TextButton.icon(
            key: const ValueKey('quarter-tone-mode'),
            onPressed: onToggle,
            style: TextButton.styleFrom(
              foregroundColor: selectionMode
                  ? const Color(0xFFDCCBFF)
                  : const Color(0xFFE5E9F5),
              padding: const EdgeInsets.symmetric(horizontal: 9),
            ),
            icon: const Icon(Icons.music_note_rounded, size: 17),
            label: Text(
              '¼ ${cents > 0 ? '+' : ''}$cents¢  •  $count',
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
          if (count > 0)
            _SmallIconButton(
              key: const ValueKey('clear-quarter-tones'),
              icon: Icons.clear_all_rounded,
              tooltip: 'Clear quarter tones',
              onPressed: onClear,
            ),
        ],
      ),
    );
  }
}

class _MetronomeControl extends StatelessWidget {
  const _MetronomeControl({
    required this.bpm,
    required this.beat,
    required this.isRunning,
    required this.onToggle,
    required this.onDecrease,
    required this.onIncrease,
  });

  final int bpm;
  final int beat;
  final bool isRunning;
  final VoidCallback onToggle;
  final VoidCallback onDecrease;
  final VoidCallback onIncrease;

  @override
  Widget build(BuildContext context) {
    return _ToolbarGroup(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          _SmallIconButton(
            key: const ValueKey('toggle-metronome'),
            icon: isRunning ? Icons.stop_rounded : Icons.play_arrow_rounded,
            tooltip: isRunning ? 'Stop metronome' : 'Start metronome',
            onPressed: onToggle,
            filled: true,
          ),
          Row(
            children: List<Widget>.generate(4, (index) {
              final active = isRunning && beat == index + 1;
              return AnimatedContainer(
                duration: const Duration(milliseconds: 90),
                width: active ? 8 : 5,
                height: active ? 8 : 5,
                margin: const EdgeInsets.symmetric(horizontal: 2),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: active
                      ? index == 0
                          ? const Color(0xFFFFA85F)
                          : const Color(0xFF65E6C4)
                      : const Color(0xFF46506D),
                ),
              );
            }),
          ),
          _SmallIconButton(
            key: const ValueKey('decrease-bpm'),
            icon: Icons.remove_rounded,
            tooltip: 'Decrease tempo',
            onPressed: onDecrease,
          ),
          SizedBox(
            width: 34,
            child: Text(
              '$bpm',
              key: const ValueKey('bpm-value'),
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Color(0xFFFFA85F),
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
          _SmallIconButton(
            key: const ValueKey('increase-bpm'),
            icon: Icons.add_rounded,
            tooltip: 'Increase tempo',
            onPressed: onIncrease,
          ),
        ],
      ),
    );
  }
}

class _ToolbarGroup extends StatelessWidget {
  const _ToolbarGroup({required this.child, this.highlighted = false});

  final Widget child;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 46,
      decoration: BoxDecoration(
        color: highlighted ? const Color(0xFF39275B) : const Color(0xFF151C32),
        borderRadius: BorderRadius.circular(13),
        border: Border.all(
          color:
              highlighted ? const Color(0xFF9C72EA) : const Color(0xFF26304E),
        ),
      ),
      child: child,
    );
  }
}

class _SmallIconButton extends StatelessWidget {
  const _SmallIconButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.filled = false,
    super.key,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      onPressed: onPressed,
      tooltip: tooltip,
      visualDensity: VisualDensity.compact,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 36, height: 40),
      style: filled
          ? IconButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.primaryContainer,
            )
          : null,
      icon: Icon(icon, size: 19),
    );
  }
}

class _QuarterToneBanner extends StatelessWidget {
  const _QuarterToneBanner({
    required this.cents,
    required this.selectedCount,
    required this.onDone,
  });

  final int cents;
  final int selectedCount;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 42,
      margin: const EdgeInsets.fromLTRB(8, 0, 8, 6),
      padding: const EdgeInsetsDirectional.only(start: 12, end: 4),
      decoration: BoxDecoration(
        color: const Color(0xFF39275B),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFF9C72EA)),
      ),
      child: Row(
        children: <Widget>[
          const Icon(
            Icons.touch_app_rounded,
            color: Color(0xFFDCCBFF),
            size: 19,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Tap multiple keys to tune them ${cents < 0 ? 'down' : 'up'} 50 cents • every octave • $selectedCount selected',
              key: const ValueKey('quarter-tone-instructions'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Color(0xFFE9E0FF),
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          TextButton(onPressed: onDone, child: const Text('Done')),
        ],
      ),
    );
  }
}

class _KeyboardStage extends StatelessWidget {
  const _KeyboardStage({
    required this.notes,
    required this.fullRangeNotes,
    required this.rangeStartMidi,
    required this.rangeKeyCount,
    required this.activeNotes,
    required this.quarterTonePitchClasses,
    required this.quarterToneSelectionMode,
    required this.quarterToneCents,
    required this.showLabels,
    required this.pianoOnly,
    required this.rangeLabel,
    required this.instrumentLabel,
    required this.onNotePressed,
    required this.onNoteReleased,
    required this.onRangeStartChanged,
  });

  final List<PianoNote> notes;
  final List<PianoNote> fullRangeNotes;
  final int rangeStartMidi;
  final int rangeKeyCount;
  final Set<int> activeNotes;
  final Set<int> quarterTonePitchClasses;
  final bool quarterToneSelectionMode;
  final int quarterToneCents;
  final bool showLabels;
  final bool pianoOnly;
  final String rangeLabel;
  final String instrumentLabel;
  final ValueChanged<PianoNote> onNotePressed;
  final ValueChanged<PianoNote> onNoteReleased;
  final ValueChanged<int> onRangeStartChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding:
          pianoOnly ? EdgeInsets.zero : const EdgeInsets.fromLTRB(8, 0, 8, 8),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final showInfo = !pianoOnly && constraints.maxHeight >= 290;
          final infoHeight = showInfo ? 38.0 : 0.0;
          final keyboardHeight =
              (constraints.maxHeight - infoHeight).clamp(0.0, 900.0).toDouble();
          return Container(
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: const Color(0xFF11172A),
              borderRadius:
                  pianoOnly ? BorderRadius.zero : BorderRadius.circular(17),
              border:
                  pianoOnly ? null : Border.all(color: const Color(0xFF26304E)),
            ),
            child: Column(
              children: <Widget>[
                if (showInfo)
                  SizedBox(
                    height: infoHeight,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Row(
                        children: <Widget>[
                          const Icon(
                            Icons.piano_rounded,
                            color: Color(0xFF65E6C4),
                            size: 18,
                          ),
                          const SizedBox(width: 7),
                          Text(
                            rangeLabel,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const Spacer(),
                          Text(
                            instrumentLabel,
                            key: const ValueKey('instrument-label'),
                            style: const TextStyle(
                              color: Color(0xFFAAB3CE),
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                Expanded(
                  child: PianoKeyboard(
                    notes: notes,
                    fullRangeNotes: fullRangeNotes,
                    rangeStartMidi: rangeStartMidi,
                    rangeKeyCount: rangeKeyCount,
                    activeNotes: activeNotes,
                    quarterTonePitchClasses: quarterTonePitchClasses,
                    quarterToneSelectionMode: quarterToneSelectionMode,
                    quarterToneCents: quarterToneCents,
                    showLabels: showLabels,
                    height: keyboardHeight,
                    onNotePressed: onNotePressed,
                    onNoteReleased: onNoteReleased,
                    onRangeStartChanged: onRangeStartChanged,
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _RecordingsSheet extends StatelessWidget {
  const _RecordingsSheet({
    required this.recordings,
    required this.playingRecordingId,
    required this.onPlay,
    required this.onExportKeys,
    required this.onDelete,
  });

  final List<PianoRecording> recordings;
  final String? playingRecordingId;
  final ValueChanged<PianoRecording> onPlay;
  final ValueChanged<PianoRecording> onExportKeys;
  final ValueChanged<PianoRecording> onDelete;

  @override
  Widget build(BuildContext context) {
    return FractionallySizedBox(
      heightFactor: 0.9,
      child: Column(
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 12, 8, 8),
            child: Row(
              children: <Widget>[
                const Icon(
                  Icons.library_music_rounded,
                  color: Color(0xFF65E6C4),
                ),
                const SizedBox(width: 10),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        'RECORDED TAKES',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 0.5,
                        ),
                      ),
                      Text(
                        'Temporary: these takes are cleared when the app closes.',
                        style: TextStyle(
                          color: Color(0xFFAAB3CE),
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  tooltip: 'Close',
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: recordings.isEmpty
                ? const _EmptyRecordings()
                : ListView.separated(
                    padding: const EdgeInsets.all(12),
                    itemCount: recordings.length,
                    separatorBuilder: (context, index) =>
                        const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      final recording = recordings[index];
                      final isPlaying = playingRecordingId == recording.id;
                      return Card(
                        margin: EdgeInsets.zero,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(12, 9, 8, 9),
                          child: Column(
                            children: <Widget>[
                              Row(
                                children: <Widget>[
                                  IconButton.filled(
                                    key: ValueKey(
                                      'play-recording-${recording.id}',
                                    ),
                                    onPressed: () => onPlay(recording),
                                    tooltip: isPlaying
                                        ? 'Stop playback'
                                        : 'Play and show pressed keys',
                                    style: IconButton.styleFrom(
                                      backgroundColor: isPlaying
                                          ? const Color(0xFFC84D5D)
                                          : const Color(0xFF287F72),
                                    ),
                                    icon: Icon(
                                      isPlaying
                                          ? Icons.stop_rounded
                                          : Icons.play_arrow_rounded,
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: <Widget>[
                                        Text(
                                          recording.title,
                                          style: const TextStyle(
                                            fontSize: 15,
                                            fontWeight: FontWeight.w900,
                                          ),
                                        ),
                                        Text(
                                          '${_formatClock(recording.createdAt)}  •  ${_formatDuration(recording.durationMilliseconds)}  •  ${recording.notes.length} notes',
                                          style: const TextStyle(
                                            color: Color(0xFFAAB3CE),
                                            fontSize: 11,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  OutlinedButton.icon(
                                    key: ValueKey(
                                      'export-keys-${recording.id}',
                                    ),
                                    onPressed: () => onExportKeys(recording),
                                    icon: const Icon(
                                      Icons.download_rounded,
                                      size: 17,
                                    ),
                                    label: const Text('KEYS .CSV'),
                                  ),
                                  IconButton(
                                    onPressed: () => onDelete(recording),
                                    tooltip: 'Delete this temporary take',
                                    icon: const Icon(
                                      Icons.delete_outline_rounded,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 7),
                              SizedBox(
                                height: 28,
                                child: ListView.separated(
                                  scrollDirection: Axis.horizontal,
                                  itemCount: recording.notes.length,
                                  separatorBuilder: (context, index) =>
                                      const SizedBox(width: 5),
                                  itemBuilder: (context, noteIndex) {
                                    final note = recording.notes[noteIndex];
                                    final quarter = note.tuningCents == 0
                                        ? ''
                                        : note.tuningCents < 0
                                            ? ' ¼↓'
                                            : ' ¼↑';
                                    return Container(
                                      alignment: Alignment.center,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 9,
                                      ),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFF222B45),
                                        borderRadius: BorderRadius.circular(14),
                                      ),
                                      child: Text(
                                        '${note.soundingLabel}$quarter  •  ${note.instrument.label}',
                                        style: const TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  static String _formatDuration(int milliseconds) {
    final duration = Duration(milliseconds: milliseconds);
    final minutes = duration.inMinutes;
    final seconds = duration.inSeconds.remainder(60).toString().padLeft(2, '0');
    final tenths = (duration.inMilliseconds.remainder(1000) ~/ 100);
    return '$minutes:$seconds.$tenths';
  }

  static String _formatClock(DateTime dateTime) {
    final hour = dateTime.hour.toString().padLeft(2, '0');
    final minute = dateTime.minute.toString().padLeft(2, '0');
    return '$hour:$minute';
  }
}

class _EmptyRecordings extends StatelessWidget {
  const _EmptyRecordings();

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(
            Icons.fiber_manual_record_outlined,
            size: 46,
            color: Color(0xFF65708F),
          ),
          SizedBox(height: 10),
          Text(
            'No recordings yet',
            style: TextStyle(fontWeight: FontWeight.w900),
          ),
          SizedBox(height: 4),
          Text(
            'Tap RECORD, play the piano, then tap STOP.',
            style: TextStyle(color: Color(0xFFAAB3CE)),
          ),
        ],
      ),
    );
  }
}

class _SettingsDrawer extends StatelessWidget {
  const _SettingsDrawer({
    required this.visibleKeyCount,
    required this.rangeLabel,
    required this.showLabels,
    required this.showMetronome,
    required this.pianoOnly,
    required this.volume,
    required this.transpose,
    required this.quarterToneCents,
    required this.quarterTonePitchClasses,
    required this.playedOctaves,
    required this.onVisibleKeyCountChanged,
    required this.onLabelsChanged,
    required this.onMetronomeVisibilityChanged,
    required this.onPianoOnlyChanged,
    required this.onVolumeChanged,
    required this.onTransposeChanged,
    required this.onQuarterToneCentsChanged,
    required this.onClearQuarterTones,
    required this.onResetDetection,
  });

  final int visibleKeyCount;
  final String rangeLabel;
  final bool showLabels;
  final bool showMetronome;
  final bool pianoOnly;
  final double volume;
  final int transpose;
  final int quarterToneCents;
  final List<int> quarterTonePitchClasses;
  final List<int> playedOctaves;
  final ValueChanged<int> onVisibleKeyCountChanged;
  final ValueChanged<bool> onLabelsChanged;
  final ValueChanged<bool> onMetronomeVisibilityChanged;
  final ValueChanged<bool> onPianoOnlyChanged;
  final ValueChanged<double> onVolumeChanged;
  final ValueChanged<int> onTransposeChanged;
  final ValueChanged<int> onQuarterToneCentsChanged;
  final VoidCallback onClearQuarterTones;
  final VoidCallback onResetDetection;

  @override
  Widget build(BuildContext context) {
    final drawerWidth = (MediaQuery.sizeOf(context).width * 0.75)
        .clamp(300.0, 430.0)
        .toDouble();
    return Drawer(
      width: drawerWidth,
      backgroundColor: const Color(0xFF11172A),
      child: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 24),
          children: <Widget>[
            Row(
              children: <Widget>[
                const Expanded(
                  child: Text(
                    'Pianola settings',
                    style: TextStyle(fontSize: 21, fontWeight: FontWeight.w900),
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  tooltip: 'Close settings',
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            const SizedBox(height: 14),
            const _SettingsHeading('KEYBOARD RANGE'),
            const SizedBox(height: 10),
            const Text(
              'Visible window size',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            TextFormField(
              key: ValueKey('visible-key-count-$visibleKeyCount'),
              initialValue: '$visibleKeyCount',
              keyboardType: TextInputType.number,
              textInputAction: TextInputAction.done,
              inputFormatters: <TextInputFormatter>[
                FilteringTextInputFormatter.digitsOnly,
              ],
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.view_week_rounded),
                suffixText: 'keys',
                helperText: 'Type any number from 8 to 48, then press Done.',
              ),
              onFieldSubmitted: (text) {
                final value = int.tryParse(text);
                if (value != null) onVisibleKeyCountChanged(value);
              },
            ),
            const SizedBox(height: 6),
            const Text(
              'Drag the blue window over the five-octave strip to choose the keys shown on the main piano.',
              style: TextStyle(color: Color(0xFFAAB3CE), fontSize: 11),
            ),
            const SizedBox(height: 8),
            Text(
              '$visibleKeyCount keys: $rangeLabel',
              key: const ValueKey('settings-note-range'),
              style: const TextStyle(
                color: Color(0xFF65E6C4),
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 20),
            const Divider(),
            const SizedBox(height: 12),
            const _SettingsHeading('TUNING'),
            const SizedBox(height: 8),
            Row(
              children: <Widget>[
                const Expanded(
                  child: Text(
                    'Transpose',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                IconButton.outlined(
                  onPressed: transpose > -12
                      ? () => onTransposeChanged(transpose - 1)
                      : null,
                  icon: const Icon(Icons.remove_rounded),
                ),
                SizedBox(
                  width: 54,
                  child: Text(
                    '${transpose > 0 ? '+' : ''}$transpose',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Color(0xFFFFA85F),
                      fontSize: 18,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
                IconButton.outlined(
                  onPressed: transpose < 12
                      ? () => onTransposeChanged(transpose + 1)
                      : null,
                  icon: const Icon(Icons.add_rounded),
                ),
              ],
            ),
            const SizedBox(height: 12),
            const Text(
              'Quarter-tone direction',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            SegmentedButton<int>(
              key: const ValueKey('quarter-tone-direction'),
              segments: const <ButtonSegment<int>>[
                ButtonSegment<int>(value: -50, label: Text('−50¢  ¼↓')),
                ButtonSegment<int>(value: 50, label: Text('+50¢  ¼↑')),
              ],
              selected: <int>{quarterToneCents},
              onSelectionChanged: (selection) {
                onQuarterToneCentsChanged(selection.first);
              },
            ),
            const SizedBox(height: 10),
            if (quarterTonePitchClasses.isEmpty)
              const Text(
                'No quarter-tone keys selected. Use the ¼ control above the piano, then tap multiple keys.',
                style: TextStyle(color: Color(0xFFAAB3CE), fontSize: 12),
              )
            else
              Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: <Widget>[
                  for (final pitchClass in quarterTonePitchClasses)
                    Chip(
                      label: Text(
                        '${PianoNote(midiNumber: 60 + pitchClass).name} ${quarterToneCents < 0 ? '¼↓' : '¼↑'}',
                      ),
                    ),
                  TextButton.icon(
                    onPressed: onClearQuarterTones,
                    icon: const Icon(Icons.clear_all_rounded),
                    label: const Text('Clear'),
                  ),
                ],
              ),
            const SizedBox(height: 18),
            const Divider(),
            const SizedBox(height: 12),
            const _SettingsHeading('DISPLAY & SOUND'),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: const Text('Piano-only mode'),
              subtitle: const Text('Hide every control and maximize the keys'),
              value: pianoOnly,
              onChanged: onPianoOnlyChanged,
            ),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: const Text('Metronome on main screen'),
              value: showMetronome,
              onChanged: onMetronomeVisibilityChanged,
            ),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: const Text('Key labels'),
              value: showLabels,
              onChanged: onLabelsChanged,
            ),
            Row(
              children: <Widget>[
                const Icon(Icons.volume_down_rounded),
                Expanded(
                  child: Slider(
                    key: const ValueKey('volume-slider'),
                    value: volume,
                    onChanged: onVolumeChanged,
                  ),
                ),
                SizedBox(
                  width: 42,
                  child: Text(
                    '${(volume * 100).round()}%',
                    textAlign: TextAlign.end,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            const Divider(),
            const SizedBox(height: 12),
            const _SettingsHeading('PLAYED NOTES'),
            const SizedBox(height: 8),
            if (playedOctaves.isEmpty)
              const Text(
                'Play a key to begin tracking.',
                style: TextStyle(color: Color(0xFFAAB3CE)),
              )
            else ...<Widget>[
              Wrap(
                spacing: 7,
                runSpacing: 7,
                children: <Widget>[
                  for (final octave in playedOctaves)
                    Chip(label: Text('Octave $octave')),
                ],
              ),
              TextButton.icon(
                onPressed: onResetDetection,
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Reset tracking'),
              ),
            ],
            const SizedBox(height: 16),
            const Text(
              'Sounds: Splendid Grand Piano • FluidR3 GM String Ensemble',
              style: TextStyle(color: Color(0xFF8F9AB8), fontSize: 10),
            ),
          ],
        ),
      ),
    );
  }
}

class _SettingsHeading extends StatelessWidget {
  const _SettingsHeading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: const TextStyle(
        color: Color(0xFF8F9AB8),
        fontSize: 10,
        fontWeight: FontWeight.w900,
        letterSpacing: 1.1,
      ),
    );
  }
}
