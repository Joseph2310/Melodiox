import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/localization/app_localizations.dart';
import '../../core/utils/chord_transposer.dart';
import '../../core/widgets/bidi_text.dart';
import '../../core/widgets/empty_state.dart';
import '../../data/database/database_provider.dart';
import '../../domain/entities/chord_tutorial.dart';
import '../../domain/entities/musical_scale.dart';
import '../../domain/entities/song_chord_item.dart';
import '../providers/library_provider.dart';
import '../widgets/chord_selection_dialog.dart';
import '../widgets/shell_navigation_scope.dart';
import '../widgets/tutorial_media.dart';
import 'chord_tutorials_screen.dart';

class ChordConverterScreen extends StatefulWidget {
  const ChordConverterScreen({super.key});

  @override
  State<ChordConverterScreen> createState() => _ChordConverterScreenState();
}

class _ChordConverterScreenState extends State<ChordConverterScreen> {
  int? _sourceScaleId;
  int? _targetScaleId;
  List<SongChordSelection> _selectedChords = [];
  List<_SavedChordConversionItem> _savedItems = [];
  var _savedItemsLoaded = false;

  @override
  void initState() {
    super.initState();
    _loadSavedItems();
  }

  @override
  Widget build(BuildContext context) {
    return Consumer<LibraryProvider>(
      builder: (context, library, _) {
        final scales = library.scales;
        final sourceScale = _scaleById(scales, _sourceScaleId) ??
            (scales.isEmpty ? null : scales.first);
        final targetScales = _targetScalesFor(scales, sourceScale);
        final targetScale =
            _resolveTargetScale(targetScales, _targetScaleId, sourceScale);
        final results = sourceScale == null || targetScale == null
            ? const <ChordTranspositionResult>[]
            : ChordTransposer.transposeSelections(
                selections: _selectedChords,
                sourceScale: sourceScale,
                targetScale: targetScale,
                availableChords: library.chordTutorials,
              );

        return Scaffold(
          appBar: AppBar(
            leading: ShellBackButton.leading(context),
            title: Text(context.t('Chord Converter')),
          ),
          body: _buildBody(
            context,
            library,
            scales,
            targetScales,
            sourceScale,
            targetScale,
            results,
          ),
        );
      },
    );
  }

