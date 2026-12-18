import 'package:flutter/material.dart';
import '../../core/theme/zen_theme.dart';

class TodayPageHeader extends StatelessWidget {
  final DateTime date;
  final VoidCallback onAdd;
  final VoidCallback onCapture;
  final VoidCallback? onCourseUpdates;
  final VoidCallback? onSearch;
  final VoidCallback? onSettings;
  final VoidCallback? onReminders;

  const TodayPageHeader({
    super.key,
    required this.date,
    required this.onAdd,
    required this.onCapture,
    this.onCourseUpdates,
    this.onSearch,
    this.onSettings,
    this.onReminders,
  });

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final mobile = constraints.maxWidth < 600;
      return Padding(
        padding: EdgeInsets.fromLTRB(
          mobile ? 20 : 28,
          mobile ? 12 : 28,
          mobile ? 12 : 28,
          mobile ? 14 : 24,
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '今天',
                    style: ZenTheme.headingPage.copyWith(
                      fontSize: mobile ? 26 : 32,
                      fontWeight: FontWeight.w700,
                      height: 1.15,
                      color: ZenTheme.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '${date.month}月${date.day}日 · 星期${const ['一', '二', '三', '四', '五', '六', '日'][date.weekday - 1]}',
                    style: ZenTheme.labelSmall.copyWith(fontSize: 12),
                  ),
                ],
              ),
            ),
            if (mobile) ...[
              IconButton(
                tooltip: '搜索事项',
                onPressed: onSearch,
                icon: const Icon(Icons.search_rounded, size: 22),
              ),
              PopupMenuButton<String>(
                tooltip: '管理',
                onSelected: (value) {
                  switch (value) {
                    case 'course':
                      onCourseUpdates?.call();
                    case 'capture':
                      onCapture();
                    case 'settings':
                      onSettings?.call();
                    case 'reminders':
                      onReminders?.call();
                  }
                },
                itemBuilder: (_) => [
                  const PopupMenuItem(value: 'capture', child: Text('随手记录')),
                  const PopupMenuItem(value: 'reminders', child: Text('提醒管理')),
                  if (onCourseUpdates != null)
                    const PopupMenuItem(value: 'course', child: Text('课程信息')),
                  const PopupMenuItem(value: 'settings', child: Text('设置')),
                ],
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 8, vertical: 12),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('管理', style: TextStyle(fontSize: 13)),
                      Icon(Icons.keyboard_arrow_down, size: 16),
                    ],
                  ),
                ),
              ),
            ] else ...[
              TextButton.icon(
                onPressed: onCapture,
                icon: const Icon(Icons.edit_note, size: 18),
                label: const Text('随手记录'),
              ),
              const SizedBox(width: 12),
              FilledButton.icon(
                onPressed: onAdd,
                icon: const Icon(Icons.add, size: 18),
                label: const Text('添加待办'),
                style: FilledButton.styleFrom(
                  backgroundColor: ZenTheme.accentGreen,
                  minimumSize: const Size(0, 42),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
            ],
          ],
        ),
      );
    },
  );
}
