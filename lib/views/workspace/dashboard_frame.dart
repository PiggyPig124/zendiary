import 'package:flutter/material.dart';
import '../../core/theme/zen_theme.dart';

class DashboardFrame extends StatelessWidget {
  final Widget header;
  final Widget? filters;
  final Widget tasks;
  final List<Widget> supporting;
  final Widget? shortcuts;
  const DashboardFrame({
    super.key,
    required this.header,
    required this.tasks,
    required this.supporting,
    this.filters,
    this.shortcuts,
  });

  @override
  Widget build(BuildContext context) => Column(
    children: [
      header,
      Expanded(
        child: LayoutBuilder(
          builder: (context, size) {
            final wide = size.maxWidth >= 760 && supporting.isNotEmpty;
            final main = <Widget>[
              ?filters,
              tasks,
              if (shortcuts != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: shortcuts!,
                ),
            ];
            if (!wide) {
              return ListView(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 100),
                children: [
                  ...main,
                  for (final child in supporting)
                    Padding(
                      padding: const EdgeInsets.only(top: 16),
                      child: child,
                    ),
                ],
              );
            }
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 28),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: ListView(
                      padding: const EdgeInsets.only(bottom: 28),
                      children: main,
                    ),
                  ),
                  const SizedBox(width: 24),
                  SizedBox(
                    width: 300,
                    child: ListView(
                      padding: const EdgeInsets.only(bottom: 28),
                      children: [
                        Text(
                          '日程与其他事项',
                          style: ZenTheme.labelSmall.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 12),
                        for (final child in supporting)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 14),
                            child: child,
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    ],
  );
}

class CourseFilterBar extends StatelessWidget {
  final List<String> courses;
  final String? selected;
  final ValueChanged<String?> onSelected;
  final VoidCallback onReview;
  const CourseFilterBar({
    super.key,
    required this.courses,
    required this.selected,
    required this.onSelected,
    required this.onReview,
  });

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Row(
      children: [
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final course in ['', ...courses])
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: Text(course.isEmpty ? '全部' : course),
                      selected: (selected ?? '') == course,
                      showCheckmark: false,
                      labelStyle: ZenTheme.labelSmall.copyWith(
                        fontWeight: (selected ?? '') == course
                            ? FontWeight.w600
                            : FontWeight.w400,
                      ),
                      backgroundColor: Colors.transparent,
                      selectedColor: const Color(0xFFE5EDE7),
                      side: BorderSide.none,
                      padding: const EdgeInsets.symmetric(horizontal: 5),
                      onSelected: (_) =>
                          onSelected(course.isEmpty ? null : course),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 4),
        TextButton(
          onPressed: onReview,
          style: TextButton.styleFrom(
            minimumSize: const Size(0, 32),
            padding: const EdgeInsets.symmetric(horizontal: 4),
          ),
          child: const Text('课程信息', style: TextStyle(fontSize: 12)),
        ),
      ],
    ),
  );
}