  Widget _buildBody(
    BuildContext context,
    LibraryProvider library,
    List<MusicalScale> scales,
    List<MusicalScale> targetScales,
    MusicalScale? sourceScale,
    MusicalScale? targetScale,
    List<ChordTranspositionResult> results,
  ) {
    if (scales.length < 2) {
      return EmptyState(
        icon: Icons.piano_outlined,
        title: context.t('Add at least two scales'),
      );
    }
    if (library.chordTutorials.isEmpty) {
      return EmptyState(
        icon: Icons.school_outlined,
        title: context.t('No chord tutorials'),
      );
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        _ScaleDropdown(
          label: 'Source scale',
          value: sourceScale,
          values: scales,
          onChanged: (scale) => _setSourceScale(scales, scale),
        ),
        const SizedBox(height: 12),
        _ScaleDropdown(
          label: 'Target scale',
          value: targetScale,
          values: targetScales,
          onChanged: (scale) => setState(() => _targetScaleId = scale?.id),
        ),
        const SizedBox(height: 16),
        _DistanceCard(
          sourceScale: sourceScale,
          targetScale: targetScale,
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: () => _selectChords(context, library, sourceScale),
                icon: const Icon(Icons.piano_outlined),
                label: Text(context.t('Select chords')),
              ),
            ),
            const SizedBox(width: 12),
            Text(
              context.t(
                '{count} chords selected',
                {'count': _selectedChords.length},
              ),
            ),
          ],
        ),
        const SizedBox(height: 20),
        _SectionTitle(
          icon: Icons.compare_arrows,
          label: context.t('Converted chords'),
        ),
        const SizedBox(height: 8),
        if (_selectedChords.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Text(context.t('Choose at least one chord')),
            ),
          )
        else
          for (final result in results)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _ConversionResultCard(
                result: result,
                onRemove: () => _removeChord(result.source),
              ),
            ),
        if (results.isNotEmpty && results.any((item) => item.isConverted)) ...[
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.icon(
              onPressed: sourceScale == null || targetScale == null
                  ? null
                  : () => _saveCurrentConversion(
                        context,
                        sourceScale: sourceScale,
                        targetScale: targetScale,
                        results: results,
                      ),
              icon: const Icon(Icons.bookmark_add_outlined),
              label: Text(context.t('Save conversion')),
            ),
          ),
        ],
        const SizedBox(height: 20),
        _SectionTitle(
          icon: Icons.history,
          label: context.t('Saved conversions'),
        ),
        const SizedBox(height: 8),
        if (!_savedItemsLoaded)
          const Center(child: CircularProgressIndicator())
        else if (_savedItems.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Text(context.t('No saved conversions')),
            ),
          )
        else
          for (final item in _savedItems)
            _SavedConversionTile(
              item: item,
              availableChords: library.chordTutorials,
              onEdit: () => _editSavedItem(context, item),
              onDelete: () => _deleteSavedItem(context, item),
            ),
      ],
    );
  }

  Future<void> _selectChords(
    BuildContext context,
    LibraryProvider library,
    MusicalScale? sourceScale,
  ) async {
    final result = await showChordSelectionDialog(
      context: context,
      availableChords: library.chordTutorials,
      selectedChords: _selectedChords,
      allowedTypes: ChordTransposer.supportedChordTypes,
      initialTypeFilter: _initialChordTypeFilter(sourceScale),
    );
    if (result != null) {
      setState(() => _selectedChords = result);
    }
  }

  MusicalScale? _scaleById(List<MusicalScale> scales, int? id) {
    if (id == null) {
      return null;
    }
    for (final scale in scales) {
      if (scale.id == id) {
        return scale;
      }
    }
    return null;
  }

  void _setSourceScale(List<MusicalScale> scales, MusicalScale? scale) {
    final targetScales = _targetScalesFor(scales, scale);
    final targetScale =
        _resolveTargetScale(targetScales, _targetScaleId, scale);
    setState(() {
      _sourceScaleId = scale?.id;
      _targetScaleId = targetScale?.id;
    });
  }

  List<MusicalScale> _targetScalesFor(
    List<MusicalScale> scales,
    MusicalScale? sourceScale,
  ) {
    if (sourceScale == null) {
      return scales;
    }
    final matches = scales
        .where((scale) => _sameType(scale.type, sourceScale.type))
        .toList(growable: false);
    return matches.isEmpty ? scales : matches;
  }

  MusicalScale? _resolveTargetScale(
    List<MusicalScale> scales,
    int? targetScaleId,
    MusicalScale? sourceScale,
  ) {
    final selectedScale = _scaleById(scales, targetScaleId);
    if (selectedScale != null) {
      return selectedScale;
    }
    for (final scale in scales) {
      if (scale.id != sourceScale?.id) {
        return scale;
      }
    }
    return scales.isEmpty ? null : scales.first;
  }

  String? _initialChordTypeFilter(MusicalScale? sourceScale) {
    final type = sourceScale?.type;
    return type != null && ChordTransposer.isSupportedChordType(type)
        ? type
        : null;
  }

  bool _sameType(String left, String right) {
    return left.trim().toLowerCase() == right.trim().toLowerCase();
  }

  void _removeChord(SongChordSelection selection) {
    setState(() => _selectedChords.remove(selection));
  }

  Future<void> _loadSavedItems() async {
    final db = await context.read<DatabaseProvider>().database;
    final rows = await db.query(
      'chord_conversion_items',
      orderBy: 'updatedAt DESC, title COLLATE NOCASE',
    );
    final items = <_SavedChordConversionItem>[];
    for (final row in rows) {
      try {
        items.add(_SavedChordConversionItem.fromMap(row));
      } catch (_) {}
    }
    if (!mounted) {
      return;
    }
    setState(() {
      _savedItems = items;
      _savedItemsLoaded = true;
    });
  }

  Future<void> _saveCurrentConversion(
    BuildContext context, {
    required MusicalScale sourceScale,
    required MusicalScale targetScale,
    required List<ChordTranspositionResult> results,
  }) async {
    final pairs = [
      for (final result in results) _SavedChordPair.fromResult(result),
    ];
    if (pairs.isEmpty) {
      return;
    }
    final defaultTitle =
        '${sourceScale.displayName} -> ${targetScale.displayName}';
    final draft = await _editConversionMetadata(
      context,
      title: defaultTitle,
      notes: '',
    );
    if (draft == null || !mounted) {
      return;
    }
    final now = DateTime.now();
    final distance = _distanceInfo(sourceScale, targetScale);
    final item = _SavedChordConversionItem(
      id: now.microsecondsSinceEpoch.toString(),
      title: draft.title.isEmpty ? defaultTitle : draft.title,
      notes: draft.notes,
      sourceScale: sourceScale.displayName,
      targetScale: targetScale.displayName,
      distanceLabel: distance.distanceLabel,
      semitoneLabel: distance.semitoneLabel,
      pairs: pairs,
      createdAt: now,
      updatedAt: now,
    );
    setState(() {
      _savedItems = [item, ..._savedItems];
    });
    await _insertSavedItem(item);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.t('Conversion saved'))),
      );
    }
  }

  Future<void> _editSavedItem(
    BuildContext context,
    _SavedChordConversionItem item,
  ) async {
    final draft = await _editConversionMetadata(
      context,
      title: item.title,
      notes: item.notes,
    );
    if (draft == null || !mounted) {
      return;
    }
    final updated = item.copyWith(
      title: draft.title.isEmpty ? item.title : draft.title,
      notes: draft.notes,
      updatedAt: DateTime.now(),
    );
    setState(() {
      _savedItems = [
        for (final saved in _savedItems)
          if (saved.id == item.id) updated else saved,
      ];
    });
    await _updateSavedItem(updated);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.t('Conversion updated'))),
      );
    }
  }

  Future<void> _deleteSavedItem(
    BuildContext context,
    _SavedChordConversionItem item,
  ) async {
    setState(() {
      _savedItems = [
        for (final saved in _savedItems)
          if (saved.id != item.id) saved,
      ];
    });
    await _deleteSavedConversion(item.id);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.t('Conversion deleted'))),
      );
    }
  }

  Future<_ConversionMetadata?> _editConversionMetadata(
    BuildContext context, {
    required String title,
    required String notes,
  }) async {
    final titleController = TextEditingController(text: title);
    final notesController = TextEditingController(text: notes);
    try {
      return showDialog<_ConversionMetadata>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(context.t('Edit conversion')),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: titleController,
                  autofocus: true,
                  decoration: InputDecoration(labelText: context.t('Title')),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: notesController,
                  minLines: 3,
                  maxLines: 8,
                  decoration: InputDecoration(labelText: context.t('Notes')),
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
              onPressed: () {
                Navigator.of(context).pop(
                  _ConversionMetadata(
                    title: titleController.text.trim(),
                    notes: notesController.text.trim(),
                  ),
                );
              },
              child: Text(context.t('Save')),
            ),
          ],
        ),
      );
    } finally {
      titleController.dispose();
      notesController.dispose();
    }
  }

  Future<void> _insertSavedItem(_SavedChordConversionItem item) async {
    final db = await context.read<DatabaseProvider>().database;
    await db.insert('chord_conversion_items', item.toMap());
  }

  Future<void> _updateSavedItem(_SavedChordConversionItem item) async {
    final db = await context.read<DatabaseProvider>().database;
    await db.update(
      'chord_conversion_items',
      item.toMap(),
      where: 'id = ?',
      whereArgs: [item.id],
    );
  }

  Future<void> _deleteSavedConversion(String id) async {
    final db = await context.read<DatabaseProvider>().database;
    await db.delete(
      'chord_conversion_items',
      where: 'id = ?',
      whereArgs: [id],
    );
  }
}

