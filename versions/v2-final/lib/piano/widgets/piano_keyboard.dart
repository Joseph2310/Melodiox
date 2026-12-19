import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/piano_note.dart';

class PianoKeyboard extends StatefulWidget {
  const PianoKeyboard({
    required this.notes,
    required this.fullRangeNotes,
    required this.rangeStartMidi,
    required this.rangeKeyCount,
    required this.activeNotes,
    required this.quarterTonePitchClasses,
    required this.quarterToneSelectionMode,
    required this.quarterToneCents,
    required this.showLabels,
    required this.height,
    required this.onNotePressed,
    required this.onNoteReleased,
    required this.onRangeStartChanged,
    super.key,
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
  final double height;
  final ValueChanged<PianoNote> onNotePressed;
  final ValueChanged<PianoNote> onNoteReleased;
  final ValueChanged<int> onRangeStartChanged;

  @override
  State<PianoKeyboard> createState() => _PianoKeyboardState();
}

class _PianoKeyboardState extends State<PianoKeyboard> {
  static const double _navigatorHeight = 44;
  double _dragGrabOffsetKeys = 0;

  void _beginNavigatorDrag(double localX, double width) {
    if (widget.fullRangeNotes.isEmpty || width <= 0) return;
    final firstMidi = widget.fullRangeNotes.first.midiNumber;
    final pointerIndex = (localX / width) * widget.fullRangeNotes.length;
    final startIndex = widget.rangeStartMidi - firstMidi;
    final endIndex = startIndex + widget.rangeKeyCount;
    if (pointerIndex >= startIndex && pointerIndex <= endIndex) {
      _dragGrabOffsetKeys = pointerIndex - startIndex;
    } else {
      _dragGrabOffsetKeys = widget.rangeKeyCount / 2;
      _moveNavigatorDrag(localX, width);
    }
  }

  void _moveNavigatorDrag(double localX, double width) {
    if (widget.fullRangeNotes.isEmpty || width <= 0) return;
    final firstMidi = widget.fullRangeNotes.first.midiNumber;
    final totalKeys = widget.fullRangeNotes.length;
    final pointerIndex = (localX / width) * totalKeys;
    final maximumStart = firstMidi + totalKeys - widget.rangeKeyCount;
    final nextStart = (firstMidi + pointerIndex - _dragGrabOffsetKeys)
        .round()
        .clamp(firstMidi, maximumStart);
    if (nextStart != widget.rangeStartMidi) {
      widget.onRangeStartChanged(nextStart);
    }
  }

  void _tapNavigator(double localX, double width) {
    _dragGrabOffsetKeys = widget.rangeKeyCount / 2;
    _moveNavigatorDrag(localX, width);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final availableWidth = math.max(constraints.maxWidth, 0.0);
        final keysHeight = math.max(
          0.0,
          math.min(widget.height, constraints.maxHeight) - _navigatorHeight,
        );
        return Column(
          children: <Widget>[
            SizedBox(
              key: const ValueKey('keyboard-navigator'),
              height: _navigatorHeight,
              width: double.infinity,
              child: LayoutBuilder(
                builder: (context, navigatorConstraints) {
                  final navigatorWidth = navigatorConstraints.maxWidth;
                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapUp: (details) {
                      _tapNavigator(details.localPosition.dx, navigatorWidth);
                    },
                    onHorizontalDragStart: (details) {
                      _beginNavigatorDrag(
                        details.localPosition.dx,
                        navigatorWidth,
                      );
                    },
                    onHorizontalDragUpdate: (details) {
                      _moveNavigatorDrag(
                        details.localPosition.dx,
                        navigatorWidth,
                      );
                    },
                    child: CustomPaint(
                      painter: _KeyboardNavigatorPainter(
                        notes: widget.fullRangeNotes,
                        activeNotes: widget.activeNotes,
                        rangeStartMidi: widget.rangeStartMidi,
                        rangeKeyCount: widget.rangeKeyCount,
                      ),
                    ),
                  );
                },
              ),
            ),
            Expanded(
              child: SizedBox(
                key: const ValueKey('visible-piano-keys'),
                width: availableWidth,
                height: keysHeight,
                child: _KeyboardStack(
                  notes: widget.notes,
                  activeNotes: widget.activeNotes,
                  quarterTonePitchClasses: widget.quarterTonePitchClasses,
                  quarterToneSelectionMode: widget.quarterToneSelectionMode,
                  quarterToneCents: widget.quarterToneCents,
                  showLabels: widget.showLabels,
                  height: keysHeight,
                  width: availableWidth,
                  onNotePressed: widget.onNotePressed,
                  onNoteReleased: widget.onNoteReleased,
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _KeyboardStack extends StatefulWidget {
  const _KeyboardStack({
    required this.notes,
    required this.activeNotes,
    required this.quarterTonePitchClasses,
    required this.quarterToneSelectionMode,
    required this.quarterToneCents,
    required this.showLabels,
    required this.height,
    required this.width,
    required this.onNotePressed,
    required this.onNoteReleased,
  });

  final List<PianoNote> notes;
  final Set<int> activeNotes;
  final Set<int> quarterTonePitchClasses;
  final bool quarterToneSelectionMode;
  final int quarterToneCents;
  final bool showLabels;
  final double height;
  final double width;
  final ValueChanged<PianoNote> onNotePressed;
  final ValueChanged<PianoNote> onNoteReleased;

  @override
  State<_KeyboardStack> createState() => _KeyboardStackState();
}

class _KeyboardStackState extends State<_KeyboardStack> {
  final Map<int, PianoNote> _pointerNotes = <int, PianoNote>{};

  PianoNote? _noteAt(Offset position) {
    if (widget.notes.isEmpty ||
        widget.width <= 0 ||
        widget.height <= 0 ||
        position.dx < 0 ||
        position.dy < 0 ||
        position.dx >= widget.width ||
        position.dy >= widget.height) {
      return null;
    }

    final whiteNotes = widget.notes.where((note) => !note.isBlack).toList();
    if (whiteNotes.isEmpty) return null;
    final whiteKeyWidth = widget.width / whiteNotes.length;
    final blackKeyWidth = whiteKeyWidth * 0.62;

    if (position.dy < widget.height * 0.64) {
      var whiteIndex = 0;
      for (final note in widget.notes) {
        if (!note.isBlack) {
          whiteIndex++;
          continue;
        }
        final left = ((whiteIndex * whiteKeyWidth) - (blackKeyWidth / 2)).clamp(
          0.0,
          widget.width - blackKeyWidth,
        );
        if (Rect.fromLTWH(
          left,
          0,
          blackKeyWidth,
          widget.height * 0.64,
        ).contains(position)) {
          return note;
        }
      }
    }

    final whiteIndex = (position.dx / whiteKeyWidth).floor().clamp(
          0,
          whiteNotes.length - 1,
        );
    return whiteNotes[whiteIndex];
  }

  void _handlePointerDown(PointerDownEvent event) {
    final note = _noteAt(event.localPosition);
    if (note == null) return;
    _pointerNotes[event.pointer] = note;
    widget.onNotePressed(note);
  }

  void _handlePointerMove(PointerMoveEvent event) {
    final previous = _pointerNotes[event.pointer];
    final next = _noteAt(event.localPosition);
    if (previous?.midiNumber == next?.midiNumber) return;
    if (previous != null) widget.onNoteReleased(previous);
    if (next == null) {
      _pointerNotes.remove(event.pointer);
      return;
    }
    _pointerNotes[event.pointer] = next;
    widget.onNotePressed(next);
  }

  void _handlePointerEnd(PointerEvent event) {
    final previous = _pointerNotes.remove(event.pointer);
    if (previous != null) widget.onNoteReleased(previous);
  }

  @override
  void didUpdateWidget(covariant _KeyboardStack oldWidget) {
    super.didUpdateWidget(oldWidget);
    final visibleMidi = widget.notes.map((note) => note.midiNumber).toSet();
    final removedPointers = _pointerNotes.entries
        .where((entry) => !visibleMidi.contains(entry.value.midiNumber))
        .toList(growable: false);
    if (removedPointers.isEmpty) return;
    for (final entry in removedPointers) {
      _pointerNotes.remove(entry.key);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final entry in removedPointers) {
        oldWidget.onNoteReleased(entry.value);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final whiteNotes = widget.notes.where((note) => !note.isBlack).toList();
    if (whiteNotes.isEmpty) return const SizedBox.shrink();
    final whiteKeyWidth = widget.width / whiteNotes.length;
    final blackKeyWidth = whiteKeyWidth * 0.62;
    var whiteIndex = 0;
    final whiteKeys = <Widget>[];
    final blackKeys = <Widget>[];

    for (final note in widget.notes) {
      final key = _PianoKey(
        key: ValueKey('key-${note.label}'),
        note: note,
        isActive: widget.activeNotes.contains(note.midiNumber),
        isQuarterTone: widget.quarterTonePitchClasses.contains(
          note.midiNumber % 12,
        ),
        quarterToneSelectionMode: widget.quarterToneSelectionMode,
        quarterToneCents: widget.quarterToneCents,
        showLabel: widget.showLabels,
        onPressed: widget.onNotePressed,
        onReleased: widget.onNoteReleased,
      );
      if (note.isBlack) {
        blackKeys.add(
          Positioned(
            left: ((whiteIndex * whiteKeyWidth) - (blackKeyWidth / 2))
                .clamp(0.0, widget.width - blackKeyWidth)
                .toDouble(),
            top: 0,
            width: blackKeyWidth,
            height: widget.height * 0.64,
            child: key,
          ),
        );
      } else {
        whiteKeys.add(
          Positioned(
            left: whiteIndex * whiteKeyWidth,
            top: 0,
            width: whiteKeyWidth,
            height: widget.height,
            child: key,
          ),
        );
        whiteIndex += 1;
      }
    }

    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: _handlePointerDown,
      onPointerMove: _handlePointerMove,
      onPointerUp: _handlePointerEnd,
      onPointerCancel: _handlePointerEnd,
      child: Stack(children: <Widget>[...whiteKeys, ...blackKeys]),
    );
  }
}

class _PianoKey extends StatelessWidget {
  const _PianoKey({
    required this.note,
    required this.isActive,
    required this.isQuarterTone,
    required this.quarterToneSelectionMode,
    required this.quarterToneCents,
    required this.showLabel,
    required this.onPressed,
    required this.onReleased,
    super.key,
  });

  final PianoNote note;
  final bool isActive;
  final bool isQuarterTone;
  final bool quarterToneSelectionMode;
  final int quarterToneCents;
  final bool showLabel;
  final ValueChanged<PianoNote> onPressed;
  final ValueChanged<PianoNote> onReleased;

  static const List<Color> _pitchColors = <Color>[
    Color(0xFFF44336),
    Color(0xFFFF7A2D),
    Color(0xFFFFA52E),
    Color(0xFFFFD236),
    Color(0xFFFFF04A),
    Color(0xFF4DB44A),
    Color(0xFF348B88),
    Color(0xFF3C92E8),
    Color(0xFF6516C6),
    Color(0xFF8521A9),
    Color(0xFFA7248D),
    Color(0xFFC42C75),
  ];

  @override
  Widget build(BuildContext context) {
    final isBlack = note.isBlack;
    final backgroundColor = isActive
        ? const Color(0xFFAEDDF2)
        : isQuarterTone
            ? isBlack
                ? const Color(0xFF49326E)
                : const Color(0xFFE8DEFF)
            : isBlack
                ? const Color(0xFF151515)
                : const Color(0xFFF7F7F7);
    final badgeColor = _pitchColors[note.midiNumber % 12];

    return Semantics(
      button: true,
      selected: isQuarterTone,
      label: 'Play ${note.label}',
      onTap: () {
        onPressed(note);
        Future<void>.delayed(
          const Duration(milliseconds: 120),
          () => onReleased(note),
        );
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 55),
        margin: EdgeInsets.symmetric(horizontal: isBlack ? 1 : 1.2),
        decoration: BoxDecoration(
          color: backgroundColor,
          borderRadius: const BorderRadius.only(
            bottomLeft: Radius.circular(5),
            bottomRight: Radius.circular(5),
          ),
          border: Border.all(
            color: isActive
                ? const Color(0xFF51A9D0)
                : isQuarterTone
                    ? const Color(0xFF9C72EA)
                    : quarterToneSelectionMode
                        ? const Color(0xFF65517F)
                        : isBlack
                            ? const Color(0xFF050505)
                            : const Color(0xFFB7BBC2),
            width: isActive || isQuarterTone ? 2.2 : 1,
          ),
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: Colors.black.withValues(alpha: isBlack ? 0.58 : 0.25),
              blurRadius: isBlack ? 7 : 3,
              offset: Offset(0, isActive ? 1 : 4),
            ),
          ],
        ),
        alignment: Alignment.bottomCenter,
        padding: EdgeInsets.only(bottom: isBlack ? 12 : 16),
        child: showLabel || isQuarterTone
            ? FittedBox(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    if (showLabel)
                      Container(
                        constraints: BoxConstraints.tightFor(
                          width: isBlack ? 31 : 39,
                          height: isBlack ? 31 : 39,
                        ),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: badgeColor,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.38),
                          ),
                        ),
                        child: Text(
                          note.label,
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: isBlack ? 10 : 12,
                            fontWeight: FontWeight.w800,
                            shadows: const <Shadow>[
                              Shadow(color: Colors.black45, blurRadius: 2),
                            ],
                          ),
                        ),
                      ),
                    if (isQuarterTone)
                      Padding(
                        padding: const EdgeInsets.only(top: 3),
                        child: Text(
                          quarterToneCents < 0 ? '¼↓' : '¼↑',
                          style: TextStyle(
                            color: isBlack
                                ? Colors.white
                                : const Color(0xFF4A226F),
                            fontSize: isBlack ? 10 : 12,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                  ],
                ),
              )
            : null,
      ),
    );
  }
}

class _KeyboardNavigatorPainter extends CustomPainter {
  const _KeyboardNavigatorPainter({
    required this.notes,
    required this.activeNotes,
    required this.rangeStartMidi,
    required this.rangeKeyCount,
  });

  final List<PianoNote> notes;
  final Set<int> activeNotes;
  final int rangeStartMidi;
  final int rangeKeyCount;

  @override
  void paint(Canvas canvas, Size size) {
    final background = Paint()..color = const Color(0xFF090D17);
    canvas.drawRect(Offset.zero & size, background);
    if (notes.isEmpty || size.width <= 0) return;

    final whites = notes.where((note) => !note.isBlack).toList();
    final whiteWidth = size.width / whites.length;
    final whitePaint = Paint()..color = const Color(0xFFE5E5E5);
    final activePaint = Paint()..color = const Color(0xFF91D3EE);
    final dividerPaint = Paint()
      ..color = const Color(0xFF7B7E84)
      ..strokeWidth = 0.6;
    final blackPaint = Paint()..color = const Color(0xFF161616);
    var whiteIndex = 0;

    for (final note in notes) {
      if (note.isBlack) continue;
      final rect = Rect.fromLTWH(
        whiteIndex * whiteWidth,
        3,
        whiteWidth,
        size.height - 6,
      );
      canvas.drawRect(
        rect,
        activeNotes.contains(note.midiNumber) ? activePaint : whitePaint,
      );
      canvas.drawLine(rect.topRight, rect.bottomRight, dividerPaint);
      whiteIndex += 1;
    }

    whiteIndex = 0;
    for (final note in notes) {
      if (note.isBlack) {
        final width = whiteWidth * 0.58;
        final rect = Rect.fromLTWH(
          (whiteIndex * whiteWidth) - (width / 2),
          3,
          width,
          size.height * 0.55,
        );
        canvas.drawRect(
          rect,
          activeNotes.contains(note.midiNumber) ? activePaint : blackPaint,
        );
      } else {
        whiteIndex += 1;
      }
    }

    final firstMidi = notes.first.midiNumber;
    final viewportFraction = (rangeKeyCount / notes.length).clamp(0.0, 1.0);
    final viewportRect = Rect.fromLTWH(
      ((rangeStartMidi - firstMidi) / notes.length) * size.width,
      1.5,
      math.max(8, size.width * viewportFraction),
      size.height - 3,
    );
    canvas.drawRect(viewportRect, Paint()..color = const Color(0x263FBBE8));
    canvas.drawRect(
      viewportRect,
      Paint()
        ..color = const Color(0xFF45B9E8)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(covariant _KeyboardNavigatorPainter oldDelegate) {
    return true;
  }
}
