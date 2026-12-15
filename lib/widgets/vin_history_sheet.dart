import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:vinkit_app/models/vin_history_entry.dart';
import 'package:vinkit_app/services/vin_history_service.dart';
import 'package:vinkit_app/theme/app_theme.dart';

/// Modal bottom sheet displaying previously searched VINs so the user can
/// filter, inspect, remove individual entries, or tap any entry to immediately
/// pull its full vehicle specifications back up.
class VinHistorySheet extends StatefulWidget {
  /// Creates a [VinHistorySheet] backed by [historyService].
  const VinHistorySheet({
    super.key,
    required this.historyService,
  });

  /// Service supplying and mutating the persisted VIN search history list.
  final VinHistoryService historyService;

  @override
  State<VinHistorySheet> createState() => _VinHistorySheetState();
}

class _VinHistorySheetState extends State<VinHistorySheet> {
  static const List<String> _monthAbbreviations = <String>[
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];

  final TextEditingController _filterController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _filterController.addListener(_onFilterChanged);
    if (!widget.historyService.isLoaded) {
      unawaited(widget.historyService.load());
    }
  }

  void _onFilterChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  String _formatRelativeTimestamp(DateTime timestamp) {
    final local = timestamp.toLocal();
    final now = DateTime.now();
    final diff = now.difference(local);

    if (diff.isNegative || diff.inMinutes < 1) {
      return 'Just now';
    }
    if (diff.inMinutes < 60) {
      return '${diff.inMinutes}m ago';
    }
    if (diff.inHours < 24) {
      return '${diff.inHours}h ago';
    }
    if (diff.inDays < 7) {
      return '${diff.inDays}d ago';
    }
    final month = _monthAbbreviations[local.month - 1];
    if (local.year == now.year) {
      return '$month ${local.day}';
    }
    return '$month ${local.day}, ${local.year}';
  }

  @override
  void dispose() {
    _filterController
      ..removeListener(_onFilterChanged)
      ..dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final viewInsets = MediaQuery.viewInsetsOf(context);
    final maxSheetHeight = MediaQuery.sizeOf(context).height * 0.82;

    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxSheetHeight),
        child: Padding(
          padding: EdgeInsets.only(bottom: viewInsets.bottom),
          child: ListenableBuilder(
            listenable: widget.historyService,
            builder: (context, _) {
              final allEntries = widget.historyService.entries;
              final query = _filterController.text;
              final filteredEntries = query.trim().isEmpty
                  ? allEntries
                  : allEntries
                      .where((entry) => entry.matchesQuery(query))
                      .toList(growable: false);
              final subtitle = allEntries.isEmpty
                  ? 'No saved VIN searches yet'
                  : allEntries.length == 1
                      ? '1 saved vehicle • Tap to reopen specs'
                      : '${allEntries.length} saved vehicles • Tap to reopen specs';

              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        Row(
                          children: <Widget>[
                            Container(
                              width: 38,
                              height: 38,
                              decoration: BoxDecoration(
                                gradient: AppTheme.brandGradient,
                                borderRadius: BorderRadius.circular(11),
                              ),
                              alignment: Alignment.center,
                              child: const Icon(
                                Icons.history_rounded,
                                color: Colors.white,
                                size: 20,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Text(
                                    'Recent VIN Searches',
                                    style: theme.textTheme.titleLarge?.copyWith(
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                  Text(
                                    subtitle,
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              onPressed: () => Navigator.of(context).pop(),
                              tooltip: 'Close History',
                              icon: const Icon(Icons.close_rounded),
                            ),
                          ],
                        ),
                        if (allEntries.length > 1 ||
                            query.trim().isNotEmpty) ...<Widget>[
                          const SizedBox(height: 12),
                          TextField(
                            key: const Key('history_filter_field'),
                            controller: _filterController,
                            textInputAction: TextInputAction.search,
                            decoration: InputDecoration(
                              hintText: 'Filter by VIN, make, model, or oil...',
                              prefixIcon: const Icon(
                                Icons.search_rounded,
                                size: 20,
                              ),
                              isDense: true,
                              suffixIcon: query.isNotEmpty
                                  ? IconButton(
                                      tooltip: 'Clear filter',
                                      onPressed: _filterController.clear,
                                      icon: const Icon(Icons.close_rounded),
                                    )
                                  : null,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (allEntries.isEmpty)
                    _EmptyHistoryView(
                      icon: Icons.history_toggle_off_rounded,
                      title: 'No Recent VINs',
                      message:
                          'Scanned and manually searched VINs will appear here so you can pull their vehicle specs back up anytime.',
                    )
                  else if (filteredEntries.isEmpty)
                    _EmptyHistoryView(
                      icon: Icons.search_off_rounded,
                      title: 'No Matching VINs',
                      message:
                          'No saved searches match "${query.trim()}". Try clearing the filter.',
                    )
                  else
                    Flexible(
                      child: ListView.separated(
                        key: const Key('vin_history_list'),
                        shrinkWrap: true,
                        padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
                        itemCount: filteredEntries.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 10),
                        itemBuilder: (context, index) {
                          final entry = filteredEntries[index];
                          return _VinHistoryTile(
                            entry: entry,
                            timestampLabel: _formatRelativeTimestamp(
                              entry.searchedAt,
                            ),
                            onTap: () => Navigator.of(context).pop(entry),
                            onRemove: () => unawaited(
                              widget.historyService.removeEntry(
                                entry.storageKey,
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _EmptyHistoryView extends StatelessWidget {
  const _EmptyHistoryView({
    required this.icon,
    required this.title,
    required this.message,
  });

  final IconData icon;
  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 24, 28, 36),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(16),
            ),
            alignment: Alignment.center,
            child: Icon(
              icon,
              size: 28,
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 14),
          Text(
            title,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 6),
          Text(
            message,
            style: theme.textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
              height: 1.4,
            ),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}

class _VinHistoryTile extends StatelessWidget {
  const _VinHistoryTile({
    required this.entry,
    required this.timestampLabel,
    required this.onTap,
    required this.onRemove,
  });

  final VinHistoryEntry entry;
  final String timestampLabel;
  final VoidCallback onTap;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    final entryKeyId = entry.isPlateEntry ? entry.storageKey : entry.vin;
    return Card(
      key: Key('history_entry_$entryKeyId'),
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Container(
                width: 36,
                height: 36,
                margin: const EdgeInsets.only(top: 2),
                decoration: BoxDecoration(
                  color: colorScheme.primaryContainer.withValues(alpha: 0.7),
                  borderRadius: BorderRadius.circular(10),
                ),
                alignment: Alignment.center,
                child: Icon(
                  Icons.directions_car_filled_rounded,
                  size: 19,
                  color: colorScheme.onPrimaryContainer,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            entry.displayTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          timestampLabel,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Row(
                      children: <Widget>[
                        if (entry.isPlateEntry) ...<Widget>[
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 1.5,
                            ),
                            decoration: BoxDecoration(
                              color: colorScheme.secondaryContainer,
                              borderRadius: BorderRadius.circular(5),
                            ),
                            child: Text(
                              'PLATE',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: colorScheme.onSecondaryContainer,
                                fontWeight: FontWeight.w800,
                                fontSize: 10,
                                letterSpacing: 0.6,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                        ],
                        Expanded(
                          child: Text(
                            entry.displayIdentifier,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontFamily: 'monospace',
                              fontWeight: FontWeight.w700,
                              letterSpacing: 1.0,
                              color: colorScheme.primary,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (entry.engine.isNotEmpty ||
                        entry.primaryOilSummary.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: <Widget>[
                          if (entry.engine.isNotEmpty)
                            _HistoryMetaBadge(
                              icon: Icons.settings_input_component_rounded,
                              label: entry.engine,
                            ),
                          if (entry.primaryOilSummary.isNotEmpty)
                            _HistoryMetaBadge(
                              icon: Icons.oil_barrel_outlined,
                              label: entry.primaryOilSummary,
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              IconButton(
                key: Key('history_remove_$entryKeyId'),
                onPressed: onRemove,
                tooltip: 'Remove from history',
                visualDensity: VisualDensity.compact,
                icon: Icon(
                  Icons.close_rounded,
                  size: 18,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HistoryMetaBadge extends StatelessWidget {
  const _HistoryMetaBadge({
    required this.icon,
    required this.label,
  });

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.75),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(
              icon,
              size: 12,
              color: colorScheme.onSurfaceVariant,
            ),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