class _DistanceCard extends StatelessWidget {
  const _DistanceCard({
    required this.sourceScale,
    required this.targetScale,
  });

  final MusicalScale? sourceScale;
  final MusicalScale? targetScale;

  @override
  Widget build(BuildContext context) {
    final source = sourceScale;
    final target = targetScale;
    final colors = Theme.of(context).colorScheme;
    if (source == null || target == null) {
      return Card(
        child: ListTile(
          leading: const Icon(Icons.straighten_outlined),
          title: Text(context.t('Distance unavailable')),
        ),
      );
    }
    final distance = _distanceInfo(source, target);
    return Card(
      child: ListTile(
        leading: Icon(Icons.straighten_outlined, color: colors.primary),
        title: Text(
          context.t('Distance: {distance}', {
            'distance': distance.distanceLabel,
          }),
        ),
        subtitle: Text(
          context.t('Piano transpose: {semitones} semitones', {
            'semitones': distance.semitoneLabel,
          }),
        ),
      ),
    );
  }
}

class _ScaleDropdown extends StatelessWidget {
  const _ScaleDropdown({
    required this.label,
    required this.value,
    required this.values,
    required this.onChanged,
  });

  final String label;
  final MusicalScale? value;
  final List<MusicalScale> values;
  final ValueChanged<MusicalScale?> onChanged;

