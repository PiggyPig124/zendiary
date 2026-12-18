import 'package:flutter/material.dart';

import '../../core/theme/zen_theme.dart';

class MultiSelectBar extends StatelessWidget {
  final int count;
  final VoidCallback onCancel;
  final List<Widget> actions;

  const MultiSelectBar({
    super.key,
    required this.count,
    required this.onCancel,
    required this.actions,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: ZenTheme.backgroundCard,
        border: const Border(top: BorderSide(color: ZenTheme.borderCard)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final label = Text(
            '已选择 $count 项',
            style: ZenTheme.textStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: ZenTheme.interactiveBrown,
            ),
          );
          final buttons = Wrap(
            alignment: WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: [
              ...actions,
              TextButton(onPressed: onCancel, child: const Text('取消')),
            ],
          );
          return constraints.maxWidth < 560
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [label, const SizedBox(height: 6), buttons],
                )
              : Row(
                  children: [
                    label,
                    const SizedBox(width: 16),
                    Expanded(child: buttons),
                  ],
                );
        },
      ),
    );
  }
}
