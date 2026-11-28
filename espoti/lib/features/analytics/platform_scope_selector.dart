import 'package:flutter/material.dart';

import '../../core/analytics/platform_scope.dart';
import '../../core/constants/app_colors.dart';

/// Chips to choose which app's analytics events a dashboard includes
/// (Sprint 4 · cross-platform search). Optionally shows how many events
/// arrived from each platform, so it is visible that Kotlin data is read.
class PlatformScopeSelector extends StatelessWidget {
  final PlatformScope value;
  final ValueChanged<PlatformScope> onChanged;
  final Map<String, int>? counts;

  const PlatformScopeSelector({
    super.key,
    required this.value,
    required this.onChanged,
    this.counts,
  });

  @override
  Widget build(BuildContext context) {
    final countText = counts == null || counts!.isEmpty
        ? null
        : counts!.entries.map((e) => '${e.key}: ${e.value}').join(' · ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          children: [
            for (final scope in PlatformScope.values)
              ChoiceChip(
                label: Text(scope.label),
                selected: scope == value,
                selectedColor: AppColors.orange50,
                onSelected: (_) => onChanged(scope),
              ),
          ],
        ),
        if (countText != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              'Events by app · $countText',
              style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
            ),
          ),
      ],
    );
  }
}