  @override
  Widget build(BuildContext context) {
    return DropdownButtonFormField<MusicalScale>(
      initialValue: value,
      decoration: InputDecoration(
        labelText: context.t(label),
        prefixIcon: const Icon(Icons.piano_outlined),
      ),
      items: [
        for (final scale in values)
          DropdownMenuItem(
            value: scale,
            child: Text(scale.displayName),
          ),
      ],
      onChanged: onChanged,
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, color: Theme.of(context).colorScheme.primary),
        const SizedBox(width: 8),
        Text(label, style: Theme.of(context).textTheme.titleMedium),
      ],
    );
  }
}

class _ConversionResultCard extends StatelessWidget {
  const _ConversionResultCard({
    required this.result,
    required this.onRemove,
  });

  final ChordTranspositionResult result;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final converted = result.converted;
    final colors = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          children: [
            Row(
              children: [
                Expanded(
                  child: _ChordSide(
                    label: context.t('From'),
                    title: result.source.displayName,
                    keys: result.source.keys,
                    imagePath: result.source.imagePath,
                    onTap: () => _openChord(context, result.source),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Icon(Icons.arrow_forward, color: colors.primary),
                ),
                Expanded(
                  child: _ChordSide(
                    label: context.t('To'),
                    title: converted?.displayName ?? context.t('Not found'),
                    keys: converted?.keys ?? _subtitle(context),
                    imagePath: converted?.imagePath,
                    error: converted == null,
                    onTap: converted == null
                        ? null
                        : () => _openChord(context, converted),
                  ),
                ),
                IconButton(
                  tooltip: context.t('Remove'),
                  onPressed: onRemove,
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            if (result.usedRootFallback) ...[
              const SizedBox(height: 8),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: Text(
                  context.t('Inversion unavailable, using root'),
                  style: TextStyle(color: colors.onSurfaceVariant),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  String _subtitle(BuildContext context) {
    final converted = result.converted;
    if (converted == null) {
      final targetRoot = result.targetRoot;
      if (targetRoot == null) {
        return context.t('Could not calculate this chord');
      }
      return context.t(
        'No matching {root} {type} chord in the library',
        {'root': targetRoot, 'type': result.source.chord.type},
      );
    }
    if (result.usedRootFallback) {
      return converted.keys;
    }
    return converted.keys;
  }

  void _openChord(BuildContext context, SongChordSelection selection) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ChordTutorialDetailsScreen(
          tutorialId: selection.chord.id,
          fallbackTutorial: selection.chord,
        ),
      ),
    );
  }
}

class _ChordSide extends StatelessWidget {
  const _ChordSide({
    required this.label,
    required this.title,
    required this.keys,
    this.imagePath,
    this.error = false,
    this.onTap,
  });

  final String label;
  final String title;
  final String keys;
  final String? imagePath;
  final bool error;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            TutorialThumbnail(
              path: imagePath,
              fallbackIcon: Icons.piano_outlined,
              size: 40,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                  ),
                  Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          color: error ? colors.error : null,
                        ),
                  ),
                  Text(
                    keys,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: error ? colors.error : colors.onSurfaceVariant,
                        ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SavedConversionTile extends StatelessWidget {
  const _SavedConversionTile({
    required this.item,
    required this.availableChords,
    required this.onEdit,
    required this.onDelete,
  });

  final _SavedChordConversionItem item;
  final List<ChordTutorial> availableChords;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final subtitle = [
      '${item.sourceScale} -> ${item.targetScale}',
      item.distanceLabel,
      context.t(
        'Piano transpose: {semitones} semitones',
        {'semitones': item.semitoneLabel},
      ),
    ].join(' - ');
    return Card(
      child: ExpansionTile(
        leading: const Icon(Icons.bookmark_added_outlined),
        title: BidiText(item.title),
        subtitle: Text(
          subtitle,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        children: [
          Row(
            children: [
              OutlinedButton.icon(
                onPressed: onEdit,
                icon: const Icon(Icons.edit),
                label: Text(context.t('Edit')),
              ),
              const SizedBox(width: 8),
              TextButton.icon(
                onPressed: onDelete,
                icon: const Icon(Icons.delete_outline),
                label: Text(context.t('Delete')),
              ),
            ],
          ),
          if (item.notes.trim().isNotEmpty) ...[
            const SizedBox(height: 8),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: BidiText(item.notes),
            ),
          ],
          const SizedBox(height: 8),
          for (final pair in item.pairs)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _SavedConversionPairRow(
                pair: pair,
                availableChords: availableChords,
              ),
            ),
        ],
      ),
    );
  }
}

class _SavedConversionPairRow extends StatelessWidget {
  const _SavedConversionPairRow({
    required this.pair,
    required this.availableChords,
  });

  final _SavedChordPair pair;
  final List<ChordTutorial> availableChords;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Row(
      children: [
        Expanded(
          child: _SavedChordSide(
            label: context.t('From'),
            title: pair.sourceName,
            keys: pair.sourceKeys,
            imagePath: pair.sourceImagePath,
            chord: _chordById(pair.sourceChordId),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Icon(Icons.arrow_forward, color: colors.primary),
        ),
        Expanded(
          child: _SavedChordSide(
            label: context.t('To'),
            title: pair.targetName,
            keys: pair.targetKeys,
            imagePath: pair.targetImagePath,
            chord: _chordById(pair.targetChordId),
            error: pair.targetChordId == null,
          ),
        ),
      ],
    );
  }

  ChordTutorial? _chordById(int? id) {
    if (id == null) {
      return null;
    }
    for (final chord in availableChords) {
      if (chord.id == id) {
        return chord;
      }
    }
    return null;
  }
}

class _SavedChordSide extends StatelessWidget {
  const _SavedChordSide({
    required this.label,
    required this.title,
    required this.keys,
    this.imagePath,
    this.chord,
    this.error = false,
  });

  final String label;
  final String title;
  final String keys;
  final String? imagePath;
  final ChordTutorial? chord;
  final bool error;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: chord == null ? null : () => _openChord(context, chord!),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            TutorialThumbnail(
              path: imagePath,
              fallbackIcon: Icons.piano_outlined,
              size: 40,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                  ),
                  Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          color: error ? colors.error : null,
                        ),
                  ),
                  Text(
                    keys,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: error ? colors.error : colors.onSurfaceVariant,
                        ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _openChord(BuildContext context, ChordTutorial chord) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ChordTutorialDetailsScreen(
          tutorialId: chord.id,
          fallbackTutorial: chord,
        ),
      ),
    );
  }
}

