import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/theme/zen_theme.dart';
import '../providers/app_providers.dart';
import 'common/search_overlay.dart';
import 'navigation_state.dart';
export 'navigation_state.dart';
import 'draft/draft_view.dart';
import 'settings/settings_view.dart';
import 'settings/sync_panel.dart';
import 'notebook/notebook_view.dart';
import 'workspace/change_history_view.dart';
import 'workspace/workspace_views.dart';
import 'chat/chat_view.dart';
import 'reminder/reminder_manager_view.dart';
import 'workspace/workbench_view.dart';
import 'workspace/task_collection_view.dart';

final GlobalKey<ScaffoldState> mainScaffoldKey = GlobalKey<ScaffoldState>();
const _mobileDestinations = [
  navIndexToday,
  navIndexItems,
  navIndexPlan,
];

// Compatibility aliases for existing pages and global shortcuts.
const int navIndexMorning = navIndexToday;
const int navIndexDraft = navIndexInbox;
const int navIndexTimeline = navIndexPlan;
const int navIndexReminder = navIndexReminders;
const int navIndexTodo = navIndexPlan;
const int navIndexNotebook = navIndexNotes;

class MainLayout extends ConsumerWidget {
  const MainLayout({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final navIndex = ref.watch(navIndexProvider);
    final pendingInboxCount = ref.watch(pendingInboxCountProvider);
    final density = ref.watch(uiDensityProvider);
    final visualDensity = switch (density) {
      // Comfortable gives controls their platform default hit area. Standard
      // is intentionally a little tighter for the desktop workbench, while
      // compact also reduces vertical growth on small phone screens.
      UiDensity.comfortable => VisualDensity.standard,
      UiDensity.standard => VisualDensity.compact,
      UiDensity.compact => const VisualDensity(horizontal: -2, vertical: -2),
    };
    return Theme(
      data: Theme.of(context).copyWith(visualDensity: visualDensity),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isMobile = constraints.maxWidth < 600;
          final selectedContentIndex = navIndex
              .clamp(0, navIndexHistory)
              .toInt();
          final content = IndexedStack(
            index: selectedContentIndex,
            children: [
              const WorkbenchView(),
              const PlanView(),
              const InboxView(),
              const NotebookView(pageTitle: '笔记', createLabel: '新建笔记'),
              navIndex == navIndexChat
                  ? const ChatView()
                  : const SizedBox.shrink(),
              navIndex == navIndexReminders
                  ? const ReminderManagerView()
                  : const SizedBox.shrink(),
              const SettingsView(),
              const TaskCollectionView(),
              const ChangeHistoryView(),
            ],
          );

          if (isMobile) {
            return PopScope(
              canPop: _mobileDestinations.contains(navIndex),
              onPopInvokedWithResult: (didPop, result) {
                if (!didPop) ref.read(navIndexProvider.notifier).back();
              },
              child: Scaffold(
                key: mainScaffoldKey,
                body: SafeArea(
                  child: Column(
                    children: [
                      if (!_mobileDestinations.contains(navIndex))
                        SizedBox(
                          height: 40,
                          child: Align(
                            alignment: Alignment.centerRight,
                            child: Row(
                              mainAxisSize: MainAxisSize.max,
                              children: [
                                IconButton(
                                  tooltip: '返回上一页',
                                  onPressed: () => ref
                                      .read(navIndexProvider.notifier)
                                      .back(),
                                  icon: const Icon(
                                    Icons.arrow_back_rounded,
                                    size: 20,
                                  ),
                                ),
                                const Spacer(),
                                IconButton(
                                  tooltip: '搜索（Ctrl + F）',
                                  onPressed: () => showDialog(
                                    context: context,
                                    builder: (_) => const SearchOverlay(),
                                  ),
                                  icon: const Icon(Icons.search, size: 19),
                                ),
                              ],
                            ),
                          ),
                        ),
                      Expanded(child: content),
                    ],
                  ),
                ),
                floatingActionButton: !_mobileDestinations.contains(navIndex)
                    ? null
                    : FloatingActionButton.extended(
                        onPressed: () => showQuickCaptureSheet(context, ref),
                        backgroundColor: ZenTheme.accentGreen,
                        foregroundColor: ZenTheme.contentOnAccent,
                        icon: const Icon(Icons.edit_note_rounded),
                        label: const Text('记录'),
                      ),
                bottomNavigationBar: !_mobileDestinations.contains(navIndex)
                    ? null
                    : NavigationBar(
                        selectedIndex: _mobileDestinations.indexOf(navIndex),
                        onDestinationSelected: (index) {
                          if (index < _mobileDestinations.length) {
                            ref
                                .read(navIndexProvider.notifier)
                                .setIndex(_mobileDestinations[index]);
                            return;
                          }
                          _showMobileMoreSheet(
                            context,
                            ref,
                            pendingInboxCount: pendingInboxCount,
                          );
                        },
                        destinations: const [
                          NavigationDestination(
                            icon: Icon(Icons.home_outlined),
                            selectedIcon: Icon(Icons.home_rounded),
                            label: '首页',
                          ),
                          NavigationDestination(
                            icon: Icon(Icons.checklist_outlined),
                            selectedIcon: Icon(Icons.checklist_rounded),
                            label: '事项',
                          ),
                          NavigationDestination(
                            icon: Icon(Icons.calendar_month_outlined),
                            selectedIcon: Icon(Icons.calendar_month),
                            label: '日历',
                          ),
                          NavigationDestination(
                            icon: Icon(Icons.menu_rounded),
                            selectedIcon: Icon(Icons.menu_open_rounded),
                            label: '更多',
                          ),
                        ],
                      ),
              ),
            );
          }
          return Scaffold(
            key: mainScaffoldKey,
            body: Row(
              children: [
                _DesktopRail(
                  selectedIndex: navIndex,
                  pendingInboxCount: pendingInboxCount,
                  onSelected: (index) =>
                      ref.read(navIndexProvider.notifier).setIndex(index),
                  onCapture: () => showQuickCaptureSheet(context, ref),
                  onSearch: () => showDialog(
                    context: context,
                    builder: (_) => const SearchOverlay(),
                  ),
                ),
                Expanded(
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1280),
                      child: SizedBox.expand(child: content),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _DesktopRail extends StatelessWidget {
  final int selectedIndex;
  final int pendingInboxCount;
  final ValueChanged<int> onSelected;
  final VoidCallback onCapture;
  final VoidCallback onSearch;

  const _DesktopRail({
    required this.selectedIndex,
    required this.pendingInboxCount,
    required this.onSelected,
    required this.onCapture,
    required this.onSearch,
  });

  @override
  Widget build(BuildContext context) => Container(
    width: 196,
    decoration: const BoxDecoration(
      color: ZenTheme.backgroundMuted,
      border: Border(right: BorderSide(color: ZenTheme.borderSubtle)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 26, 18, 22),
          child: Text(
            'ZenDiary',
            style: ZenTheme.headingZen.copyWith(
              fontSize: 22,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: FilledButton.icon(
            onPressed: onCapture,
            icon: const Icon(Icons.add, size: 19),
            label: const Text('记一件事'),
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(42),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(9),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 16),
          child: OutlinedButton.icon(
            onPressed: onSearch,
            icon: const Icon(Icons.search, size: 18),
            label: const Text('搜索事项'),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(38),
              foregroundColor: ZenTheme.textMuted,
              side: const BorderSide(color: ZenTheme.borderWarm),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(9),
              ),
            ),
          ),
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _RailNavItem(
                  label: '首页',
                  selected: selectedIndex == navIndexToday,
                  icon: Icons.home_outlined,
                  selectedIcon: Icons.home_rounded,
                  onTap: () => onSelected(navIndexToday),
                ),
                _RailNavItem(
                  label: '全部事项',
                  selected: selectedIndex == navIndexItems,
                  icon: Icons.checklist_outlined,
                  selectedIcon: Icons.checklist_rounded,
                  onTap: () => onSelected(navIndexItems),
                ),
                _RailNavItem(
                  label: '日历',
                  selected: selectedIndex == navIndexPlan,
                  icon: Icons.calendar_month_outlined,
                  selectedIcon: Icons.calendar_month,
                  onTap: () => onSelected(navIndexPlan),
                ),
                _RailNavItem(
                  label: '收件箱',
                  selected: selectedIndex == navIndexInbox,
                  leading: _InboxNavigationIcon(
                    icon: selectedIndex == navIndexInbox
                        ? Icons.inbox
                        : Icons.inbox_outlined,
                    count: pendingInboxCount,
                    iconSize: 20,
                  ),
                  onTap: () => onSelected(navIndexInbox),
                ),
                const Padding(
                  padding: EdgeInsets.fromLTRB(8, 12, 8, 6),
                  child: Divider(height: 1, color: ZenTheme.borderSubtle),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 4, 10, 6),
                  child: Text(
                    '更多',
                    style: ZenTheme.labelSmall.copyWith(
                      color: ZenTheme.textMuted,
                    ),
                  ),
                ),
                _RailNavItem(
                  label: '笔记',
                  selected: selectedIndex == navIndexNotes,
                  icon: Icons.notes_outlined,
                  selectedIcon: Icons.notes,
                  onTap: () => onSelected(navIndexNotes),
                ),
                _RailNavItem(
                  label: 'AI 对话',
                  selected: selectedIndex == navIndexChat,
                  icon: Icons.chat_bubble_outline,
                  selectedIcon: Icons.chat_bubble,
                  onTap: () => onSelected(navIndexChat),
                ),
                _RailNavItem(
                  label: '提醒管理',
                  selected: selectedIndex == navIndexReminders,
                  icon: Icons.notifications_outlined,
                  selectedIcon: Icons.notifications,
                  onTap: () => onSelected(navIndexReminders),
                ),
                _RailNavItem(
                  label: '修改记录',
                  selected: selectedIndex == navIndexHistory,
                  icon: Icons.history_outlined,
                  selectedIcon: Icons.history,
                  onTap: () => onSelected(navIndexHistory),
                ),
                _RailNavItem(
                  label: '设置',
                  selected: selectedIndex == navIndexSettings,
                  icon: Icons.settings_outlined,
                  selectedIcon: Icons.settings,
                  onTap: () => onSelected(navIndexSettings),
                ),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}

class _RailNavItem extends StatelessWidget {
  final String label;
  final bool selected;
  final IconData? icon;
  final IconData? selectedIcon;
  final Widget? leading;
  final VoidCallback onTap;

  const _RailNavItem({
    required this.label,
    required this.selected,
    this.icon,
    this.selectedIcon,
    this.leading,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final fgColor = selected ? ZenTheme.accentGreen : ZenTheme.textMuted;
    final leadingWidget =
        leading ??
        Icon(
          selected ? (selectedIcon ?? icon) : icon,
          size: 20,
          color: fgColor,
        );

    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Material(
        color: selected ? ZenTheme.interactivePressed : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                leadingWidget,
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    label,
                    style: ZenTheme.bodyMain.copyWith(
                      color: selected ? ZenTheme.accentGreen : ZenTheme.textBody,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> _showMobileMoreSheet(
  BuildContext context,
  WidgetRef ref, {
  required int pendingInboxCount,
}) async {
  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) {
      void navigateTo(int index) {
        Navigator.of(sheetContext).pop();
        ref.read(navIndexProvider.notifier).setIndex(index);
        if (index == navIndexInbox) {
          WidgetsBinding.instance.addPostFrameCallback(
            (_) => draftInputFocusNode.requestFocus(),
          );
        }
      }

      return SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
          children: [
            ListTile(
              leading: _InboxNavigationIcon(
                icon: Icons.inbox_outlined,
                count: pendingInboxCount,
                iconSize: 22,
              ),
              title: const Text('收件箱'),
              onTap: () => navigateTo(navIndexInbox),
            ),
            ListTile(
              leading: const Icon(Icons.notes_outlined),
              title: const Text('笔记'),
              onTap: () => navigateTo(navIndexNotes),
            ),
            ListTile(
              leading: const Icon(Icons.chat_bubble_outline),
              title: const Text('AI 对话'),
              onTap: () => navigateTo(navIndexChat),
            ),
            ListTile(
              leading: const Icon(Icons.notifications_outlined),
              title: const Text('提醒管理'),
              onTap: () => navigateTo(navIndexReminders),
            ),
            ListTile(
              leading: const Icon(Icons.history),
              title: const Text('修改记录'),
              onTap: () => navigateTo(navIndexHistory),
            ),
            ListTile(
              leading: const Icon(Icons.sync),
              title: const Text('设备同步'),
              onTap: () {
                Navigator.of(sheetContext).pop();
                showDeviceSync(context);
              },
            ),
            ListTile(
              leading: const Icon(Icons.settings_outlined),
              title: const Text('设置'),
              onTap: () => navigateTo(navIndexSettings),
            ),
          ],
        ),
      );
    },
  );
}

class _InboxNavigationIcon extends StatelessWidget {
  final IconData icon;
  final int count;
  final double iconSize;

  const _InboxNavigationIcon({
    required this.icon,
    required this.count,
    this.iconSize = 24,
  });

  @override
  Widget build(BuildContext context) {
    final badgeText = count > 99 ? '99+' : '$count';
    return Semantics(
      label: count > 0 ? '收件箱，$count 条待确认' : '收件箱',
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Icon(icon, size: iconSize),
          if (count > 0)
            Positioned(
              top: -8,
              right: -12,
              child: Container(
                constraints: const BoxConstraints(minWidth: 16, minHeight: 16),
                padding: const EdgeInsets.symmetric(horizontal: 4),
                decoration: BoxDecoration(
                  color: ZenTheme.interactivePressed,
                  borderRadius: BorderRadius.circular(10),
                ),
                alignment: Alignment.center,
                child: Text(
                  badgeText,
                  style: const TextStyle(
                    color: ZenTheme.textHeading,
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    height: 1,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
