import 'package:flutter/material.dart';

import '../../core/localization/app_localizations.dart';
import '../../domain/entities/chord_tutorial.dart';
import '../../domain/entities/song_chord_item.dart';
import 'tutorial_media.dart';

Future<List<SongChordSelection>?> showChordSelectionDialog({
  required BuildContext context,
  required List<ChordTutorial> availableChords,
  required List<SongChordSelection> selectedChords,
  List<String>? allowedTypes,
  String? initialTypeFilter,
}) {
  return showDialog<List<SongChordSelection>>(
    context: context,
    builder: (context) => ChordSelectionDialog(
      availableChords: availableChords,
      selectedChords: selectedChords,
      allowedTypes: allowedTypes,
      initialTypeFilter: initialTypeFilter,
    ),
  );
}

class ChordSelectionDialog extends StatefulWidget {
  const ChordSelectionDialog({
    required this.availableChords,
    required this.selectedChords,
    this.allowedTypes,
    this.initialTypeFilter,
    super.key,
  });

  final List<ChordTutorial> availableChords;
  final List<SongChordSelection> selectedChords;
  final List<String>? allowedTypes;
  final String? initialTypeFilter;

  @override
  State<ChordSelectionDialog> createState() => _ChordSelectionDialogState();
}

class _ChordSelectionDialogState extends State<ChordSelectionDialog> {
  late final List<SongChordSelection> _selected;
  var _query = '';
  String? _typeFilter;

  @override
  void initState() {
    super.initState();
    _selected = [
      for (final selection in widget.selectedChords)
        if (_isAllowedType(selection.chord.type)) selection,
    ];
    final initialType = widget.initialTypeFilter;
    _typeFilter =
        initialType != null && _isAllowedType(initialType) ? initialType : null;
  }

  @override
  Widget build(BuildContext context) {
    final availableChords = widget.availableChords
        .where((chord) => _isAllowedType(chord.type))
        .toList(growable: false);
    final types = availableChords
        .map((chord) => chord.type)
        .where((type) => type.trim().isNotEmpty)
        .toSet()
        .toList()
      ..sort();
    final query = _query.trim().toLowerCase();
    final activeType = _typeFilter != null && _hasType(types, _typeFilter!)
        ? _typeFilter
        : null;
    final visible = availableChords.where((chord) {
      final matchesType =
          activeType == null || _sameType(chord.type, activeType);
      final text = '${chord.displayName} ${chord.keys}'.toLowerCase();
      return matchesType && (query.isEmpty || text.contains(query));
    }).toList();

    return AlertDialog(
      title: Text(context.t('Select chords')),
      content: SizedBox(
        width: double.maxFinite,
        height: 520,
        child: Column(
          children: [
            TextField(
              decoration: InputDecoration(
                labelText: context.t('Search chords'),
                prefixIcon: const Icon(Icons.search),
              ),
              onChanged: (value) => setState(() => _query = value),
            ),
            const SizedBox(height: 8),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  Padding(
                    padding: const EdgeInsetsDirectional.only(end: 8),
                    child: ChoiceChip(
                      label: Text(context.t('All')),
                      selected: activeType == null,
                      onSelected: (_) => setState(() => _typeFilter = null),
                    ),
                  ),
                  for (final type in types)
                    Padding(
                      padding: const EdgeInsetsDirectional.only(end: 8),
                      child: ChoiceChip(
                        label: Text(context.t(type)),
                        selected: _sameType(activeType, type),
                        onSelected: (_) => setState(() => _typeFilter = type),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: visible.isEmpty
                  ? Center(child: Text(context.t('No matching items')))
                  : ListView.builder(
                      itemCount: visible.length,
                      itemBuilder: (context, index) {
                        final chord = visible[index];
                        final selectedIndex = _selectedIndex(chord);
                        final selected = selectedIndex >= 0
                            ? _selected[selectedIndex]
                            : null;
                        return Card(
                          margin: const EdgeInsets.symmetric(vertical: 4),
                          child: Column(
                            children: [
                              CheckboxListTile(
                                value: selectedIndex >= 0,
                                secondary: TutorialThumbnail(
                                  path: selected?.imagePath ?? chord.imagePath,
                                  fallbackIcon: Icons.piano_outlined,
                                ),
                                title: Text(chord.displayName),
                                subtitle: Text(
                                  chord.keys,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                onChanged: (checked) {
                                  setState(() {
                                    if (checked ?? false) {
                                      if (selectedIndex < 0) {
                                        _selected.add(
                                          SongChordSelection(chord: chord),
                                        );
                                      }
                                    } else if (selectedIndex >= 0) {
                                      _selected.removeAt(selectedIndex);
                                    }
                                  });
                                },
                              ),
                              if (selectedIndex >= 0)
                                Padding(
                                  padding:
                                      const EdgeInsets.fromLTRB(16, 0, 16, 12),
                                  child: DropdownButtonFormField<int?>(
                                    initialValue: _validInversionIndex(
                                      chord,
                                      selected?.inversionIndex,
                                    ),
                                    decoration: InputDecoration(
                                      labelText: context.t('Version'),
                                    ),
                                    items: [
                                      DropdownMenuItem<int?>(
                                        child: Text(context.t('Root')),
                                      ),
                                      for (var i = 0;
                                          i < chord.inversions.length;
                                          i++)
                                        DropdownMenuItem<int?>(
                                          value: i,
                                          child: Text(
                                            chord.inversions[i].name
                                                    .trim()
                                                    .isEmpty
                                                ? context.t(
                                                    'Inversion {index}',
                                                    {'index': i + 1},
                                                  )
                                                : chord.inversions[i].name,
                                          ),
                                        ),
                                    ],
                                    onChanged: (value) {
                                      setState(() {
                                        _selected[selectedIndex] =
                                            _selected[selectedIndex].copyWith(
                                          inversionIndex: value,
                                          clearInversion: value == null,
                                        );
                                      });
                                    },
                                  ),
                                ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.t('Cancel')),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_selected),
          child: Text(context.t('Apply')),
        ),
      ],
    );
  }

  int _selectedIndex(ChordTutorial chord) {
    return _selected.indexWhere((selection) => selection.chord == chord);
  }

  int? _validInversionIndex(ChordTutorial chord, int? value) {
    if (value == null || value < 0 || value >= chord.inversions.length) {
      return null;
    }
    return value;
  }

  bool _isAllowedType(String type) {
    final allowedTypes = widget.allowedTypes;
    if (allowedTypes == null || allowedTypes.isEmpty) {
      return true;
    }
    return allowedTypes.any((allowedType) => _sameType(allowedType, type));
  }

  bool _hasType(List<String> types, String value) {
    return types.any((type) => _sameType(type, value));
  }

  bool _sameType(String? left, String? right) {
    return left?.trim().toLowerCase() == right?.trim().toLowerCase();
  }
}