class _ConversionMetadata {
  const _ConversionMetadata({
    required this.title,
    required this.notes,
  });

  final String title;
  final String notes;
}

class _DistanceInfo {
  const _DistanceInfo({
    required this.distanceLabel,
    required this.semitoneLabel,
  });

  final String distanceLabel;
  final String semitoneLabel;
}

class _SavedChordConversionItem {
  const _SavedChordConversionItem({
    required this.id,
    required this.title,
    required this.notes,
    required this.sourceScale,
    required this.targetScale,
    required this.distanceLabel,
    required this.semitoneLabel,
    required this.pairs,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String title;
  final String notes;
  final String sourceScale;
  final String targetScale;
  final String distanceLabel;
  final String semitoneLabel;
  final List<_SavedChordPair> pairs;
  final DateTime createdAt;
  final DateTime updatedAt;

  _SavedChordConversionItem copyWith({
    String? title,
    String? notes,
    DateTime? updatedAt,
  }) {
    return _SavedChordConversionItem(
      id: id,
      title: title ?? this.title,
      notes: notes ?? this.notes,
      sourceScale: sourceScale,
      targetScale: targetScale,
      distanceLabel: distanceLabel,
      semitoneLabel: semitoneLabel,
      pairs: pairs,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, Object?> toJson() {
    return {
      'id': id,
      'title': title,
      'notes': notes,
      'sourceScale': sourceScale,
      'targetScale': targetScale,
      'distanceLabel': distanceLabel,
      'semitoneLabel': semitoneLabel,
      'pairs': pairs.map((pair) => pair.toJson()).toList(),
      'createdAt': createdAt.toIso8601String(),
      'updatedAt': updatedAt.toIso8601String(),
    };
  }

  Map<String, Object?> toMap() {
    return {
      'id': id,
      'title': title,
      'notes': notes,
      'sourceScale': sourceScale,
      'targetScale': targetScale,
      'distanceLabel': distanceLabel,
      'semitoneLabel': semitoneLabel,
      'pairs': jsonEncode(pairs.map((pair) => pair.toJson()).toList()),
      'createdAt': createdAt.toIso8601String(),
      'updatedAt': updatedAt.toIso8601String(),
    };
  }

  factory _SavedChordConversionItem.fromMap(Map<String, Object?> map) {
    final rawPairs = map['pairs'];
    Object? decodedPairs;
    if (rawPairs is String && rawPairs.trim().isNotEmpty) {
      try {
        decodedPairs = jsonDecode(rawPairs);
      } catch (_) {
        decodedPairs = null;
      }
    }
    return _SavedChordConversionItem.fromJson({
      ...map,
      'pairs': decodedPairs,
    });
  }

  factory _SavedChordConversionItem.fromJson(Map<String, Object?> json) {
    final pairs = json['pairs'];
    return _SavedChordConversionItem(
      id: _stringValue(json['id']),
      title: _stringValue(json['title']),
      notes: _stringValue(json['notes']),
      sourceScale: _stringValue(json['sourceScale']),
      targetScale: _stringValue(json['targetScale']),
      distanceLabel: _stringValue(json['distanceLabel']),
      semitoneLabel: _stringValue(json['semitoneLabel']),
      pairs: [
        if (pairs is List)
          for (final pair in pairs)
            if (pair is Map)
              _SavedChordPair.fromJson(Map<String, Object?>.from(pair)),
      ],
      createdAt: _dateValue(json['createdAt']),
      updatedAt: _dateValue(json['updatedAt']),
    );
  }
}

class _SavedChordPair {
  const _SavedChordPair({
    required this.sourceChordId,
    required this.sourceName,
    required this.sourceKeys,
    required this.sourceImagePath,
    required this.targetChordId,
    required this.targetName,
    required this.targetKeys,
    required this.targetImagePath,
  });

  final int? sourceChordId;
  final String sourceName;
  final String sourceKeys;
  final String? sourceImagePath;
  final int? targetChordId;
  final String targetName;
  final String targetKeys;
  final String? targetImagePath;

  factory _SavedChordPair.fromResult(ChordTranspositionResult result) {
    final converted = result.converted;
    return _SavedChordPair(
      sourceChordId: result.source.chord.id,
      sourceName: result.source.displayName,
      sourceKeys: result.source.keys,
      sourceImagePath: result.source.imagePath,
      targetChordId: converted?.chord.id,
      targetName: converted?.displayName ?? 'Not found',
      targetKeys: converted?.keys ?? result.targetRoot ?? '',
      targetImagePath: converted?.imagePath,
    );
  }

  Map<String, Object?> toJson() {
    return {
      'sourceChordId': sourceChordId,
      'sourceName': sourceName,
      'sourceKeys': sourceKeys,
      'sourceImagePath': sourceImagePath,
      'targetChordId': targetChordId,
      'targetName': targetName,
      'targetKeys': targetKeys,
      'targetImagePath': targetImagePath,
    };
  }

  factory _SavedChordPair.fromJson(Map<String, Object?> json) {
    return _SavedChordPair(
      sourceChordId: _intValue(json['sourceChordId']),
      sourceName: _stringValue(json['sourceName']),
      sourceKeys: _stringValue(json['sourceKeys']),
      sourceImagePath: _nullableStringValue(json['sourceImagePath']),
      targetChordId: _intValue(json['targetChordId']),
      targetName: _stringValue(json['targetName']),
      targetKeys: _stringValue(json['targetKeys']),
      targetImagePath: _nullableStringValue(json['targetImagePath']),
    );
  }
}

_DistanceInfo _distanceInfo(
    MusicalScale sourceScale, MusicalScale targetScale) {
  final interval =
      ChordTransposer.signedIntervalBetween(sourceScale, targetScale);
  if (interval == null) {
    return const _DistanceInfo(
      distanceLabel: '?',
      semitoneLabel: '?',
    );
  }
  return _DistanceInfo(
    distanceLabel: ChordTransposer.formatToneDistance(interval),
    semitoneLabel: _signedIntLabel(interval),
  );
}

String _signedIntLabel(int value) {
  if (value > 0) {
    return '+$value';
  }
  return value.toString();
}

String _stringValue(Object? value) {
  return value is String ? value : '';
}

String? _nullableStringValue(Object? value) {
  if (value is! String || value.trim().isEmpty) {
    return null;
  }
  return value;
}

int? _intValue(Object? value) {
  if (value is int) {
    return value;
  }
  if (value is num) {
    return value.toInt();
  }
  if (value is String) {
    return int.tryParse(value);
  }
  return null;
}

DateTime _dateValue(Object? value) {
  if (value is String) {
    return DateTime.tryParse(value) ?? DateTime.fromMillisecondsSinceEpoch(0);
  }
  return DateTime.fromMillisecondsSinceEpoch(0);
}
