import 'package:flutter/material.dart';

import '../../core/theme/zen_theme.dart';

class PageHeader extends StatelessWidget {
  final String title;
  final Widget? trailing;

  const PageHeader({super.key, required this.title, this.trailing});

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 52),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 8, 20, 8),
            child: Row(
              children: [
                Expanded(child: Text(title, style: ZenTheme.headingPage)),
                if (trailing != null) ...[
                  const SizedBox(width: 12),
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: trailing!,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        Container(
          height: 1,
          color: ZenTheme.borderSubtle.withValues(alpha: 0.5),
        ),
      ],
    );
  }
}
