import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/localization/app_localizations.dart';
import '../../core/utils/chord_transposer.dart';
import '../../core/widgets/empty_state.dart';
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
