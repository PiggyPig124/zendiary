import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../core/theme/zen_theme.dart';
import '../../models/diary_entry.dart';
import '../../models/unified_item.dart';

class DashboardAgenda extends StatelessWidget {
  final List<DiaryEntry> events;
  final DateTime now;
  final ValueChanged<DiaryEntry> onOpen;
  final VoidCallback onCalendar;
  const DashboardAgenda({
    super.key,
    required this.events,
    required this.now,
    required this.onOpen,
    required this.onCalendar,
  });

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '今日日程',
                  style: ZenTheme.headingSection.copyWith(fontSize: 15),
                ),
              ),
              TextButton(
                onPressed: onCalendar,
                style: TextButton.styleFrom(
                  minimumSize: const Size(0, 30),
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                ),
                child: const Text('打开日程', style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
          for (final event in events)
            InkWell(
              onTap: () => onOpen(event),
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            event.eventTime == null
                                ? '时间未设'
                                : '${DateFormat('HH:mm').format(event.eventTime!)}${event.endTime == null ? '' : '–${DateFormat('HH:mm').format(event.endTime!)}'}',
                            style: ZenTheme.labelSmall.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        if (event.eventTime != null &&
                            !now.isBefore(event.eventTime!) &&
                            event.endTime?.isAfter(now) == true)
                          Text(
                            '进行中',
                            style: ZenTheme.labelSmall.copyWith(
                              color: ZenTheme.accentGreen,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      eventDisplayTitle(event),
                      style: ZenTheme.bodyMain.copyWith(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    if (event.location?.isNotEmpty == true)
                      Padding(
                        padding: const EdgeInsets.only(top: 3),
                        child: Text(
                          event.location!,
                          style: ZenTheme.labelSmall,
                        ),
                      ),
                  ],
                ),
              ),
            ),
        ],
      ),
    ),
  );
}
