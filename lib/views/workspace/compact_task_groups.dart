import 'package:flutter/material.dart';
import '../../core/theme/zen_theme.dart';
import '../../services/workbench_service.dart';

class CompactTaskGroups extends StatelessWidget {
  final List<TaskGroup> groups;
  final ValueChanged<TaskGroup> onOpen;
  const CompactTaskGroups({
    super.key,
    required this.groups,
    required this.onOpen,
  });
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, size) => Wrap(
      spacing: 12,
      runSpacing: 12,
      children: [
        for (final group in groups)
          SizedBox(
            width: (size.maxWidth - 12) / 2,
            child: Material(
              color: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(13),
                side: const BorderSide(color: ZenTheme.borderSubtle),
              ),
              child: InkWell(
                onTap: () => onOpen(group),
                borderRadius: BorderRadius.circular(13),
                child: Padding(
                  padding: const EdgeInsets.all(13),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              group.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: ZenTheme.bodyMain.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          const SizedBox(width: 4),
                          Text(
                            '${group.tasks.length}',
                            style: ZenTheme.labelSmall,
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Text(
                        group.tasks.first.context.progress.isNotEmpty
                            ? group.tasks.first.context.progress
                            : WorkbenchService.displayTitle(group.tasks.first),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: ZenTheme.labelSmall.copyWith(height: 1.4),
                      ),
                      const SizedBox(height: 9),
                      const Align(
                        alignment: Alignment.centerRight,
                        child: Icon(
                          Icons.arrow_forward_rounded,
                          size: 15,
                          color: ZenTheme.accentGreen,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  );
}
