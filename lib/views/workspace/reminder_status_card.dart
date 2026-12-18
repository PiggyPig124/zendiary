import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../core/theme/zen_theme.dart';
import '../../providers/app_providers.dart';
import '../../providers/notification_provider.dart';
import '../../providers/reminder_rule_provider.dart';
import '../../services/system_notification_service.dart';
import '../navigation_state.dart';

class ReminderStatusCard extends ConsumerWidget {
  final bool compact;
  const ReminderStatusCard({super.key, this.compact = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = ref.watch(currentTimeProvider);
    final rules = ref.watch(reminderRuleProvider);
    final todos = ref.watch(todoListProvider);
    final events = ref.watch(timelineEntriesProvider);
    final health = ref.watch(notificationHealthProvider);
    final upcoming = [
      ...SystemNotificationService.preview(
        rules: rules,
        todos: todos,
        events: events,
        from: now,
      ),
      ...?ref.watch(snoozePreviewProvider).asData?.value,
    ]..sort((a, b) => a.triggerAt.compareTo(b.triggerAt));
    final recent = SystemNotificationService.preview(
      rules: rules,
      todos: todos,
      events: events,
      from: now.subtract(const Duration(days: 1)),
    ).where((item) => item.triggerAt.isBefore(now)).toList();
    final first = upcoming.firstOrNull;
    final subtitle = first == null
        ? '暂无后续提醒'
        : '下次 ${DateFormat('M/d HH:mm').format(first.triggerAt)} · ${first.title}';
    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        health.when(
          loading: () => const Text('正在检查提醒条件…'),
          error: (_, _) => const Text('暂时无法检查提醒条件，请重试'),
          data: (value) => Text(
            value.needsAction
                ? value.actionMessage
                : SystemNotificationService.isPortableWindows
                ? '电脑开机且 ZenDiary 在托盘运行时检查提醒；退出或关机后无法提醒。'
                : Platform.isAndroid
                ? value.notificationsAllowed == true &&
                          value.exactAlarmsAllowed == true
                      ? '通知与精确闹钟权限已开启。后台提醒仍受设备设置影响。'
                      : '系统权限状态尚未确认，请重新检查。'
                : '提醒已交给系统排程。',
          ),
        ),
        if (upcoming.isNotEmpty) ...[
          const SizedBox(height: 8),
          for (final item in upcoming.take(3))
            Text(
              '${DateFormat('M/d HH:mm').format(item.triggerAt)} · ${item.title}',
              style: ZenTheme.labelSmall,
            ),
        ],
        if (recent.isNotEmpty)
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: const Text('最近已过的提醒时间'),
            subtitle: const Text('按当前设置回看，不代表实际送达或漏发'),
            children: [
              for (final item in recent.reversed.take(10))
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Text(
                    '${DateFormat('M/d HH:mm').format(item.triggerAt)} · ${item.title}',
                  ),
                ),
            ],
          ),
        Wrap(
          spacing: 8,
          children: [
            TextButton.icon(
              onPressed: () async {
                await SystemNotificationService.reconcile(
                  rules: ref.read(reminderRuleProvider),
                  todos: ref.read(todoListProvider),
                  events: ref.read(timelineEntriesProvider),
                );
                ref.invalidate(notificationHealthProvider);
              },
              icon: const Icon(Icons.refresh, size: 16),
              label: const Text('重新检查'),
            ),
            TextButton.icon(
              onPressed: () async {
                try {
                  await SystemNotificationService.showTestNotification();
                  ref.invalidate(notificationHealthProvider);
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('已发送测试静默横幅通知')),
                  );
                } catch (error) {
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('发送测试通知失败：$error')),
                  );
                }
              },
              icon: const Icon(Icons.notifications_active_outlined, size: 16),
              label: const Text('发送测试通知'),
            ),
            TextButton(
              onPressed: () => ref
                  .read(navIndexProvider.notifier)
                  .setIndex(navIndexSettings),
              child: const Text('提醒设置'),
            ),
          ],
        ),
      ],
    );
    if (compact) {
      return ExpansionTile(
        tilePadding: const EdgeInsets.symmetric(horizontal: 6),
        childrenPadding: const EdgeInsets.symmetric(horizontal: 12),
        shape: const Border(),
        collapsedShape: const Border(),
        leading: const Icon(
          Icons.notifications_none_rounded,
          size: 18,
          color: ZenTheme.textMuted,
        ),
        title: Text('提醒状态', style: ZenTheme.labelSmall),
        subtitle: Text(
          subtitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: ZenTheme.labelSmall.copyWith(fontSize: 11),
        ),
        children: [details],
      );
    }
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: compact
          ? ExpansionTile(
              leading: const Icon(Icons.notifications_outlined, size: 18),
              title: const Text('提醒状态'),
              subtitle: Text(
                subtitle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              childrenPadding: const EdgeInsets.symmetric(horizontal: 16),
              children: [details],
            )
          : Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('提醒状态', style: ZenTheme.headingSection),
                  const SizedBox(height: 6),
                  Text(subtitle),
                  const SizedBox(height: 8),
                  details,
                ],
              ),
            ),
    );
  }
}
